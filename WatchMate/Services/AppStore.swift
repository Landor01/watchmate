import Foundation
import Observation
import SwiftData
import WidgetKit
import OSLog

@MainActor @Observable
final class AppStore {
    let settings: Settings
    let auth: TraktAuth
    let catalogue = TMDBService()
    let cloud = CloudSync()
    let sharedShows = SharedShows()
    let sharedHistoryImport = SharedHistoryImport()
    let manualLibrary = ManualLibrary()
    private var applyingCloudChanges = false
    private var widgetArtworkTask: Task<Void, Never>?
    @ObservationIgnored private var widgetPublicationRevision = 0
    private var cloudTask: Task<Void, Never>?
    private var cloudSyncInProgress = false
    private var lastCloudAttempt: Date?
    private var backgroundRefreshInProgress = false
    private(set) var retryingSharedProgressInBackground = false
    private(set) var upNext: UpNextSnapshot?
    @ObservationIgnored private var upNextTask: Task<Void, Never>?
    @ObservationIgnored private var upNextRevision = 0
    @ObservationIgnored private var widgetPublicationPending = false
    private var lastProgressAttempt: Date?
    private var catalogueAttempts: [Int: Date] = [:]
    private var mutationRevision = 0
    private var refreshingShowIDs: Set<Int> = []
    private var lastAppliedCloudValues: [String: Data] = [:]
    // Snapshot tasks can outlive their caller; keep the backing store alive with the context.
    private let modelContainer: ModelContainer
    private let context: ModelContext
    private let viewing: any ViewingService
    var widgetEpisodeLink: WidgetEpisodeLink?
    var busy = false {
        didSet {
            // Each operation supplies its own message; never reuse a previous refresh summary.
            if busy && !oldValue {
                mutationRevision += 1
                status = String(localized: "Working…")
            }
            if !busy && oldValue { queueUpNextSnapshot(force: true) }
        }
    }
    var sharedUpdateInProgress = false
    var seasonUpdateInProgress = false
    var seasonUpdateCompleted = 0
    var seasonUpdateTotal = 0
    var errorMessage: String?
    var status = ""
    var connected: Bool
    var providerOptions: [Provider] = []
    private(set) var catalogueRevision = 0

    init(context: ModelContext, settings: Settings, viewing: (any ViewingService)? = nil) {
        let auth = TraktAuth()
        self.auth = auth; self.viewing = viewing ?? TraktService(auth: auth)
        self.modelContainer = context.container
        self.context = context; self.settings = settings; connected = auth.connected
        manualLibrary.activate(scope: settings.demoMode ? "demo" : (settings.traktAccountID ?? "local"))
        if connected, !settings.demoMode, let account = settings.traktAccountID {
            upNext = UpNextSnapshotCache.read(scope: account, settings: settings)
        }
        sharedShows.onAccountInvalidated = { [weak self] in
            guard let self else { return }
            UpNextSnapshotCache.remove(scope: self.widgetAccountScope)
            self.upNext = nil
            self.queueUpNextSnapshot(force: true)
        }
        sharedShows.retainedShowIDs = { [weak self] in
            guard let self else { return [] }
            return Set(try self.allShows().filter {
                $0.isFollowing && !self.settings.hiddenShowIDs.contains($0.traktID)
            }.map(\.traktID))
        }
        sharedShows.onRemovedManualProgrammes = { [weak self] entries in
            try self?.restoreRemovedManualProgrammes(entries)
        }
        sharedShows.onRemovedProgrammes = { [weak self] programmes in
            try self?.restoreRemovedSharedProgrammes(programmes)
        }
        sharedShows.onProgressChanged = { [weak self] in self?.queueUpNextSnapshot() }
        sharedShows.onMembershipChanged = { [weak self] in self?.publishWidgetSnapshot() }
        settings.onPreferencesChanged = { [weak self] in
            self?.queueCloudChanges()
            self?.publishWidgetSnapshot()
        }
    }
    func allShows() throws -> [Show] { try context.fetch(Show.all) }

