import Foundation
import CloudKit
import SwiftData
import Testing
@testable import WatchMate

extension SharedTraktProgressTests {
@Suite(.serialized)
@MainActor
struct RefreshPolicyTests {
    @Test func manualMoveAndLastRemovalPreserveIdentityWithoutDuplicateLocations() async throws {
        try await withStore { store, _, _ in
            store.manualLibrary.activate(scope: "demo")
            store.sharedShows.prepareDemo(shows: [])
            let list = try #require(store.sharedShows.lists.first)
            var entry = ManualProgramme(title: "Move test")
            entry.episodes = try ManualSchedule.releases(start: Date(), season: 1,
                firstEpisode: 1, count: 2, intervalDays: 7)
            entry.episodes[0].watchedAt = Date()
            try store.manualLibrary.save(entry)
            try await store.moveManual(entry, to: list.id)
            #expect(!store.personalManualEntries.contains { $0.id == entry.id })
            #expect(store.manualLocations.filter { $0.programme.id == entry.id }.count == 1)
            var shared = try #require(store.manualProgramme(id: entry.id, listID: list.id))
            #expect(shared.episodes == entry.episodes)
            shared.deleted = true
            try await store.saveManual(shared, listID: list.id, expectedRevision: shared.revision)
            let returned = try #require(store.personalManualEntries.first { $0.id == entry.id })
            #expect(returned.episodes == entry.episodes)
            #expect(store.manualLocations.filter { $0.programme.id == entry.id }.count == 1)
            try await store.moveManual(returned, to: list.id)
            #expect(!store.personalManualEntries.contains { $0.id == entry.id })
        }
    }

    @Test func linkedMoviesLeaveReviewButRemainInTheirLibraries() async throws {
        try await withStore { store, _, _ in
            store.manualLibrary.activate(scope: "demo")
            store.sharedShows.prepareDemo(shows: [])
            let list = try #require(store.sharedShows.lists.first)
            var personal = ManualProgramme(title: "Personal movie", kind: .movie)
            personal.episodes = [ManualRelease(season: 0, number: 1, title: "Movie release", manualDay: "2027-01-01")]
            try store.manualLibrary.save(personal)
            var shared = ManualProgramme(title: "Shared movie", kind: .movie)
            shared.episodes = [ManualRelease(season: 0, number: 1, title: "Movie release", manualDay: "2027-02-01")]
            try await store.saveManual(shared, listID: list.id)
            #expect(store.manualReviewLocations.contains { $0.programme.id == personal.id })
            #expect(store.manualReviewLocations.contains { $0.programme.id == shared.id })

            personal.traktID = 101
            try await store.saveManual(personal, listID: nil, expectedRevision: personal.revision)
            shared = try #require(store.manualProgramme(id: shared.id, listID: list.id))
            shared.traktID = 102
            try await store.saveManual(shared, listID: list.id, expectedRevision: shared.revision)

            #expect(!store.manualReviewLocations.contains { $0.programme.id == personal.id || $0.programme.id == shared.id })
            #expect(store.personalManualEntries.first { $0.id == personal.id }?.episodes == personal.episodes)
            #expect(store.manualProgramme(id: shared.id, listID: list.id)?.episodes == shared.episodes)
        }
    }

    @Test func failedManualMoveKeepsPersonalEntry() async throws {
        try await withStore { store, _, _ in
            store.manualLibrary.activate(scope: "demo")
            let entry = ManualProgramme(title: "Keep me")
            try store.manualLibrary.save(entry)
            do {
                try await store.moveManual(entry, to: "missing")
                Issue.record("Moving to a missing list should fail")
            } catch {
                #expect(store.personalManualEntries.contains { $0.id == entry.id })
            }
        }
    }

    @Test func presentationStaysStableUntilReplacementAndRoundTrips() async throws {
        try await withStore { store, container, _ in
            let show = try addShow(7, to: container, date: Date())
            let episode = try #require(show.episodes.first)
            episode.firstAired = Date().addingTimeInterval(-86_400)
            episode.runtime = 42
            await store.prepareUpNext()
            let saved = try #require(store.upNext)
            #expect(saved.entries.count == 1)
            #expect(saved.waitingRuntimes == [42])
            episode.watchedAt = Date()
            show.title = "Changed title"
            #expect(saved.entries.first?.show.title == "Show 7")
            #expect(saved.entries.first?.waitingCount == 1)
            #expect(saved.entries.first?.episode.modelContext == nil)
            let restored = try JSONDecoder().decode(UpNextSnapshot.self, from: JSONEncoder().encode(saved))
            #expect(restored.entries.first?.id == episode.key)
            #expect(restored.entries.first?.show.title == "Show 7")
            #expect(restored.waitingRuntimes == [42])
            await store.prepareUpNext()
            #expect(store.upNext?.entries.isEmpty == true)
            #expect(store.upNext?.watchedRuntimes == [42])
        }
    }

