import Foundation
import Observation
import CryptoKit

@MainActor @Observable
final class ManualLibrary {
    private(set) var entries: [ManualProgramme] = []
    private(set) var checking = false
    private(set) var loadError: String?
    private var records: [ManualProgramme] = []
    private var scope: String?
    private(set) var session = UUID()
    private var fileURL: URL?
    private let directory: URL
    private let inMemory: Bool

    init(directory: URL = URL.applicationSupportDirectory.appending(path: "ManualLibrary", directoryHint: .isDirectory), inMemory: Bool = PreviewEnvironment.isRunning) {
        self.directory = directory
        self.inMemory = inMemory
    }

    func activate(scope: String) {
        guard self.scope != scope else { return }
        self.scope = scope
        session = UUID()
        records = []
        entries = []
        loadError = nil
        if scope == "demo" || inMemory {
            fileURL = nil
            records = scope == "demo" ? ManualDemoData.entries() : []
            rebuild()
            return
        }
        let key = SHA256.hash(data: Data(scope.utf8)).map { String(format: "%02x", $0) }.joined()
        let url = directory.appending(path: key + ".json")
        fileURL = url
        do {
            if FileManager.default.fileExists(atPath: url.path) {
                records = try JSONDecoder().decode([ManualProgramme].self, from: Data(contentsOf: url))
            }
            rebuild()
        } catch { loadError = error.localizedDescription }
    }

    private func rebuild() {
        entries = records.filter { !$0.deleted }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    func validateSession(_ expected: UUID) throws {
        guard session == expected else { throw CancellationError() }
        try Task.checkCancellation()
    }

    func save(_ entry: ManualProgramme) throws {
        var next = records.filter { $0.id != entry.id }
        next.append(entry)
        try commit(next)
    }

    private func commit(_ next: [ManualProgramme]) throws {
        guard next != records else { return }
        if scope != "demo" && !inMemory {
            guard loadError == nil, let fileURL else {
                throw APIError.message(loadError ?? "The manual library is not ready.")
            }
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(next).write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
        records = next
        rebuild()
    }

    func containsRecord(id: UUID) -> Bool { records.contains { $0.id == id } }

    func personalEntries(shared: [ManualProgramme]) -> [ManualProgramme] {
        entries.filter { entry in !shared.contains { entry.representsSameProgramme(as: $0) } }
    }

    /// Remember each removal even after a personal deletion, so refresh cannot resurrect it.
    func restoreRemoved(_ removed: [ManualProgramme], shared: [ManualProgramme]) throws {
        var next = records
        for entry in removed where entry.convertedToTrakt != true && !shared.contains(where: { entry.representsSameProgramme(as: $0) }) {
            let index = next.firstIndex { $0.representsSameProgramme(as: entry) }
            var restored = index.map { next[$0] } ?? entry
            guard !(restored.handledSharedRemovals ?? []).contains(entry.revision) else { continue }
            // Keep existing personal watches; add releases that only existed in the shared list.
            if index != nil {
                let keys = Set(restored.episodes.map { "\($0.season):\($0.number)" })
                restored.episodes += entry.episodes.filter { !keys.contains("\($0.season):\($0.number)") }
            }
            restored.deleted = false
            restored.revision = UUID()
            restored.handledSharedRemovals = (restored.handledSharedRemovals ?? []) + [entry.revision]
            if let index { next[index] = restored } else { next.append(restored) }
        }
        try commit(next)
    }

    func cloudSnapshot() throws -> [String: Data] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try Dictionary(uniqueKeysWithValues: records.map { ("manual:" + $0.id.uuidString, try encoder.encode($0)) })
    }

    func applyCloud(_ values: [String: Data]) throws {
        var next = records
        var indexes = Dictionary(uniqueKeysWithValues: next.enumerated().map { ($0.element.id, $0.offset) })
        for (key, data) in values where key.hasPrefix("manual:") && !data.isEmpty {
            let entry = try JSONDecoder().decode(ManualProgramme.self, from: data)
            guard key == "manual:" + entry.id.uuidString else { continue }
            if let index = indexes[entry.id] {
                next[index] = entry
            } else {
                indexes[entry.id] = next.count
                next.append(entry)
            }
        }
        // Decode the complete batch first; publish and write once, only if anything changed.
        try commit(next)
    }

    func checkAll(store: AppStore, automatic: Bool) async {
        guard !checking, !store.busy, store.settings.demoMode || store.connected else { return }
        checking = true
        let account = session
        defer { checking = false }
        let personal = store.personalManualEntries.map { ManualLocation(programme: $0) }
        let shared = store.sharedShows.lists.flatMap { list in
            list.manualProgrammes.map { ManualLocation(programme: $0, listID: list.id) }
        }
        var refreshedShows = Set<Int>()
        for location in personal + shared {
            guard !Task.isCancelled, account == session else { return }
            let entry = location.programme
            guard (automatic || !entry.isTrackedMovie), entry.needsCheck(automatic: automatic) else { continue }
            do {
                let refreshCatalogue = entry.kind != .show || entry.traktID.map { refreshedShows.insert($0).inserted } != false
                var checked = try await store.checkManual(entry, refreshCatalogue: refreshCatalogue)
                guard account == session else { return }
                checked.lastChecked = Date()
                try await store.finishManualCheck(checked, original: entry, listID: location.listID)
            } catch is CancellationError {
                return
            } catch {
                guard account == session else { return }
                var failed = entry
                failed.lastChecked = Date()
                failed.checkMessage = error.localizedDescription
                try? await store.saveManual(failed, listID: location.listID, expectedRevision: entry.revision)
            }
        }
    }
}

struct ManualLocation: Identifiable {
    let programme: ManualProgramme
    var listID: String?
    var id: String { (listID ?? "personal") + ":" + programme.id.uuidString }
}

extension AppStore {
    func validateManualSession(_ session: UUID) throws {
        guard !busy else { throw APIError.message("Wait for the current account operation to finish, then try again.") }
        try manualLibrary.validateSession(session)
    }