    func show(id: Int) throws -> Show? {
        var descriptor = FetchDescriptor<Show>(predicate: #Predicate { $0.traktID == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }
    func hasShows() throws -> Bool {
        var descriptor = FetchDescriptor<Show>()
        descriptor.fetchLimit = 1
        return try context.fetchCount(descriptor) > 0
    }
    func waiting(_ show: Show) -> [Episode] {
        let states = EpisodeRules.waiting(show.episodes.map(\.state), now: Date(), includeSpecials: settings.includeSpecials)
        return episodes(matching: states, in: show)
    }
    func upcoming(_ show: Show) -> [Episode] {
        let states = EpisodeRules.upcoming(show.episodes.map(\.state), now: Date(), includeSpecials: settings.includeSpecials)
        return episodes(matching: states, in: show)
    }
    private func episodes(matching states: [EpisodeState], in show: Show) -> [Episode] {
        // Index once instead of scanning the full relationship for every result.
        let indexed = Dictionary(show.episodes.map { ("\($0.season):\($0.number)", $0) },
                                 uniquingKeysWith: { first, _ in first })
        return states.compactMap { indexed["\($0.season):\($0.number)"] }
    }

    func prepareUpNext() async {
        guard !Task.isCancelled else { return }
        let scope = widgetAccountScope
        let revision = upNextRevision
        let catalogue = SharedDiscoveryCatalogue()
        let shows = (try? allShows()) ?? []
        await catalogue.load(store: self, shows: shows)
        guard !Task.isCancelled, scope == widgetAccountScope, revision == upNextRevision else { return }
        let snapshot = UpNextSnapshot(store: self, shows: shows, catalogues: catalogue.episodes, message: catalogue.message)
        upNext = snapshot
        if connected, !settings.demoMode, settings.traktAccountID != nil {
            UpNextSnapshotCache.save(snapshot, settings: settings)
        }
    }

    private func queueUpNextSnapshot(force: Bool = false) {
        guard force || !backgroundRefreshInProgress else { return }
        upNextRevision += 1
        upNextTask?.cancel()
        upNextTask = Task { [weak self] in await self?.prepareUpNext() }
    }

    func start() async {
        guard !AppStoreScreenshotMode.isEnabled, !PreviewEnvironment.isRunning else { return }
        guard !busy else { return }
        if !settings.demoMode { sharedShows.activate(accountID: settings.traktAccountID) }
        if upNext?.accountScope != widgetAccountScope { await prepareUpNext() }
        if settings.demoMode {
            do {
                let shows = try allShows()
                let legacyTitles: Set<String> = ["Harbour Lights", "The Last Signal", "Northbound"]
                let isLegacyDemo = !shows.isEmpty && shows.allSatisfy {
                    $0.traktID < 0 && $0.posterPath == nil && legacyTitles.contains($0.title)
                }
                if isLegacyDemo {
                    // Only replace the old fictional demo library, never a connected account.
                    for show in shows { context.delete(show) }
                    try context.save()
                    settings.hiddenShowIDs = []
                }
                try seedDemo()
                publishWidgetSnapshot()
                await prepareUpNext()
            } catch { errorMessage = error.localizedDescription }
        } else if connected {
            // Cached SwiftData is already visible. No library import on ordinary launches.
            await refreshInBackground()

        }
    }
    /// Read-only background work never holds the UI mutation lock. A newer action
    /// invalidates the response before it can overwrite local progress.
    func refreshInBackground(now: Date = Date(), synchronizeCloud: Bool = true) async {
        guard !busy, !backgroundRefreshInProgress, connected, !settings.demoMode else { return }
        upNextRevision += 1
        upNextTask?.cancel()
        backgroundRefreshInProgress = true
        defer {
            backgroundRefreshInProgress = false
            queueUpNextSnapshot()
            if widgetPublicationPending { publishWidgetSnapshot() }
        }
        let account = settings.traktAccountID
        let revision = mutationRevision
        func canApply() -> Bool {
            !Task.isCancelled && !busy && connected && !settings.demoMode
                && settings.traktAccountID == account && mutationRevision == revision
        }
        var snapshot: [WatchedShow]?
        if RefreshPolicy.isStale(lastProgressAttempt, interval: 900, now: now) {
            lastProgressAttempt = now
            do {
                let history = try await viewing.watchedShows()
                guard canApply() else { return }
                snapshot = history
                for show in try allShows() {
                    // Give the main actor time to handle scrolling between shows.
                    await Task.yield()
                    guard canApply(), show.modelContext != nil else { return }
                    applyHistory(history, to: show)
                }
                try context.save()
                settings.lastTraktHistorySync = now
                publishWidgetSnapshot()
            } catch { /* Keep saved progress when offline; manual refresh reports errors. */ }
        }
        guard canApply() else { return }
        if synchronizeCloud {
            sharedShows.activate(accountID: account)
            await sharedShows.refresh(reportErrors: false, automatic: true)
            guard canApply() else { return }
            await syncCloud(automatic: true)
            guard canApply() else { return }
        }

        // One request at a time, with a small work budget per foreground check.
        // Persist successful timestamps; failed requests are throttled in this session.
        let candidates = ((try? allShows()) ?? []).filter {
            $0.isFollowing && !settings.hiddenShowIDs.contains($0.traktID)
                && RefreshPolicy.refreshAutomatically(status: $0.seriesStatus,
                    updatedAt: $0.catalogueUpdatedAt, attemptedAt: catalogueAttempts[$0.traktID], now: now)
        }.sorted { ($0.catalogueUpdatedAt ?? .distantPast) < ($1.catalogueUpdatedAt ?? .distantPast) }
        if !candidates.isEmpty && snapshot == nil {
            snapshot = try? await viewing.watchedShows()
            guard canApply(), snapshot != nil else { return }
        }
        var needsReschedule = false
        for show in candidates.prefix(5) {
            guard canApply() else { break }
            catalogueAttempts[show.traktID] = now
            if await updateCatalogue(show, now: now, history: snapshot) {
                needsReschedule = true
            }
        }
        // Cloud snapshots and reminder schedules cover the entire library.
        if needsReschedule, canApply() {
            await reschedule(prefetchArtwork: false)
        }
        guard canApply() else { return }
        let localIDs = Set(((try? allShows()) ?? []).map(\.traktID))
        var seen = localIDs
        let shared = sharedShows.lists.flatMap(\.programmes).filter { seen.insert($0.id).inserted }
        var remaining = max(0, 5 - candidates.prefix(5).count)
        for programme in shared where remaining > 0 {
            let cached = await EpisodeCatalogueCache.read(programme.id)
            guard RefreshPolicy.refreshAutomatically(status: cached?.seriesStatus,
                updatedAt: cached?.updatedAt, attemptedAt: catalogueAttempts[programme.id], now: now) else { continue }
            guard canApply() else { return }
            remaining -= 1
            catalogueAttempts[programme.id] = now
            do {
                let episodes = try await viewing.episodes(showID: programme.id)
                guard canApply() else { return }
                var seriesStatus = cached?.seriesStatus
                if let tmdbID = programme.show.ids.tmdb, catalogue.configured {
                    seriesStatus = try await catalogue.details(tmdbID: tmdbID, region: settings.region).seriesStatus
                }
                guard canApply() else { return }
                await EpisodeCatalogueCache.save(episodes, showID: programme.id, now: now, seriesStatus: seriesStatus)
                guard canApply() else { return }
                catalogueRevision += 1
            } catch { /* Keep the saved shared catalogue available offline. */ }
        }

        // Acknowledge queued shared writes only while holding the mutation lock.
        if synchronizeCloud, canApply(), let account,
           let pending = try? pendingSharedProgress(accountID: account), !pending.isEmpty {
            retryingSharedProgressInBackground = true
            busy = true
            status = String(localized: "Syncing shared progress…")
            await retryPendingSharedProgress(history: snapshot)
            busy = false
            retryingSharedProgressInBackground = false
        }
    }

    func refreshShow(_ show: Show, now: Date = Date(), history: [WatchedShow]? = nil) async {
        if await updateCatalogue(show, now: now, history: history) {
            await reschedule(prefetchArtwork: false)
        }
    }

    private func updateCatalogue(_ show: Show, now: Date, history: [WatchedShow]?) async -> Bool {
        var saved = false
        guard !busy, connected, !settings.demoMode, !PreviewEnvironment.isRunning,
              !refreshingShowIDs.contains(show.traktID),
              RefreshPolicy.isStale(show.catalogueUpdatedAt, interval: 21_600, now: now) else { return false }
        let id = show.traktID
        refreshingShowIDs.insert(id)
        defer { refreshingShowIDs.remove(id) }
        let account = settings.traktAccountID
        let revision = mutationRevision
        let region = settings.region
        do {
            let snapshot: [WatchedShow]
            if let history { snapshot = history } else { snapshot = try await viewing.watchedShows() }
            try Task.checkCancellation()
            guard !busy, mutationRevision == revision, settings.traktAccountID == account else { return false }
            let episodes = try await viewing.episodes(showID: id)
            guard !Task.isCancelled, !busy, mutationRevision == revision,
                  settings.traktAccountID == account, connected, !settings.demoMode,
                  show.modelContext != nil else { return false }
            merge(episodes, into: show)
            applyHistory(snapshot, to: show)
            catalogueRevision += 1
            show.catalogueUpdatedAt = now
            show.episodeIMDbIDsLoaded = true
            try context.save()
            saved = true
            publishWidgetSnapshot()
            if catalogue.configured, let tmdbID = show.tmdbID,
               RefreshPolicy.isStale(show.metadataUpdatedAt, interval: 86_400, now: now) || show.providerRegion != region || show.seriesStatus == nil {
                let details = try await catalogue.details(tmdbID: tmdbID, region: region)
                guard !Task.isCancelled, !busy, mutationRevision == revision,
                      settings.traktAccountID == account, settings.region == region,
                      show.modelContext != nil else { return false }
                show.overview = details.overview
                show.posterPath = details.posterPath
                show.providers = details.providers
                show.watchURL = details.watchURL
                show.seriesStatus = details.seriesStatus
                show.providerRegion = region
                show.metadataUpdatedAt = now
                try context.save()
            }
        } catch { /* Keep saved episodes even if metadata is unavailable. */ }
        return saved
    }

    private func applyHistory(_ history: [WatchedShow], to show: Show) {
        let snapshot = history.first { $0.show.id == show.traktID }
        var dates: [String: Date] = [:]
        for season in snapshot?.seasons ?? [] {
            for episode in season.episodes {
                dates["\(season.number):\(episode.number)"] = Dates.parse(episode.lastWatchedAt) ?? .distantPast
            }
        }
        for episode in show.episodes {
            let watchedAt = dates["\(episode.season):\(episode.number)"]
            if episode.watchedAt != watchedAt {
                episode.watchedAt = watchedAt
            }
        }
        do { try synchronizeManualProgress(with: [show]) }
        catch { errorMessage = error.localizedDescription }
    }

    private func clearData() throws {
        manualLibrary.activate(scope: settings.demoMode ? "demo" : (settings.traktAccountID ?? "local"))
        for show in try allShows() { context.delete(show) }
        try context.save()
        lastProgressAttempt = nil
        catalogueAttempts = [:]
        mutationRevision += 1
        settings.lastSync = nil; settings.hiddenShowIDs = []; settings.historyRevision = nil
        publishWidgetSnapshot()
    }
    func connect() async {
        guard !busy else { return }
        busy = true
        var signedIn = false
        let localManualEntries = settings.traktAccountID == nil && !settings.demoMode ? manualLibrary.entries : []
        do {
            queueCloudChanges()
            try await auth.signIn()
            signedIn = true
            let accountID = try await viewing.accountID()
            if settings.demoMode || settings.traktAccountID != accountID {
                cloudTask?.cancel()
                cloud.deactivate()
                try clearData()
            }
            settings.traktAccountID = accountID
            manualLibrary.activate(scope: accountID)
            for entry in localManualEntries where !manualLibrary.containsRecord(id: entry.id) {
                try manualLibrary.save(entry)
            }
            sharedShows.activate(accountID: accountID)
            settings.demoMode = false; connected = true
        } catch {
            if signedIn {
                // Never associate newly issued tokens with the previous account's cloud library.
                try? auth.disconnect()
                connected = false
                cloud.deactivate()
                settings.traktAccountID = nil
                manualLibrary.activate(scope: settings.demoMode ? "demo" : "local")
                sharedShows.activate(accountID: nil)
            }
            errorMessage = error.localizedDescription
        }
        busy = false
        if connected && !settings.demoMode { await refresh() }
    }
    func disconnect() async {
        guard !busy else { return }
        do {
            queueCloudChanges()
            cloudTask?.cancel()
            cloud.deactivate()
            settings.traktAccountID = nil
            sharedShows.activate(accountID: nil)
            try auth.disconnect(); connected = false
            try clearData(); settings.demoMode = false
            manualLibrary.activate(scope: "local")
            await reschedule()
        } catch { errorMessage = error.localizedDescription }
    }
    func useDemo() async {
        guard !busy else { return }
        do {
            queueCloudChanges()
            cloudTask?.cancel()
            cloud.deactivate()
            settings.traktAccountID = nil
            sharedShows.activate(accountID: nil)
            try auth.disconnect(); connected = false
            try clearData(); settings.demoMode = true
            manualLibrary.activate(scope: "demo")
            try seedDemo(); await reschedule()
        } catch { errorMessage = error.localizedDescription }
    }
    func refresh(syncCloudFirst: Bool = true, showIDs: Set<Int>? = nil) async {
        guard !busy else { return }
        if settings.demoMode { status = "Demo data · connect Trakt for your shows"; return }
        guard connected else { errorMessage = "Connect Trakt in Settings to import your shows."; return }
        if syncCloudFirst { await syncCloud() }
        guard !busy else { return }
        busy = true; status = "Importing your shows…"
        defer { busy = false }
        do {
            let service = viewing
            let watched = try await service.watchedShows()
            await retryPendingSharedProgress(history: watched)
            let listed = showIDs == nil ? try await service.watchlist() : []
            var remote: [Int: RemoteShow] = [:]
            for show in watched.map(\.show) + listed { remote[show.id] = show }
            var local = Dictionary(uniqueKeysWithValues: try allShows().map { ($0.traktID, $0) })
            for show in local.values where show.isFollowing && remote[show.traktID] == nil {
                remote[show.traktID] = RemoteShow(title: show.title, year: nil, ids: IDs(trakt: show.traktID, tmdb: show.tmdbID, imdb: show.imdbID))
            }
            var failures: [String] = [], metadataFailures = 0
            var metadataError: String?
            let now = Date()
            for source in remote.values.sorted(by: { $0.title < $1.title }) where !settings.hiddenShowIDs.contains(source.id) && (showIDs == nil || showIDs?.contains(source.id) == true) {
                try Task.checkCancellation()
                status = "Updating \(source.title)…"
                let show = local[source.id] ?? Show(traktID: source.id, tmdbID: source.ids.tmdb, title: source.title, imdbID: source.ids.imdb)
                if local[source.id] == nil {
                    context.insert(show); local[source.id] = show
                    show.notificationsEnabled = cloudDecode(Bool.self, key: "reminders:\(source.id)") ?? false
                    show.reminderMinutes = cloudDecode(Int.self, key: "reminderTime:\(source.id)") ?? 540
                    show.notes = cloudDecode(String.self, key: "notes:\(source.id)") ?? ""
                }
                show.title = source.title; show.tmdbID = source.ids.tmdb; show.isFollowing = true
                if let imdbID = source.ids.imdb { show.imdbID = imdbID }
                do {
                    let episodes = try await service.refreshEpisodes(showID: source.id)
                    merge(episodes, into: show); show.catalogueUpdatedAt = now
                    show.episodeIMDbIDsLoaded = true
                    catalogueRevision += 1
                    // Apply a complete watched snapshot, including remote unwatch actions.
                    applyHistory(watched, to: show)
                } catch { failures.append(source.title) }
                if catalogue.configured, let tmdb = show.tmdbID,
                   show.metadataUpdatedAt == nil || show.providerRegion != settings.region || now.timeIntervalSince(show.metadataUpdatedAt!) > 86_400 {
                    do {
                        let data = try await catalogue.details(tmdbID: tmdb, region: settings.region)
                        show.overview = data.overview; show.posterPath = data.posterPath
                        show.providers = data.providers; show.watchURL = data.watchURL
                        show.providerRegion = settings.region; show.metadataUpdatedAt = now
                        show.seriesStatus = data.seriesStatus
                    } catch { metadataFailures += 1; metadataError = error.localizedDescription }
                }
                try context.save()
            }
            // Local follows persist even if Trakt removes them from the watchlist after viewing.
            if failures.isEmpty && showIDs == nil { settings.lastSync = now }
            status = showIDs == nil ? "Library refreshed" : "Selected programmes refreshed"
            if !failures.isEmpty { errorMessage = "Could not refresh episodes for: \(failures.joined(separator: ", ")). Cached data remains available. Pull to refresh to retry." }
            if metadataFailures > 0 {
                status += " · artwork and streaming details unavailable for \(metadataFailures) shows"
                if failures.isEmpty {
                    errorMessage = metadataError
                }
            }
            await reschedule()
        } catch { errorMessage = error.localizedDescription; status = "Refresh incomplete · showing cached data" }
    }
    private func merge(_ sources: [RemoteEpisode], into show: Show) {
        var indexed = Dictionary(show.episodes.map { ("\($0.season):\($0.number)", $0) },
                                 uniquingKeysWith: { first, _ in first })
        for source in sources {
            if let episode = indexed["\(source.season):\(source.number)"] {
                // Unchanged catalogue responses should not dirty every SwiftData model.
                let title = source.title ?? "Episode \(source.number)"
                let overview = source.overview ?? ""
                let firstAired = Dates.parse(source.firstAired)
                if episode.traktID != source.ids.trakt { episode.traktID = source.ids.trakt }
                if episode.title != title { episode.title = title }
                if episode.imdbID != source.ids.imdb { episode.imdbID = source.ids.imdb }
                if episode.overview != overview { episode.overview = overview }
                if episode.firstAired != firstAired { episode.firstAired = firstAired }
                if episode.runtime != source.runtime { episode.runtime = source.runtime }
            } else {
                let episode = Episode(showID: show.traktID, remote: source)
                episode.isSkipped = cloudDecode(Bool.self, key: "skip:" + episode.key) ?? false
                context.insert(episode); show.episodes.append(episode)
                indexed["\(source.season):\(source.number)"] = episode
            }
        }
        let keys = Set(sources.map { "\(show.traktID):\($0.season):\($0.number)" })
        for episode in show.episodes where !keys.contains(episode.key) { context.delete(episode) }
    }
    /// Called with the store's mutation lock held by the screen or widget.
    func updateSharedEpisodes(_ episodes: [RemoteEpisode], showID: Int, in list: HouseholdList,
                              action: SharedEpisodeAction, progress: (Int) -> Void = { _ in }) async throws {
        sharedUpdateInProgress = true
        defer { sharedUpdateInProgress = false }
        switch action {
        case .watched(let watched):
            status = watched ? String(localized: "Marking watched…") : String(localized: "Marking unwatched…")
        case .skipped(let skipped):
            status = skipped ? String(localized: "Skipping episodes…") : String(localized: "Restoring skipped episodes…")
        }
        guard settings.sharedShowsUpdateTraktHistory, !settings.demoMode,
              case .watched(let watched) = action else {
            try await sharedShows.updateEpisodes(episodes, showID: showID, in: list, action: action, progress: progress)
            return
        }
        defer {
            publishWidgetSnapshot()
            queueCloudChanges()
        }
        if watched {
            let eligible = episodes.filter { Dates.parse($0.firstAired).map { AirDates.hasAired($0) } != false }
            let confirmed = try await markTraktEpisodesWatched(eligible, showID: showID)
            try saveConfirmedWatches(eligible, showID: showID, confirmed: confirmed)
            let accepted = eligible.filter { confirmed[$0.ids.trakt] != nil }
            try await syncAndRetainSharedEpisodes(accepted, showID: showID, source: list, progress: progress)
            await reschedule()
            guard accepted.count == eligible.count else {
                throw APIError.message("Trakt could not find \(eligible.count - accepted.count) episodes. Confirmed watches were saved; refresh before retrying.")
            }
            return
        }
        let confirmed = try await markTraktEpisodesUnwatched(episodes, showID: showID)
        let accepted = episodes.filter { confirmed.contains($0.ids.trakt) }
        try await syncAndRetainSharedEpisodes(accepted, showID: showID, watched: false, source: list, progress: progress)
        guard accepted.count == episodes.count else {
            throw APIError.message("Trakt could not find some episodes. Confirmed removals were saved; refresh before retrying.")
        }
        await reschedule()
    }

    /// One history snapshot and at most one write, regardless of season length.
    func markTraktEpisodesWatched(_ episodes: [RemoteEpisode], showID: Int) async throws -> [Int: Date] {
        guard !episodes.isEmpty else { return [:] }
        let history = try await viewing.watchedShows().first { $0.show.id == showID }
        var existing: [String: Date] = [:]
        for season in history?.seasons ?? [] {
            for episode in season.episodes {
                existing["\(season.number):\(episode.number)"] = Dates.parse(episode.lastWatchedAt) ?? .distantPast
            }
        }
        var confirmed: [Int: Date] = [:]
        var missing: [Int] = []
        for episode in episodes {
            if let date = existing["\(episode.season):\(episode.number)"] {
                confirmed[episode.ids.trakt] = date
            } else {
                missing.append(episode.ids.trakt)
            }
        }
        try Task.checkCancellation()
        if !missing.isEmpty {
            let date = Date()
            let accepted = try await viewing.markWatched(episodeIDs: missing)
            for id in accepted where missing.contains(id) { confirmed[id] = date }
        }
        return confirmed
    }

    func markTraktEpisodesUnwatched(_ episodes: [RemoteEpisode], showID: Int) async throws -> Set<Int> {
        guard !episodes.isEmpty else { return [] }
        let history = try await viewing.watchedShows().first { $0.show.id == showID }
        let watched = Set(history?.seasons.flatMap { season in
            season.episodes.map { "\(season.number):\($0.number)" }
        } ?? [])
        let removals = Set(episodes.filter { watched.contains("\($0.season):\($0.number)") }.map(\.ids.trakt))
        var confirmed = Set(episodes.map(\.ids.trakt)).subtracting(removals)
        try Task.checkCancellation()
        if !removals.isEmpty {
            let accepted = try await viewing.markUnwatched(episodeIDs: removals.sorted())
            confirmed.formUnion(accepted.intersection(removals))
        }
        let local = try show(id: showID)
        for episode in episodes where confirmed.contains(episode.ids.trakt) {
            local?.episodes.first { $0.season == episode.season && $0.number == episode.number }?.watchedAt = nil
        }
        try context.save()
        if let local { try synchronizeManualProgress(with: [local]) }
        if !confirmed.isEmpty { settings.historyRevision = UUID().uuidString }
        return confirmed
    }

    private func saveConfirmedWatches(_ episodes: [RemoteEpisode], showID: Int, confirmed: [Int: Date]) throws {
        let local = try show(id: showID)
        for episode in episodes {
            guard let date = confirmed[episode.ids.trakt],
                  let saved = local?.episodes.first(where: { $0.season == episode.season && $0.number == episode.number }) else { continue }
            saved.watchedAt = date
            saved.isSkipped = false
        }
        try context.save()
        if let local { try synchronizeManualProgress(with: [local]) }
        if !confirmed.isEmpty { settings.historyRevision = UUID().uuidString }
    }

    private func remoteEpisode(_ episode: Episode) -> RemoteEpisode {
        RemoteEpisode(season: episode.season, number: episode.number, title: episode.title,
                      ids: IDs(trakt: episode.traktID, tmdb: nil), overview: episode.overview,
                      firstAired: episode.firstAired.map { Dates.string($0) }, runtime: episode.runtime)
    }

    func updateTraktProgress(_ episode: RemoteEpisode, showID: Int, watched: Bool) async throws {
        // Check the server, including for shared-only shows, so retries do not add another play.
        let history = try await viewing.watchedShows()
        let existing = history.first { $0.show.id == showID }?.seasons
            .first { $0.number == episode.season }?.episodes.first { $0.number == episode.number }
        if (existing != nil) != watched {
            try await viewing.setWatched(episodeID: episode.ids.trakt, watched: watched)
        }
        if let local = try show(id: showID)?.episodes
            .first(where: { $0.season == episode.season && $0.number == episode.number }) {
            local.watchedAt = watched ? (Dates.parse(existing?.lastWatchedAt) ?? Date()) : nil
            if watched { local.isSkipped = false }
            try context.save()
        }
        settings.historyRevision = UUID().uuidString
        publishWidgetSnapshot()
    }

    func refreshSharedShows() async {
        guard !settings.demoMode, !busy else { return }
        busy = true
        defer { busy = false }
        await sharedShows.refresh()
        await retryPendingSharedProgress()
        do {
            let enabledIDs = Set(try allShows().filter(\.notificationsEnabled).map(\.traktID))
            let programmes = sharedShows.lists.flatMap(\.programmes)
            var refreshedIDs: Set<Int> = []
            for programme in programmes where enabledIDs.contains(programme.id) {
                guard refreshedIDs.insert(programme.id).inserted else { continue }
                let episodes = try await TraktService(auth: auth).episodes(showID: programme.id)
                _ = try prepareSharedReminderShow(programme.show, episodes: episodes)
            }
        } catch { errorMessage = error.localizedDescription }
        await reschedule()
    }

    private struct PendingSharedProgress: Codable {
        let episode: RemoteEpisode
        let showID: Int
        let watched: Bool
        var key: String { "\(showID):\(episode.season):\(episode.number)" }
    }

    private func pendingSharedProgress(accountID: String) throws -> [String: PendingSharedProgress] {
        guard let data = UserDefaults.standard.data(forKey: "pendingSharedProgress:" + accountID) else { return [:] }
        return try JSONDecoder().decode([String: PendingSharedProgress].self, from: data)
    }

    private func savePendingSharedProgress(_ pending: [String: PendingSharedProgress], accountID: String) throws {
        UserDefaults.standard.set(try JSONEncoder().encode(pending), forKey: "pendingSharedProgress:" + accountID)
    }

    private func syncAndRetainSharedProgress(_ episode: RemoteEpisode, showID: Int, watched: Bool,
                                            source: HouseholdList? = nil) async throws {
        try await syncAndRetainSharedEpisodes([episode], showID: showID, watched: watched, source: source)
    }

    private func syncAndRetainSharedEpisodes(_ episodes: [RemoteEpisode], showID: Int, watched: Bool = true,
                                           source: HouseholdList? = nil,
                                           progress: (Int) -> Void = { _ in }) async throws {
        guard !episodes.isEmpty, settings.sharedShowsUpdateTraktHistory, !settings.demoMode,
              let accountID = settings.traktAccountID else {
            progress(episodes.count)
            return
        }
        // Journal the entire acknowledged batch before any CloudKit work, so a
        // failure on the first episode cannot lose the remaining shared updates.
        var pending = try pendingSharedProgress(accountID: accountID)
        for episode in episodes {
            let change = PendingSharedProgress(episode: episode, showID: showID, watched: watched)
            pending[change.key] = change
        }
        try savePendingSharedProgress(pending, accountID: accountID)
        do {
            sharedShows.activate(accountID: accountID)
            while sharedShows.loading { try await Task.sleep(for: .milliseconds(50)) }
            await sharedShows.refresh(reportErrors: false, automatic: true)
            if let message = sharedShows.refreshMessage { throw APIError.message(message) }
            var lists = sharedShows.lists.filter { $0.programmes.contains { $0.id == showID } }
            if let source, !lists.contains(where: { $0.id == source.id }) { lists.append(source) }
            for (index, list) in lists.enumerated() {
                guard let programme = list.programmes.first(where: { $0.id == showID }) else { continue }
                let changes = episodes.filter { episode in
                    let alreadyWatched = programme.episodes.contains { $0.id == episode.ids.trakt }
                    return alreadyWatched != watched
                        || (watched && programme.skippedEpisodeIDs?.contains(episode.ids.trakt) == true)
                }
                if !changes.isEmpty {
                    try await sharedShows.updateEpisodes(changes, showID: showID, in: list, action: .watched(watched)) { completed in
                        if index == lists.count - 1 { progress(episodes.count - changes.count + completed) }
                    }
                }
            }
            pending = try pendingSharedProgress(accountID: accountID)
            for episode in episodes { pending.removeValue(forKey: "\(showID):\(episode.season):\(episode.number)") }
            try savePendingSharedProgress(pending, accountID: accountID)
            progress(episodes.count)
        } catch {
            throw APIError.message("Your Trakt history is saved. Shared progress is waiting to sync; refresh to retry. \(error.localizedDescription)")
        }
    }

    /// Retry only the iCloud side of acknowledged Trakt writes, including after a relaunch.
    private func retryPendingSharedProgress(history snapshot: [WatchedShow]? = nil) async {
        guard settings.sharedShowsUpdateTraktHistory, !settings.demoMode, connected,
              let accountID = settings.traktAccountID else { return }
        do {
            let pending = try pendingSharedProgress(accountID: accountID)
            guard !pending.isEmpty else { return }
            let history: [WatchedShow]
            if let snapshot { history = snapshot } else { history = try await viewing.watchedShows() }
            var batches: [Int: [Bool: [RemoteEpisode]]] = [:]
            for change in pending.values {
                try Task.checkCancellation()
                guard settings.traktAccountID == accountID else { return }
                // A later action on another device (or while the toggle was off) wins over this retry.
                let watched = history.first { $0.show.id == change.showID }?.seasons
                    .first { $0.number == change.episode.season }?.episodes
                    .contains { $0.number == change.episode.number } == true
                batches[change.showID, default: [:]][watched, default: []].append(change.episode)
            }
            for showID in batches.keys.sorted() {
                for watched in [false, true] {
                    guard let episodes = batches[showID]?[watched] else { continue }
                    try Task.checkCancellation()
                    guard settings.traktAccountID == accountID else { return }
                    try await syncAndRetainSharedEpisodes(episodes, showID: showID, watched: watched)
                }
            }
        } catch {
            errorMessage = "Your Trakt history is saved. Shared progress is waiting to sync; refresh to retry. \(error.localizedDescription)"
        }
    }

    private func updatePersonalProgress(_ episode: Episode, watched: Bool) async throws {
        status = watched ? String(localized: "Marking watched…") : String(localized: "Marking unwatched…")
        if !settings.demoMode {
            if settings.sharedShowsUpdateTraktHistory, let showID = episode.show?.traktID {
                try await updateTraktProgress(remoteEpisode(episode), showID: showID, watched: watched)
            } else {
                try await viewing.setWatched(episodeID: episode.traktID, watched: watched)
            }
        }
        episode.watchedAt = watched ? (episode.watchedAt ?? Date()) : nil
        try context.save()
        if let show = episode.show { try synchronizeManualProgress(with: [show]) }
        if !settings.demoMode { settings.historyRevision = UUID().uuidString }
        if let showID = episode.show?.traktID {
            do {
                try await syncAndRetainSharedProgress(remoteEpisode(episode), showID: showID, watched: watched)
            } catch {
                throw APIError.message("Your Trakt history was updated, but shared progress could not finish syncing. \(error.localizedDescription) Refresh to retry the shared update.")
            }
        }
    }

    func setWatched(_ episode: Episode, watched: Bool) async {
        guard !busy, !watched || !episode.isScheduledInFuture else { return }
        busy = true; defer { busy = false }
        do {
            try await updatePersonalProgress(episode, watched: watched)
        } catch { errorMessage = error.localizedDescription }
        await reschedule()
    }
    func markSeasonWatched(_ show: Show, season: Int) async {
        let episodes = show.episodes.filter { $0.season == season && !$0.isScheduledInFuture }.sorted { $0.number < $1.number }
        await markWatched(episodes, in: show)
    }

    func updatePreviousSeasons(_ show: Show, before season: Int, watched: Bool) async {
        guard !busy, show.isFollowing else { return }
        let episodes = show.previousUnwatchedEpisodes(
            before: season, includeSpecials: watched && settings.includeSpecials
        )
        if watched {
            await markWatched(episodes, in: show)
        } else {
            await skipEpisodes(episodes)
        }
    }

    private func markWatched(_ episodes: [Episode], in show: Show) async {
        guard !busy else { return }
        busy = true
        seasonUpdateInProgress = true
        seasonUpdateCompleted = 0
        seasonUpdateTotal = episodes.count
        let previousStatus = status
        status = "Marking season watched…"
        defer {
            seasonUpdateInProgress = false
            busy = false
            status = previousStatus
        }

        do {
            let remote = episodes.map(remoteEpisode)
            if settings.demoMode {
                for episode in episodes {
                    episode.watchedAt = episode.watchedAt ?? Date()
                    episode.isSkipped = false
                }
                try context.save()
                try synchronizeManualProgress(with: [show])
                seasonUpdateCompleted = episodes.count
            } else {
                let confirmed = try await markTraktEpisodesWatched(remote, showID: show.traktID)
                try saveConfirmedWatches(remote, showID: show.traktID, confirmed: confirmed)
                let accepted = remote.filter { confirmed[$0.ids.trakt] != nil }
                try await syncAndRetainSharedEpisodes(accepted, showID: show.traktID) { completed in
                    seasonUpdateCompleted = completed
                }
                if accepted.count != remote.count {
                    errorMessage = "Trakt could not find \(remote.count - accepted.count) episodes. Confirmed watches were saved; refresh before retrying."
                }
            }
        } catch {
            errorMessage = "\(error.localizedDescription) Refresh before retrying to reconcile any watches already saved by Trakt."
        }
        await reschedule()
    }

    func skipSeason(_ show: Show, season: Int) async {
        await skipEpisodes(show.episodes.filter { $0.season == season })
    }

    private func skipEpisodes(_ episodes: [Episode]) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        for episode in episodes {
            episode.isSkipped = true
        }
        do { try context.save(); await reschedule() } catch { errorMessage = error.localizedDescription }
    }

    func skip(_ episode: Episode) async {
        guard !busy else { return }
        episode.isSkipped.toggle()
        do { try context.save(); await reschedule() } catch { errorMessage = error.localizedDescription }
    }
    func followManualMatch(_ source: RemoteShow, session: UUID) async throws {
        try validateManualSession(session)
        if settings.demoMode {
            if let existing = try show(id: source.id) { existing.isFollowing = true }
            else { context.insert(Show(traktID: source.id, tmdbID: source.ids.tmdb, title: source.title, imdbID: source.ids.imdb)) }
        } else {
            try await sharedShows.retainHistory(for: [source.id])
            try validateManualSession(session)
            try await viewing.follow(source)
            try validateManualSession(session)
            if let existing = try show(id: source.id) { existing.isFollowing = true }
            else { context.insert(Show(traktID: source.id, tmdbID: source.ids.tmdb, title: source.title, imdbID: source.ids.imdb)) }
        }
        settings.hiddenShowIDs.remove(source.id)
        sharedShows.showInMyShows(source.id)
        try context.save()
        queueCloudChanges()
    }

    func follow(_ source: RemoteShow) async -> Show? {
        guard !busy else { return nil }
        var added = false
        busy = true
        do {
            try await sharedShows.retainHistory(for: [source.id])
            try await viewing.follow(source)
            settings.hiddenShowIDs.remove(source.id)
            if let show = try show(id: source.id) { show.isFollowing = true }
            else { context.insert(Show(traktID: source.id, tmdbID: source.ids.tmdb, title: source.title, imdbID: source.ids.imdb)) }
            try context.save()
            added = true
        } catch { errorMessage = error.localizedDescription }
        busy = false
        await refresh(showIDs: [source.id])
        guard added, errorMessage == nil else { return nil }
        return try? show(id: source.id)
    }
    /// Called only for confirmed removals after checking all current shared memberships.
    /// Receipts prevent a later refresh from undoing an explicit removal from My Shows.
    func restoreRemovedSharedProgrammes(_ programmes: [SharedProgramme]) throws {
        guard let account = settings.traktAccountID, !settings.demoMode else { return }
        let key = "sharedRemovalReceipts:" + account
        var receipts = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        var changed = false
        for programme in programmes where programme.movedToPersonalLibrary != true
            && !sharedShows.showIDs.contains(programme.id) {
            let receipt = programme.removalID ?? programme.revision
            guard !receipts.contains(receipt),
                  cloudDecode(Bool.self, key: "sharedReturn:" + receipt) != true else { continue }
            if let show = try show(id: programme.id) {
                show.isFollowing = true
            } else {
                context.insert(Show(traktID: programme.id, tmdbID: programme.show.ids.tmdb,
                                    title: programme.show.title, imdbID: programme.show.ids.imdb))
            }
            settings.hiddenShowIDs.remove(programme.id)
            try context.save()
            // Persist the library before acknowledging the removal, so a failed save retries.
            queueCloudChanges()
            try cloud.captureValue(JSONEncoder().encode(true), for: "sharedReturn:" + receipt)
            receipts.insert(receipt)
            changed = true
        }
        UserDefaults.standard.set(Array(receipts), forKey: key)
        if changed {
            publishWidgetSnapshot()
            queueUpNextSnapshot(force: true)
            scheduleCloudSync()
            Task { [weak self] in
                guard let self, self.settings.traktAccountID == account else { return }
                await self.reschedule()
            }
        }
    }

    func returnToMyShows(_ programme: SharedProgramme, from list: HouseholdList) async throws {
        guard !busy else { throw APIError.message("Please wait for the current update to finish.") }
        busy = true
        defer { busy = false }
        let account = settings.traktAccountID
        // Establish the personal entry before removing the shared copy.
        try await sharedShows.retainHistory(for: [programme.id])
        try await viewing.follow(programme.show)
        guard settings.traktAccountID == account else { throw CancellationError() }
        if let show = try show(id: programme.id) {
            show.isFollowing = true
        } else {
            context.insert(Show(traktID: programme.id, tmdbID: programme.show.ids.tmdb, title: programme.show.title, imdbID: programme.show.ids.imdb))
        }
        settings.hiddenShowIDs.remove(programme.id)
        try context.save()
        try await sharedShows.remove(programme, from: list, movingToPersonalLibrary: true)
        guard settings.traktAccountID == account else { throw CancellationError() }
        sharedShows.showInMyShows(programme.id)
        await reschedule()
    }

    @discardableResult
    func hide(_ show: Show) async -> Bool {
        guard !busy else { return false }
        busy = true
        defer { busy = false }
        let account = settings.traktAccountID
        let id = show.traktID
        do {
            let removeData: Bool
            if settings.demoMode {
                removeData = !sharedShows.showIDs.contains(id)
            } else {
                removeData = try await sharedShows.discardRetainedHistory(id)
            }
            guard settings.traktAccountID == account else { throw CancellationError() }
            show.isFollowing = false
            settings.hiddenShowIDs.insert(id)
            sharedShows.showInMyShows(id, visible: false)
            if removeData {
                try await EpisodeCatalogueCache.remove(id)
                guard settings.traktAccountID == account else { throw CancellationError() }
                try removeLocalShowData(show)
            } else {
                try context.save()
            }
            await reschedule()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func removeLocalShowData(_ show: Show) throws {
        let id = show.traktID
        try cloud.clearShowPreferences(id)
        if let account = settings.traktAccountID {
            var pending = try pendingSharedProgress(accountID: account)
            pending = pending.filter { $0.value.showID != id }
            try savePendingSharedProgress(pending, accountID: account)
        }
        context.delete(show) // Episodes use a cascade relationship.
        try context.save()
        catalogueAttempts.removeValue(forKey: id)
        UpNextSnapshotCache.remove(scope: widgetAccountScope)
        upNext = nil
    }
    func loadProviders() async {
        do { providerOptions = try await catalogue.providers(region: settings.region) }
        catch { errorMessage = error.localizedDescription }
    }
    /// Keep the ordinary detail screen and Up Next consistent with a manual entry's watch action.
    func saveManualWatchInLocalShow(_ entry: ManualProgramme, release: ManualRelease) throws {
        guard entry.kind == .show, let showID = entry.traktID, let episodeID = release.traktID else { return }
        mutationRevision += 1
        if let episode = try show(id: showID)?.episodes.first(where: { $0.traktID == episodeID }) {
            episode.watchedAt = release.watchedAt
            if release.watchedAt != nil { episode.isSkipped = false }
            try context.save()
        }
        settings.historyRevision = UUID().uuidString
        publishWidgetSnapshot()
        queueUpNextSnapshot(force: true)
    }

    private func synchronizeManualProgress(with shows: [Show]) throws {
        let showsByID = Dictionary(shows.map { ($0.traktID, $0) }, uniquingKeysWith: { first, _ in first })
        for entry in manualLibrary.entries where entry.kind == .show {
            guard let id = entry.traktID, let show = showsByID[id] else { continue }
            let watched = Dictionary(show.episodes.compactMap { episode -> (Int, Date)? in
                episode.watchedAt.map { (episode.traktID, $0) }
            }, uniquingKeysWith: { first, _ in first })
            var updated = ManualSchedule.adoptingHistory(entry, watched: watched,
                                                         knownEpisodeIDs: Set(show.episodes.map(\.traktID)))
            if updated != entry {
                updated.revision = UUID()
                try manualLibrary.save(updated)
            }
        }
    }

    func reschedule(prefetchArtwork: Bool = true) async {
        guard !AppStoreScreenshotMode.isEnabled, !PreviewEnvironment.isRunning else { return }
        let shows = try? allShows()
        publishWidgetSnapshot(prefetchArtwork: prefetchArtwork)
        queueCloudChanges()
        if let shows { await Notifications.rebuild(shows: shows, sharedProgrammes: sharedShows.lists.flatMap(\.programmes), includeSpecials: settings.includeSpecials, demo: settings.demoMode) }
    }
    func prepareSharedReminderShow(_ source: RemoteShow, episodes: [RemoteEpisode]) throws -> Show {
        let existing = try show(id: source.id)
        let show = existing ?? Show(traktID: source.id, tmdbID: source.ids.tmdb, title: source.title, imdbID: source.ids.imdb)
        if existing == nil {
            show.isFollowing = false
            show.notificationsEnabled = cloudDecode(Bool.self, key: "reminders:\(source.id)") ?? false
            show.reminderMinutes = cloudDecode(Int.self, key: "reminderTime:\(source.id)") ?? 540
            show.notes = cloudDecode(String.self, key: "notes:\(source.id)") ?? ""
            context.insert(show)
        }
        merge(episodes, into: show)
        try context.save()
        return show
    }

    func saveSharedReminders(_ show: Show, enabled: Bool, date: Date) throws {
        show.notificationsEnabled = enabled
        let components = Calendar.current.dateComponents([.hour, .minute], from: date)
        show.reminderMinutes = (components.hour ?? 9) * 60 + (components.minute ?? 0)
        try context.save()
        queueCloudChanges()
    }

    func setNotes(_ show: Show, notes: String) {
        guard show.notes != notes else { return }
        show.notes = notes
        do {
            try context.save()
            guard !applyingCloudChanges, !settings.demoMode, connected,
                  cloud.accountID == settings.traktAccountID, cloud.accountID != nil else { return }
            try cloud.captureValue(JSONEncoder().encode(notes), for: "notes:\(show.traktID)")
            scheduleCloudSync()
        } catch { errorMessage = error.localizedDescription }
    }

    func setReminderTime(_ show: Show, date: Date) {
        let components = Calendar.current.dateComponents([.hour, .minute], from: date)
        show.reminderMinutes = (components.hour ?? 9) * 60 + (components.minute ?? 0)
        do {
            try context.save()
            Task { await reschedule() }
        } catch { errorMessage = error.localizedDescription }
    }

    func enableNotifications(_ show: Show, enabled: Bool) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            if enabled && !settings.demoMode {
                guard try await Notifications.requestPermission() else { throw APIError.message("Notifications are disabled. Enable them in iPhone Settings.") }
            }
            show.notificationsEnabled = enabled; try context.save(); await reschedule()
        } catch { errorMessage = error.localizedDescription }
    }
    private func cloudSnapshot() throws -> [String: Data] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var snapshot: [String: Data] = [
            "onlyMyServices": try encoder.encode(settings.highlightAvailableServices),
            "region": try encoder.encode(settings.region),
            "specials": try encoder.encode(settings.includeSpecials),
            "sharedShowsUpdateTraktHistory": try encoder.encode(settings.sharedShowsUpdateTraktHistory),
            "providers": try encoder.encode(settings.selectedProviders.sorted())
        ]
        try settings.prepareProfilePhotoForSync()
        if let photo = settings.profilePhotoData { snapshot["profilePhoto"] = photo }
        if let revision = settings.historyRevision { snapshot["historyRevision"] = try encoder.encode(revision) }
        for show in try allShows() where show.traktID > 0 {
            let source = RemoteShow(title: show.title, year: nil, ids: IDs(trakt: show.traktID, tmdb: show.tmdbID, imdb: show.imdbID))
            snapshot["show:\(show.traktID)"] = try encoder.encode(source)
            snapshot["following:\(show.traktID)"] = try encoder.encode(show.isFollowing && !settings.hiddenShowIDs.contains(show.traktID))
            snapshot["reminders:\(show.traktID)"] = try encoder.encode(show.notificationsEnabled)
            snapshot["reminderTime:\(show.traktID)"] = try encoder.encode(show.reminderMinutes)
            snapshot["notes:\(show.traktID)"] = try encoder.encode(show.notes)
            for episode in show.episodes where episode.isSkipped || cloud.data(for: "skip:" + episode.key) != nil {
                snapshot["skip:" + episode.key] = try encoder.encode(episode.isSkipped)
            }
        }
        // Keep hidden preferences even if their cached catalogue has already been removed.
        for id in settings.hiddenShowIDs {
            snapshot["following:\(id)"] = try encoder.encode(false)
        }
        snapshot.merge(try manualLibrary.cloudSnapshot()) { _, new in new }
        return snapshot
    }