    @Test func automaticRefreshKeepsPublishedRowsWhileFetching() async throws {
        try await withStore { store, container, service in
            let show = try addShow(7, to: container, date: nil)
            show.episodes.first?.firstAired = Date().addingTimeInterval(-86_400)
            await store.prepareUpNext()
            service.onCatalogue = {
                // History has already updated the live model, but the visible row stays put.
                #expect(show.episodes.first?.watchedAt != nil)
                #expect(store.upNext?.entries.count == 1)
                #expect(!store.busy)
            }
            await store.refreshInBackground(synchronizeCloud: false)
            await store.prepareUpNext()
            #expect(store.upNext?.entries.isEmpty == true)
        }
    }

    @Test func savedPresentationIsScopedAndRejectsChangedPreferencesOrCorruption() async throws {
        try await withStore { store, container, _ in
            let scope = "up-next-test-" + UUID().uuidString
            store.settings.traktAccountID = scope
            defer { UpNextSnapshotCache.remove(scope: scope) }
            let show = try addShow(7, to: container, date: Date())
            show.episodes.first?.firstAired = Date().addingTimeInterval(-86_400)
            await store.prepareUpNext()
            #expect(UpNextSnapshotCache.read(scope: scope, settings: store.settings)?.entries.count == 1)
            #expect(UpNextSnapshotCache.read(scope: scope + "-other", settings: store.settings) == nil)
            store.settings.hiddenShowIDs = [7]
            #expect(UpNextSnapshotCache.read(scope: scope, settings: store.settings) == nil)
            store.settings.hiddenShowIDs = []
            try Data("damaged".utf8).write(to: UpNextSnapshotCache.url(scope: scope))
            #expect(UpNextSnapshotCache.read(scope: scope, settings: store.settings) == nil)
        }
    }

    @Test func sharedMembershipAndTotalsAreCapturedTogether() async throws {
        try await withStore { store, container, _ in
            let show = try addShow(7, to: container, date: Date())
            show.episodes.first?.firstAired = Date().addingTimeInterval(-86_400)
            let remote = RemoteEpisode(season: 1, number: 1, title: "Shared episode",
                ids: IDs(trakt: 42, tmdb: nil), overview: nil, firstAired: "2020-01-01T00:00:00Z", runtime: 30)
            let programme = SharedProgramme(show: RemoteShow(title: show.title, year: nil,
                ids: IDs(trakt: 7, tmdb: nil)), addedBy: "test", episodes: [])
            store.sharedShows.preparePreview(lists: [HouseholdList(
                zoneID: CKRecordZone.ID(zoneName: "Household-test", ownerName: "owner"),
                name: "Together", shared: true, programmes: [programme])])
            let snapshot = UpNextSnapshot(store: store, shows: [show], catalogues: [7: [remote]], message: nil)
            #expect(snapshot.entries.isEmpty)
            #expect(snapshot.shared.first?.listName == "Together")
            #expect(snapshot.waitingRuntimes == [30])
            store.sharedShows.preparePreview(lists: [])
            #expect(snapshot.shared.count == 1)
            let restored = try JSONDecoder().decode(UpNextSnapshot.self, from: JSONEncoder().encode(snapshot))
            #expect(restored.shared.first?.id == snapshot.shared.first?.id)
            #expect(restored.waitingRuntimes == [30])
        }
    }

    @Test func dailyPolicyDistinguishesReturningAndEndedSeries() {
        let now = Date(timeIntervalSince1970: 200_000)
        let old = now.addingTimeInterval(-90_000)
        #expect(RefreshPolicy.refreshAutomatically(status: "Returning Series", updatedAt: old, attemptedAt: nil, now: now))
        #expect(RefreshPolicy.refreshAutomatically(status: nil, updatedAt: nil, attemptedAt: nil, now: now))
        #expect(!RefreshPolicy.refreshAutomatically(status: "Ended", updatedAt: old, attemptedAt: nil, now: now))
        #expect(!RefreshPolicy.refreshAutomatically(status: "Canceled", updatedAt: old, attemptedAt: nil, now: now))
        #expect(!RefreshPolicy.refreshAutomatically(status: "Returning Series", updatedAt: now, attemptedAt: nil, now: now))
        #expect(!RefreshPolicy.refreshAutomatically(status: nil, updatedAt: old, attemptedAt: now, now: now))
    }