    var personalManualEntries: [ManualProgramme] {
        manualLibrary.personalEntries(shared: sharedShows.lists.flatMap(\.manualProgrammes))
    }

    func restoreRemovedManualProgrammes(_ entries: [ManualProgramme]) throws {
        try manualLibrary.restoreRemoved(entries, shared: sharedShows.lists.flatMap(\.manualProgrammes))
        queueCloudChanges()
    }

    func moveManual(_ entry: ManualProgramme, to listID: String) async throws {
        let session = manualLibrary.session
        try validateManualSession(session)
        try validateManualRevision(entry, listID: nil)
        guard let list = sharedShows.lists.first(where: { $0.id == listID }) else {
            throw APIError.message("This shared list is no longer available.")
        }
        guard !list.manualProgrammes.contains(where: { entry.representsSameProgramme(as: $0) }) else {
            throw APIError.message("This programme is already in that shared list.")
        }
        var shared = entry
        shared.revision = UUID()
        // Publish the shared destination first. A failed write leaves My Shows intact.
        try await sharedShows.saveManual(shared, in: list, expectedRevision: nil)
        try validateManualSession(session)
    }

    var manualLocations: [ManualLocation] {
        personalManualEntries.map { ManualLocation(programme: $0) }
            + sharedShows.lists.flatMap { list in list.manualProgrammes.map { ManualLocation(programme: $0, listID: list.id) } }
    }

    var manualReviewLocations: [ManualLocation] {
        manualLocations.filter { !$0.programme.isTrackedMovie }
    }

    func manualProgramme(id: UUID, listID: String?) -> ManualProgramme? {
        if let listID { return sharedShows.lists.first { $0.id == listID }?.manualProgrammes.first { $0.id == id } }
        return manualLibrary.entries.first { $0.id == id }
    }

    private func validateManualRevision(_ entry: ManualProgramme, listID: String?) throws {
        guard manualProgramme(id: entry.id, listID: listID)?.revision == entry.revision else {
            throw APIError.message("This entry changed. Open it again before saving.")
        }
    }

    func saveManual(_ entry: ManualProgramme, listID: String?, expectedRevision: UUID? = nil) async throws {
        try validateManualSession(manualLibrary.session)
        if expectedRevision == nil, let traktID = entry.traktID,
           let existing = manualLocations.first(where: {
               $0.listID == listID && $0.programme.kind == entry.kind && $0.programme.traktID == traktID && $0.programme.id != entry.id
           })?.programme {
            let combined = try ManualSchedule.appending(entry, to: existing)
            try await saveManual(combined, listID: listID, expectedRevision: existing.revision)
            return
        }
        var saved = entry
        saved.revision = UUID()
        if let listID {
            guard let list = sharedShows.lists.first(where: { $0.id == listID }) else {
                throw APIError.message("This shared list is no longer available.")
            }
            try await sharedShows.saveManual(saved, in: list, expectedRevision: expectedRevision)
        } else {
            if let expectedRevision, manualProgramme(id: entry.id, listID: nil)?.revision != expectedRevision {
                throw APIError.message("This entry changed. Open it again before saving.")
            }
            try manualLibrary.save(saved)
            queueCloudChanges()
        }
    }