    private func cloudDecode<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = cloud.data(for: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func applyCloudValues() throws {
        applyingCloudChanges = true
        defer { applyingCloudChanges = false }
        try manualLibrary.applyCloud(cloud.values)
        if let photo = cloud.data(for: "profilePhoto") {
            try settings.applyProfilePhotoData(photo)
        }
        if let revision = cloudDecode(String.self, key: "historyRevision"), revision != settings.historyRevision {
            settings.historyRevision = revision
            settings.lastSync = nil
        }
        if let filter = cloudDecode(Bool.self, key: "onlyMyServices") { settings.highlightAvailableServices = filter }
        if let region = cloudDecode(String.self, key: "region") { settings.region = region }
        if let specials = cloudDecode(Bool.self, key: "specials") { settings.includeSpecials = specials }
        if let sharedHistory = cloudDecode(Bool.self, key: "sharedShowsUpdateTraktHistory") { settings.sharedShowsUpdateTraktHistory = sharedHistory }
        if let providers = cloudDecode([Int].self, key: "providers") { settings.selectedProviders = Set(providers) }
        var shows = Dictionary(uniqueKeysWithValues: try allShows().map { ($0.traktID, $0) })
        for (key, data) in cloud.values where key.hasPrefix("show:") {
            if data.isEmpty {
                if let id = Int(key.dropFirst("show:".count)),
                   !sharedShows.showIDs.contains(id), let show = shows.removeValue(forKey: id) {
                    context.delete(show)
                }
                continue
            }
            let source = try JSONDecoder().decode(RemoteShow.self, from: data)
            if shows[source.id] == nil {
                let show = Show(traktID: source.id, tmdbID: source.ids.tmdb, title: source.title, imdbID: source.ids.imdb)
                context.insert(show)
                shows[source.id] = show
            }
        }
        for (key, data) in cloud.values where key.hasPrefix("following:") {
            guard let id = Int(key.dropFirst("following:".count)) else { continue }
            let following = try JSONDecoder().decode(Bool.self, from: data)
            if following { settings.hiddenShowIDs.remove(id) } else { settings.hiddenShowIDs.insert(id) }
            shows[id]?.isFollowing = following
        }
        for show in shows.values {
            if let notes = cloudDecode(String.self, key: "notes:\(show.traktID)") {
                show.notes = notes
            }
            if let enabled = cloudDecode(Bool.self, key: "reminders:\(show.traktID)") {
                show.notificationsEnabled = enabled
            }
            if let minutes = cloudDecode(Int.self, key: "reminderTime:\(show.traktID)"), (0..<1440).contains(minutes) {
                show.reminderMinutes = minutes
            }
            for episode in show.episodes {
                if let skipped = cloudDecode(Bool.self, key: "skip:" + episode.key) {
                    episode.isSkipped = skipped
                }
            }
        }
        try context.save()
        try cloud.accept(cloudSnapshot())
    }

    func queueCloudChanges() {
        guard !applyingCloudChanges, !settings.demoMode, connected, cloud.accountID != nil else { return }
        do { try cloud.capture(cloudSnapshot()) } catch { cloud.report(error) }
        scheduleCloudSync()
    }

    private func scheduleCloudSync() {
        guard cloud.pendingCount > 0, !cloudSyncInProgress else { return }
        cloudTask?.cancel()
        cloudTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            guard let self else { return }
            await self.syncCloud()
        }
    }