    private func withStore(_ operation: (AppStore, ModelContainer, RefreshViewingService) async throws -> Void) async throws {
        let keys = ["demoMode", "traktAccountID", "historyRevision", "hidden", "lastSync", "lastTraktHistorySync", "sharedShowsUpdateTraktHistory"]
        let defaults = UserDefaults.standard
        let saved = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, saved) { defaults.set(value, forKey: key) } }
        let settings = Settings()
        settings.demoMode = false
        settings.traktAccountID = nil
        settings.hiddenShowIDs = []
        settings.lastSync = nil
        settings.sharedShowsUpdateTraktHistory = false
        let container = try ModelContainer(for: Show.self, Episode.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let service = RefreshViewingService()
        let store = AppStore(context: container.mainContext, settings: settings, viewing: service)
        store.connected = true
        try await operation(store, container, service)
    }

    private func addShow(_ id: Int, to container: ModelContainer, date: Date?, status: String? = nil) throws -> Show {
        let show = Show(traktID: id, tmdbID: nil, title: "Show \(id)")
        show.catalogueUpdatedAt = date
        show.seriesStatus = status
        container.mainContext.insert(show)
        show.episodes.append(Episode(showID: id, remote: RefreshViewingService.episode))
        try container.mainContext.save()
        return show
    }

    @Test func finalLocalRemovalDeletesEpisodesWithoutTraktWrites() async throws {
        try await withStore { store, container, service in
            let show = try addShow(7, to: container, date: Date())
            show.notes = "Remove this note"
            let other = try addShow(8, to: container, date: Date())
            try store.removeLocalShowData(show)
            #expect(try store.show(id: 7) == nil)
            #expect(try container.mainContext.fetch(FetchDescriptor<Episode>()).allSatisfy { $0.show?.traktID == 8 })
            #expect(try store.show(id: 8)?.traktID == other.traktID)
            #expect(service.historyReads == 0)
            #expect(service.watchlistReads == 0)
        }
    }

    @Test func sharedOnlyShowReturnsAfterLastRemovalAndReceiptsPreventResurrection() async throws {
        try await withStore { store, container, service in
            let account = "removal-test-" + UUID().uuidString
            store.settings.traktAccountID = account
            defer { UserDefaults.standard.removeObject(forKey: "sharedRemovalReceipts:" + account) }
            let programme = SharedProgramme(show: RemoteShow(title: "Shared only", year: nil,
                ids: IDs(trakt: 71, tmdb: nil)), addedBy: "other", episodes: [],
                removalID: "first-removal")
            let otherList = HouseholdList(zoneID: .init(zoneName: "other", ownerName: "owner"),
                                         name: "Other", shared: true, programmes: [programme])
            store.sharedShows.preparePreview(lists: [otherList])
            try store.restoreRemovedSharedProgrammes([programme])
            #expect(try store.show(id: 71) == nil)

            store.sharedShows.preparePreview(lists: [])
            store.settings.hiddenShowIDs.insert(71)
            try store.restoreRemovedSharedProgrammes([programme])
            let returned = try #require(try store.show(id: 71))
            #expect(returned.isFollowing)
            #expect(!store.settings.hiddenShowIDs.contains(71))
            #expect(service.historyReads == 0)
            #expect(service.watchlistReads == 0)

            returned.isFollowing = false
            store.settings.hiddenShowIDs.insert(71)
            try store.restoreRemovedSharedProgrammes([programme])
            #expect(!returned.isFollowing)
            #expect(store.settings.hiddenShowIDs.contains(71))

            var removedAgain = programme
            removedAgain.removalID = "second-removal"
            try store.restoreRemovedSharedProgrammes([removedAgain])
            #expect(returned.isFollowing)
            #expect(!store.settings.hiddenShowIDs.contains(71))
        }
    }