    func checkManual(_ entry: ManualProgramme, refreshCatalogue: Bool = true) async throws -> ManualProgramme {
        if settings.demoMode || PreviewEnvironment.isRunning { return ManualDemoData.checked(entry) }
        let session = manualLibrary.session
        let service = TraktService(auth: auth)
        var checked = entry
        checked.lastChecked = Date()
        if let id = entry.traktID {
            if entry.kind == .show {
                let episodes = refreshCatalogue ? try await service.refreshEpisodes(showID: id) : try await service.episodes(showID: id)
                checked = ManualSchedule.reconcile(entry, episodes: episodes)
                checked.checkMessage = checked.hasUnmatchedReleases ? "Some episodes are still missing from Trakt." : "All scheduled episodes have Trakt matches."
            } else {
                let movie = try await service.manualMovie(id: id)
                if let index = checked.episodes.indices.first {
                    checked.episodes[index].traktID = id
                    checked.episodes[index].catalogueDay = movie.released
                }
                checked.checkMessage = "Movie checked on Trakt."
            }
        } else {
            checked.candidates = try await service.searchManual(entry.title, kind: entry.kind)
            checked.checkMessage = checked.candidates.isEmpty ? "No matches found. Manual tracking continues." : "Possible matches found. Review before linking."
        }
        try validateManualSession(session)
        checked.lastChecked = Date()
        return checked
    }

    func linkManual(_ entry: ManualProgramme, candidate: ManualCandidate, listID: String?) async throws {
        let session = manualLibrary.session
        var linked = entry
        if entry.traktID != candidate.traktID {
            for index in linked.episodes.indices {
                linked.episodes[index].traktID = nil
                linked.episodes[index].catalogueDay = nil
                linked.episodes[index].historySynced = false
                linked.episodes[index].useCatalogueDate = false
            }
        }
        linked.traktID = candidate.traktID
        if entry.tmdbID != candidate.tmdbID { linked.posterPath = nil }
        linked.tmdbID = candidate.tmdbID
        linked.year = candidate.year
        linked.candidates = []
        linked = try await checkManual(linked)
        if !settings.demoMode, let tmdbID = linked.tmdbID {
            linked.posterPath = try? await catalogue.manualPoster(tmdbID: tmdbID, kind: linked.kind)
        }
        try validateManualSession(session)
        try validateManualRevision(entry, listID: listID)
        guard entry.kind == .show else {
            try await saveManual(linked, listID: listID, expectedRevision: entry.revision)
            return
        }
        let show = RemoteShow(title: candidate.title, year: candidate.year,
                              ids: IDs(trakt: candidate.traktID, tmdb: candidate.tmdbID))
        try await convertLinkedManual(linked, original: entry, show: show, listID: listID, session: session)
    }

    func finishManualCheck(_ checked: ManualProgramme, original: ManualProgramme, listID: String?) async throws {
        guard checked.kind == .show, let traktID = checked.traktID else {
            try await saveManual(checked, listID: listID, expectedRevision: original.revision)
            return
        }
        let show = RemoteShow(title: checked.title, year: checked.year,
                              ids: IDs(trakt: traktID, tmdb: checked.tmdbID))
        try await convertLinkedManual(checked, original: original, show: show,
                                      listID: listID, session: manualLibrary.session)
    }