    func syncCloud(automatic: Bool = false) async {
        guard !busy, !cloudSyncInProgress, connected, !settings.demoMode else { return }
        // Idle polling is infrequent; explicit refreshes and queued edits bypass this throttle.
        if automatic, cloud.accountID == settings.traktAccountID, let lastCloudAttempt {
            let interval: TimeInterval = cloud.pendingCount > 0 ? 60 : 300
            guard Date().timeIntervalSince(lastCloudAttempt) >= interval else { return }
        }
        cloudSyncInProgress = true
        lastCloudAttempt = Date()
        defer { cloudSyncInProgress = false }
        do {
            if settings.traktAccountID == nil {
                let accountID = try await viewing.accountID()
                guard connected, !settings.demoMode else { return }
                let localEntries = manualLibrary.entries
                settings.traktAccountID = accountID
                manualLibrary.activate(scope: accountID)
                for entry in localEntries where !manualLibrary.containsRecord(id: entry.id) {
                    try manualLibrary.save(entry)
                }
            }
            guard let accountID = settings.traktAccountID else { return }
            if cloud.accountID != accountID {
                try cloud.activate(accountID: accountID)
                lastAppliedCloudValues = [:]
                try cloud.capture(cloudSnapshot(), initial: cloud.values.isEmpty)
            } else {
                try cloud.capture(cloudSnapshot())
            }
            await cloud.synchronize()
            guard connected, !settings.demoMode, settings.traktAccountID == accountID,
                  cloud.accountID == accountID, !busy else { return }
            // Capture edits made while the network request was suspended before applying remote values.
            try cloud.capture(cloudSnapshot())
            let values = cloud.values
            if values != lastAppliedCloudValues {
                try applyCloudValues()
                publishWidgetSnapshot()
                lastAppliedCloudValues = cloud.values
                if let shows = try? allShows() {
                    await Notifications.rebuild(shows: shows, sharedProgrammes: sharedShows.lists.flatMap(\.programmes), includeSpecials: settings.includeSpecials, demo: false)
                }
            }
        } catch { cloud.report(error) }
    }