    @Test func cachedLaunchChecksProgressWithoutImportingCatalogueOrBlockingUI() async throws {
        try await withStore { store, container, service in
            let now = Date()
            let show = try addShow(7, to: container, date: now)
            service.onHistory = { #expect(!store.busy) }
            await store.refreshInBackground(now: now, synchronizeCloud: false)
            await store.refreshInBackground(now: now.addingTimeInterval(60), synchronizeCloud: false)
            #expect(store.settings.lastTraktHistorySync == now)
            #expect(store.settings.lastSync == nil)
            #expect(service.historyReads == 1)
            #expect(service.watchlistReads == 0)
            #expect(service.catalogueIDs.isEmpty)
            #expect(show.episodes.first?.watchedAt != nil)
            #expect(!store.busy)
        }
    }

    @Test func staleDailyRefreshIsBoundedAndSkipsEndedShows() async throws {
        try await withStore { store, container, service in
            let now = Date()
            for id in 1...8 { _ = try addShow(id, to: container, date: now.addingTimeInterval(-90_000)) }
            _ = try addShow(99, to: container, date: nil, status: "Ended")
            await store.refreshInBackground(now: now, synchronizeCloud: false)
            #expect(service.catalogueIDs.count == 5)
            #expect(!service.catalogueIDs.contains(99))
            #expect(service.historyReads == 1)
            #expect(service.watchlistReads == 0)
            #expect(!store.busy)
        }
    }

    @Test func newUserActionInvalidatesInFlightProgressSnapshot() async throws {
        try await withStore { store, container, service in
            let show = try addShow(7, to: container, date: Date())
            service.onHistory = {
                store.busy = true
                show.episodes.first?.watchedAt = nil
                store.busy = false
            }
            await store.refreshInBackground(synchronizeCloud: false)
            #expect(store.settings.lastTraktHistorySync == nil)
            #expect(show.episodes.first?.watchedAt == nil)
            #expect(service.catalogueIDs.isEmpty)
        }
    }

    @Test func openingShowRefreshesOnlyThatShowAndPreservesWatchedProgress() async throws {
        try await withStore { store, container, service in
            let show = try addShow(7, to: container, date: nil)
            _ = try addShow(8, to: container, date: nil)
            service.onCatalogue = { #expect(!store.busy) }
            await store.refreshShow(show)
            await store.refreshShow(show)
            #expect(service.catalogueIDs == [7])
            #expect(service.historyReads == 1)
            #expect(service.watchlistReads == 0)
            #expect(show.episodes.first?.watchedAt != nil)
        }
    }

    @Test func explicitRefreshFetchesOnlyRequestedShowEvenWhenCacheIsFresh() async throws {
        try await withStore { store, container, service in
            _ = try addShow(7, to: container, date: Date())
            _ = try addShow(8, to: container, date: Date())
            await store.refresh(syncCloudFirst: false, showIDs: [7])
            #expect(service.catalogueIDs == [7])
            #expect(service.watchlistReads == 0)
            #expect(!store.busy)
        }
    }

    @Test func fullRefreshRecordsBothDatesAndPreservesThemOnFailure() async throws {
        try await withStore { store, _, service in
            await store.refresh(syncCloudFirst: false)
            let date = try #require(store.settings.lastSync)
            #expect(Settings().lastTraktHistorySync == date)
            service.historyUnavailable = true
            await store.refreshInBackground(synchronizeCloud: false)
            #expect(store.settings.lastTraktHistorySync == date)
            #expect(store.settings.lastSync == date)
        }
    }

    @Test func accountChangeDiscardsShowResponse() async throws {
        try await withStore { store, container, service in
            let show = try addShow(7, to: container, date: nil)
            service.onCatalogue = { store.settings.traktAccountID = "different-account" }
            await store.refreshShow(show)
            #expect(show.catalogueUpdatedAt == nil)
            #expect(show.episodes.first?.watchedAt == nil)
        }
    }
}

}

@MainActor
private final class RefreshViewingService: ViewingService {
    static var episode: RemoteEpisode {
        RemoteEpisode(season: 1, number: 1, title: "Episode", ids: IDs(trakt: 42, tmdb: nil),
                      overview: nil, firstAired: nil, runtime: nil)
    }
    var historyUnavailable = false
    var historyReads = 0
    var watchlistReads = 0
    var catalogueIDs: [Int] = []
    var onHistory: (() -> Void)?
    var onCatalogue: (() -> Void)?
    func accountID() async throws -> String { "test" }
    func watchedShows() async throws -> [WatchedShow] {
        historyReads += 1
        if historyUnavailable { throw URLError(.notConnectedToInternet) }
        onHistory?()
        return [WatchedShow(show: RemoteShow(title: "Show 7", year: nil, ids: IDs(trakt: 7, tmdb: nil)),
                            seasons: [WatchedSeason(number: 1, episodes: [WatchedEpisode(number: 1, lastWatchedAt: "2026-01-01T12:00:00Z")])])]
    }
    func watchlist() async throws -> [RemoteShow] { watchlistReads += 1; return [] }
    func episodes(showID: Int) async throws -> [RemoteEpisode] {
        catalogueIDs.append(showID)
        onCatalogue?()
        return [Self.episode]
    }
    func search(_ query: String) async throws -> [RemoteShow] { [] }
    func follow(_ show: RemoteShow) async throws {}
    func setWatched(episodeID: Int, watched: Bool) async throws {}
    func markWatched(episodeIDs: [Int]) async throws -> Set<Int> { Set(episodeIDs) }
    func markUnwatched(episodeIDs: [Int]) async throws -> Set<Int> { Set(episodeIDs) }
}