    private func convertLinkedManual(_ linked: ManualProgramme, original entry: ManualProgramme,
                                     show: RemoteShow, listID: String?, session: UUID) async throws {
        try validateManualSession(session)
        try validateManualRevision(entry, listID: listID)
        if let listID {
            guard let list = sharedShows.lists.first(where: { $0.id == listID }) else {
                throw APIError.message("This shared list is no longer available.")
            }
            if !list.programmes.contains(where: { $0.id == show.id }) {
                let episodes = linked.episodes.compactMap { release -> SharedEpisode? in
                    guard let id = release.traktID, let watchedAt = release.watchedAt else { return nil }
                    return SharedEpisode(id: id, season: release.season, number: release.number, watchedAt: watchedAt)
                }
                var programme = SharedProgramme(show: show, addedBy: settings.traktAccountID ?? "", episodes: episodes)
                programme.notes = linked.notes.isEmpty ? nil : linked.notes
                try await sharedShows.add(programme, to: list)
            }
            try validateManualSession(session)
            sharedShows.showInMyShows(show.id, visible: false)
        } else {
            if !settings.demoMode {
                let service = TraktService(auth: auth)
                for release in linked.episodes where release.watchedAt != nil && !release.historySynced {
                    guard let id = release.traktID, let watchedAt = release.watchedAt else { continue }
                    try await service.writeManualHistory(id: id, kind: .show, watchedAt: watchedAt) {
                        try self.validateManualSession(session)
                        try self.validateManualRevision(entry, listID: nil)
                    }
                }
            }
            if !sharedShows.showIDs.contains(show.id) {
                try await followManualMatch(show, session: session)
            }
        }
        try validateManualSession(session)
        try validateManualRevision(entry, listID: listID)
        var removed = linked
        removed.deleted = true
        removed.convertedToTrakt = true
        try await saveManual(removed, listID: listID, expectedRevision: entry.revision)
        if listID != nil, var personal = manualLibrary.entries.first(where: { $0.representsSameProgramme(as: entry) }) {
            personal.deleted = true
            personal.convertedToTrakt = true
            try await saveManual(personal, listID: nil, expectedRevision: personal.revision)
        }
        if listID == nil { await refresh(showIDs: [show.id]) }
        else { await reschedule() }
    }

    func setManualWatched(_ entry: ManualProgramme, releaseID: UUID, watched: Bool, listID: String?) async throws {
        let session = manualLibrary.session
        try validateManualRevision(entry, listID: listID)
        var updated = entry
        guard let index = updated.episodes.firstIndex(where: { $0.id == releaseID }) else { return }
        let release = updated.episodes[index]
        if let id = release.traktID, connected, !settings.demoMode, listID == nil || settings.sharedShowsUpdateTraktHistory {
            try await TraktService(auth: auth).writeManualHistory(id: id, kind: entry.kind, watchedAt: watched ? Date() : nil) {
                try self.validateManualSession(session)
                try self.validateManualRevision(entry, listID: listID)
            }
            updated.episodes[index].historySynced = watched
        } else {
            updated.episodes[index].historySynced = false
        }
        try validateManualSession(session)
        updated.episodes[index].watchedAt = watched ? Date() : nil
        try await saveManual(updated, listID: listID, expectedRevision: entry.revision)
        if listID == nil || (connected && !settings.demoMode && settings.sharedShowsUpdateTraktHistory) {
            try saveManualWatchInLocalShow(updated, release: updated.episodes[index])
        }
        await reschedule(prefetchArtwork: false)
    }

    /// Explicit transfer keeps shared progress separate unless the user chooses to copy it.
    func transferManualHistory(_ entry: ManualProgramme, listID: String?) async throws {
        let session = manualLibrary.session
        try validateManualRevision(entry, listID: listID)
        if settings.demoMode {
            var updated = entry
            for index in updated.episodes.indices where updated.episodes[index].watchedAt != nil {
                updated.episodes[index].historySynced = true
            }
            try await saveManual(updated, listID: listID, expectedRevision: entry.revision)
            return
        }
        let service = TraktService(auth: auth)
        var updated = entry
        for index in updated.episodes.indices {
            let release = updated.episodes[index]
            guard let id = release.traktID, let watchedAt = release.watchedAt, (!release.historySynced || listID != nil) else { continue }
            try validateManualSession(session)
            try await service.writeManualHistory(id: id, kind: entry.kind, watchedAt: watchedAt) {
                try self.validateManualSession(session)
                try self.validateManualRevision(updated, listID: listID)
            }
            try validateManualSession(session)
            updated.episodes[index].historySynced = true
            // Persist each confirmation so a later failure does not repeat successful writes.
            try await saveManual(updated, listID: listID, expectedRevision: updated.revision)
            try saveManualWatchInLocalShow(updated, release: updated.episodes[index])
            guard let current = manualProgramme(id: entry.id, listID: listID) else { throw CancellationError() }
            updated = current
        }
    }
}