    func episode(forWidgetLink link: WidgetEpisodeLink) -> Episode? {
        guard link.accountScope == widgetAccountScope else { return nil }
        let key = link.episodeKey
        var descriptor = FetchDescriptor<Episode>(predicate: #Predicate { $0.key == key })
        descriptor.fetchLimit = 1
        guard let episode = try? context.fetch(descriptor).first, let show = episode.show,
              show.isFollowing, !settings.hiddenShowIDs.contains(show.traktID) else { return nil }
        return episode
    }

    var widgetAccountScope: String {
        settings.demoMode ? "demo" : (settings.traktAccountID ?? "")
    }

    func widgetLibrary() throws -> WidgetLibrary {
        guard settings.demoMode || connected else { return .empty }
        return try Self.widgetLibrary(context: context, accountScope: widgetAccountScope,
                                      hiddenShowIDs: settings.hiddenShowIDs, includeSpecials: settings.includeSpecials)
    }

    nonisolated static func widgetLibrary(context: ModelContext, accountScope: String,
                                         hiddenShowIDs: Set<Int>, includeSpecials: Bool,
                                         now: Date = Date()) throws -> WidgetLibrary {
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: AirDates.day(now))
            ?? AirDates.day(now).addingTimeInterval(86_400)
        let shows = try context.fetch(Show.followed)
            .filter { !hiddenShowIDs.contains($0.traktID) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            .map { show in
                let showID = show.traktID
                let minimumSeason = includeSpecials ? 0 : 1
                let unknownDate = Date.distantPast
                let order = [SortDescriptor(\Episode.season), SortDescriptor(\Episode.number)]
                var aired = FetchDescriptor<Episode>(predicate: #Predicate {
                    $0.show?.traktID == showID && $0.watchedAt == nil && !$0.isSkipped
                        && $0.season >= minimumSeason && $0.firstAired != nil
                        && ($0.firstAired ?? unknownDate) < tomorrow
                }, sortBy: order)
                aired.fetchLimit = 1
                let future = FetchDescriptor<Episode>(predicate: #Predicate {
                    $0.show?.traktID == showID && $0.watchedAt == nil && !$0.isSkipped
                        && $0.season >= minimumSeason && ($0.firstAired ?? unknownDate) >= tomorrow
                }, sortBy: order)
                // Actions publish a fresh snapshot, so only the next aired episode is needed.
                // Keep future episodes for correct timeline transitions, including out-of-order air dates.
                let candidates = try context.fetch(aired) + context.fetch(future)
                let episodes = candidates.compactMap { episode -> WidgetEpisode? in
                    guard let firstAired = episode.firstAired else { return nil }
                    return WidgetEpisode(
                        id: episode.key, season: episode.season, number: episode.number,
                        title: episode.title, overview: episode.overview,
                        firstAired: firstAired, runtime: episode.runtime
                    )
                }.sorted { ($0.season, $0.number) < ($1.season, $1.number) }
                return WidgetShow(id: show.traktID, title: show.title, episodes: episodes, posterPath: show.posterPath)
            }
        return WidgetLibrary(accountScope: accountScope, shows: shows)
    }

    /// Resolve persisted relationships in a context created off the main actor.
    func publishStartupWidgetSnapshot() {
        guard !AppStoreScreenshotMode.isEnabled, !PreviewEnvironment.isRunning else { return }
        let container = context.container
        let accountScope = widgetAccountScope
        let hiddenShowIDs = settings.hiddenShowIDs
        let includeSpecials = settings.includeSpecials
        let enabled = settings.demoMode || connected
        let revision = widgetPublicationRevision
        Task { [weak self] in
            do {
                let library = try await Task.detached(priority: .utility) {
                    guard enabled else { return WidgetLibrary.empty }
                    let context = ModelContext(container)
                    return try Self.widgetLibrary(context: context, accountScope: accountScope,
                                                  hiddenShowIDs: hiddenShowIDs, includeSpecials: includeSpecials)
                }.value
                // A refresh, account change, or preference edit may have published newer data.
                guard let self, self.widgetPublicationRevision == revision else { return }
                self.publishWidgetSnapshot(library: library)
            } catch {
                Logger(subsystem: "net.andrewroland.WatchMate", category: "Widget")
                    .error("Could not load startup widget data: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    func publishWidgetSnapshot(errorShowID: Int? = nil, message: String? = nil, prefetchArtwork: Bool = false) {
        queueUpNextSnapshot()
        // Batch automatic refresh publications, but keep user actions and errors immediate.
        if backgroundRefreshInProgress && !busy && errorShowID == nil && !prefetchArtwork {
            widgetPublicationPending = true
            return
        }
        widgetPublicationPending = false
        publishWidgetSnapshot(library: nil, errorShowID: errorShowID, message: message, prefetchArtwork: prefetchArtwork)
    }

    private func publishWidgetSnapshot(library: WidgetLibrary?, errorShowID: Int? = nil, message: String? = nil, prefetchArtwork: Bool = false) {
        guard !AppStoreScreenshotMode.isEnabled, !PreviewEnvironment.isRunning else { return }
        widgetPublicationRevision += 1
        do {
            var library = try library ?? widgetLibrary()
            let names = sharedShows.widgetListNames
            library.shows = library.shows.map { show in
                var show = show
                show.sharedListNames = names[show.id]
                return show
            }
            library.errorShowID = errorShowID
            library.errorMessage = message
            if try WidgetSnapshotStore.write(library) {
                WidgetCenter.shared.reloadTimelines(ofKind: WidgetSnapshotStore.kind)
            }
            if prefetchArtwork, widgetArtworkTask == nil, catalogue.configured, !settings.demoMode {
                widgetArtworkTask = Task { [weak self] in
                    guard let self else { return }
                    await self.prepareWidgetArtwork()
                    self.widgetArtworkTask = nil
                }
            }
        } catch {
            Logger(subsystem: "net.andrewroland.WatchMate", category: "Widget")
                .error("Could not publish widget data: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Cache metadata ahead of time; WidgetKit downloads images before rendering its timeline.
    private func prepareWidgetArtwork(showID: Int? = nil) async {
        guard catalogue.configured, !settings.demoMode, let shows = try? allShows() else { return }
        let scope = widgetAccountScope
        var changed = false
        var requests = 0
        for show in shows where show.isFollowing && (showID == nil || show.traktID == showID) {
            guard let tmdbID = show.tmdbID else { continue }
            let candidates = Array(waiting(show).prefix(2)) + Array(upcoming(show).prefix(1))
            for episode in candidates {
                guard !Task.isCancelled, scope == widgetAccountScope else { return }
                if let cached = WidgetArtworkStore.read(for: episode.key),
                   !cached.paths.isEmpty || Date().timeIntervalSince(cached.fetchedAt) < 86_400 { continue }
                guard requests < 5 else { break }
                requests += 1
                do {
                    let paths = try await catalogue.episodeArtwork(tmdbID: tmdbID, season: episode.season, episode: episode.number)
                    try WidgetArtworkStore.write(paths: paths, for: episode.key)
                    changed = true
                } catch {
                    // The widget can still use the programme poster from its snapshot.
                }
            }
        }
        if changed { WidgetCenter.shared.reloadTimelines(ofKind: WidgetSnapshotStore.kind) }
    }

    /// Acts on the episode rendered in the widget, never on a newly advanced episode.
    func performWidgetAction(showID: Int, episodeKey: String, accountScope: String, markWatched: Bool) async throws {
        guard !busy else {
            publishWidgetSnapshot(errorShowID: showID, message: String(localized: WidgetActionError.busy.localizedStringResource))
            throw WidgetActionError.busy
        }
        guard !accountScope.isEmpty, accountScope == widgetAccountScope,
              settings.demoMode || connected,
              let show = try show(id: showID), show.isFollowing,
              !settings.hiddenShowIDs.contains(showID),
              let episode = show.episodes.first(where: { $0.key == episodeKey }) else {
            publishWidgetSnapshot()
            throw WidgetActionError.changed
        }
        // Replayed taps must not add another Trakt play or toggle a skip back off.
        guard episode.watchedAt == nil, !episode.isSkipped else {
            // A previous attempt may have saved Trakt before a shared-list write failed.
            if markWatched && episode.watchedAt != nil {
                busy = true
                defer { busy = false }
                do {
                    try await syncAndRetainSharedProgress(remoteEpisode(episode), showID: showID, watched: true)
                } catch {
                    publishWidgetSnapshot(errorShowID: showID, message: error.localizedDescription)
                    throw WidgetActionError.updateFailed
                }
            }
            publishWidgetSnapshot()
            return
        }
        guard waiting(show).first?.key == episodeKey else {
            publishWidgetSnapshot()
            throw WidgetActionError.changed
        }
        busy = true
        do {
            if markWatched {
                try await updatePersonalProgress(episode, watched: true)
            } else {
                episode.isSkipped = true
            }
            try context.save()
            if markWatched && !settings.demoMode { settings.historyRevision = UUID().uuidString }
        } catch {
            context.rollback()
            busy = false
            errorMessage = error.localizedDescription
            publishWidgetSnapshot(errorShowID: showID, message: String(localized: WidgetActionError.updateFailed.localizedStringResource))
            throw WidgetActionError.updateFailed
        }
        await reschedule()
        busy = false
        await prepareWidgetArtwork(showID: showID)
        // Capture and attempt to send skips/history revisions before background execution ends.
        await syncCloud()
    }

    private func seedDemo() throws {
        try DemoLibrary.seed(in: context)
        sharedShows.prepareDemo(shows: try allShows())
        providerOptions = Array(Set(try allShows().flatMap(\.providers))).sorted { $0.name < $1.name }
        status = "Demo data · sample viewing progress"
    }
}
