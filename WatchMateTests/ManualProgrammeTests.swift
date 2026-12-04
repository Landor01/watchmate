import CloudKit
import Foundation
import Testing
@testable import WatchMate

@MainActor
struct ManualProgrammeTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London") ?? .gmt
        return calendar
    }

    @Test func manualEntriesFollowViewingProgressGroups() throws {
        let now = try #require(ManualSchedule.date("2026-06-15"))
        var entry = ManualProgramme(title: "Example")
        entry.episodes = [ManualRelease(season: 1, number: 1, title: "One", manualDay: "2026-06-14"),
                          ManualRelease(season: 1, number: 2, title: "Two", manualDay: "2026-06-16")]
        #expect(entry.listGroup(now: now, includeSpecials: false) == .toWatch)
        entry.episodes[0].watchedAt = now
        #expect(entry.listGroup(now: now, includeSpecials: false) == .upToDate)
        entry.episodes[1].watchedAt = now
        #expect(entry.listGroup(now: now, includeSpecials: false) == .completed)
        entry.episodes.append(ManualRelease(season: 0, number: 1, title: "Special", manualDay: "2026-06-14"))
        #expect(entry.listGroup(now: now, includeSpecials: false) == .completed)
        #expect(entry.listGroup(now: now, includeSpecials: true) == .toWatch)
        entry.kind = .movie
        #expect(entry.listGroup(now: now, includeSpecials: false) == .toWatch)
        entry.episodes = []
        #expect(entry.listGroup(now: now, includeSpecials: false) == .toWatch)
    }

    @Test func sharedMembershipHidesLegacyCopiesButNotUnrelatedTitles() throws {
        let library = ManualLibrary(inMemory: true)
        library.activate(scope: "test")
        let entry = ManualDemoData.entries()[0]
        try library.save(entry)
        var legacyCopy = entry
        legacyCopy.id = UUID()
        #expect(library.personalEntries(shared: [legacyCopy]).isEmpty)
        let unrelated = ManualProgramme(title: entry.title)
        #expect(library.personalEntries(shared: [unrelated]).count == 1)
        var movie = legacyCopy
        movie.kind = .movie
        #expect(library.personalEntries(shared: [movie]).count == 1)
    }

    @Test func lastSharedRemovalRestoresOnceAndSurvivesCloudRoundTrip() throws {
        let library = ManualLibrary(inMemory: true)
        library.activate(scope: "test")
        var removed = ManualDemoData.shared()
        let active = removed
        removed.deleted = true
        removed.revision = UUID()
        try library.restoreRemoved([removed], shared: [active])
        #expect(library.entries.isEmpty)
        try library.restoreRemoved([removed], shared: [])
        let restored = try #require(library.entries.first)
        #expect(restored.id == removed.id)
        #expect(restored.episodes == removed.episodes)
        #expect(!restored.deleted)
        var deleted = restored
        deleted.deleted = true
        try library.save(deleted)

        let reloaded = ManualLibrary(inMemory: true)
        reloaded.activate(scope: "other-device")
        try reloaded.applyCloud(library.cloudSnapshot())
        try reloaded.restoreRemoved([removed], shared: [])
        #expect(reloaded.entries.isEmpty)
        removed.revision = UUID()
        try reloaded.restoreRemoved([removed], shared: [])
        #expect(reloaded.entries.count == 1)
    }

    @Test func legacyRemovalKeepsPersonalIdentityAndWatchedProgress() throws {
        let library = ManualLibrary(inMemory: true)
        library.activate(scope: "test")
        let personal = ManualDemoData.shared()
        try library.save(personal)
        var removed = personal
        removed.id = UUID()
        removed.deleted = true
        removed.revision = UUID()
        removed.episodes[0].watchedAt = nil
        try library.restoreRemoved([removed], shared: [])
        #expect(library.entries.count == 1)
        #expect(library.entries.first?.id == personal.id)
        #expect(library.entries.first?.episodes[0].watchedAt == personal.episodes[0].watchedAt)
    }

    @Test func tenWeeklyEpisodesCrossDaylightSavingWithoutMovingWeekday() throws {
        let start = try #require(ManualSchedule.date("2026-03-22", calendar: calendar))
        let releases = try ManualSchedule.releases(start: start, season: 2, firstEpisode: 3,
                                                   count: 10, intervalDays: 7, calendar: calendar)
        #expect(releases.count == 10)
        #expect(releases.first?.number == 3)
        #expect(releases.last?.number == 12)
        #expect(releases.last?.manualDay == "2026-05-24")
        #expect(Set(releases.map(\.id)).count == 10)
        for release in releases {
            let date = try #require(ManualSchedule.date(release.manualDay, calendar: calendar))
            #expect(calendar.component(.weekday, from: date) == 1)
        }
    }

    @Test func boxSetSharesOneDayAndRetainsSeparateEpisodeIdentity() throws {
        let releases = try ManualSchedule.releases(start: Date(), season: 1, firstEpisode: 1, count: 8, intervalDays: 0)
        #expect(Set(releases.map(\.manualDay)).count == 1)
        #expect(Set(releases.map(\.id)).count == 8)
    }

    @Test(arguments: [0, -1, 101]) func invalidEpisodeCountsAreRejected(count: Int) {
        #expect(throws: (any Error).self) {
            try ManualSchedule.releases(start: Date(), season: 1, firstEpisode: 1, count: count, intervalDays: 7)
        }
    }

    @Test func invalidDatesAreNotNormalizedIntoAnotherMonth() {
        #expect(ManualSchedule.date("2026-02-30", calendar: calendar) == nil)
        #expect(ManualSchedule.date("not-a-date", calendar: calendar) == nil)
        #expect(ManualSchedule.date("2028-02-29", calendar: calendar) != nil)
    }

    @Test func partialMatchPreservesManualIdentityDatesAndWatchedProgress() throws {
        var entry = ManualProgramme(title: "Upcoming")
        entry.episodes = try ManualSchedule.releases(start: Date(), season: 3, firstEpisode: 1, count: 10, intervalDays: 7)
        entry.episodes[0].watchedAt = Date(timeIntervalSince1970: 1000)
        let remote = RemoteEpisode(season: 3, number: 1, title: "Premiere", ids: IDs(trakt: 100, tmdb: nil),
                                   overview: nil, firstAired: "2027-04-12T12:00:00Z", runtime: 45)
        let matched = ManualSchedule.reconcile(entry, episodes: [remote])
        #expect(matched.id == entry.id)
        #expect(matched.episodes.map(\.id) == entry.episodes.map(\.id))
        #expect(matched.episodes.map(\.manualDay) == entry.episodes.map(\.manualDay))
        #expect(matched.episodes[0].watchedAt == entry.episodes[0].watchedAt)
        #expect(matched.episodes[0].traktID == 100)
        #expect(matched.episodes[1].traktID == nil)
        #expect(matched.hasUnmatchedReleases)
        #expect(!matched.episodes[0].useCatalogueDate)
    }

    @Test func missingCatalogueNeverDeletesScheduledEpisodes() throws {
        var entry = ManualProgramme(title: "Missing season")
        entry.episodes = try ManualSchedule.releases(start: Date(), season: 3, firstEpisode: 1, count: 10, intervalDays: 7)
        #expect(ManualSchedule.reconcile(entry, episodes: []).episodes.count == 10)
    }

    @Test func ambiguousOrDifferentSeasonDoesNotMatch() throws {
        var entry = ManualProgramme(title: "Show")
        entry.episodes = try ManualSchedule.releases(start: Date(), season: 2, firstEpisode: 1, count: 1, intervalDays: 7)
        let wrongSeason = RemoteEpisode(season: 1, number: 1, title: nil, ids: IDs(trakt: 100, tmdb: nil),
                                        overview: nil, firstAired: nil, runtime: nil)
        let remote = RemoteEpisode(season: 2, number: 1, title: nil, ids: IDs(trakt: 200, tmdb: nil),
                                   overview: nil, firstAired: nil, runtime: nil)
        #expect(ManualSchedule.reconcile(entry, episodes: [wrongSeason]).episodes[0].traktID == nil)
        #expect(ManualSchedule.reconcile(entry, episodes: [remote, remote]).episodes[0].traktID == nil)
    }

    @Test func changedEpisodeMatchRequiresHistoryTransferAgain() {
        var entry = ManualProgramme(title: "Show")
        entry.episodes = [ManualRelease(season: 1, number: 1, title: "Episode", manualDay: "2027-01-01",
                                       traktID: 10, watchedAt: Date(), historySynced: true)]
        let remote = RemoteEpisode(season: 1, number: 1, title: nil, ids: IDs(trakt: 20, tmdb: nil),
                                   overview: nil, firstAired: nil, runtime: nil)
        #expect(!ManualSchedule.reconcile(entry, episodes: [remote]).episodes[0].historySynced)
    }

    @Test func optingIntoCatalogueDateIsExplicit() {
        var release = ManualRelease(season: 1, number: 1, title: "Episode", manualDay: "2027-01-01", catalogueDay: "2027-02-01")
        #expect(release.date == ManualSchedule.date("2027-01-01"))
        release.useCatalogueDate = true
        #expect(release.date == ManualSchedule.date("2027-02-01"))
    }

    @Test func libraryPersistsAcrossLaunchAndSeparatesAccounts() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = ManualLibrary(directory: directory, inMemory: false)
        first.activate(scope: "account-a")
        let entry = ManualProgramme(title: "Saved movie", kind: .movie)
        try first.save(entry)
        let second = ManualLibrary(directory: directory, inMemory: false)
        second.activate(scope: "account-a")
        #expect(second.entries.first?.id == entry.id)
        second.activate(scope: "account-b")
        #expect(second.entries.isEmpty)
        second.activate(scope: "account-a")
        #expect(second.entries.first?.title == "Saved movie")
    }

    @Test func deletionSurvivesCloudRoundTrip() throws {
        let source = ManualLibrary(inMemory: true)
        source.activate(scope: "test")
        var entry = ManualProgramme(title: "Removed")
        try source.save(entry)
        entry.deleted = true
        try source.save(entry)
        #expect(source.entries.isEmpty)
        let destination = ManualLibrary(inMemory: true)
        destination.activate(scope: "test")
        try destination.applyCloud(source.cloudSnapshot())
        #expect(destination.entries.isEmpty)
        #expect(try destination.cloudSnapshot().count == 1)
    }

    @Test func cloudSnapshotEncodingIsStable() throws {
        let library = ManualLibrary(inMemory: true)
        library.activate(scope: "test")
        try library.save(ManualDemoData.entries()[0])
        #expect(try library.cloudSnapshot() == library.cloudSnapshot())
    }

    @Test func sharedCacheRestoresManualSchedulesAndRemovesTombstones() throws {
        var cache = SharedZoneCache(zoneID: .init(zoneName: "test", ownerName: "owner"), shared: true)
        let header = CKRecord(recordType: "HouseholdList", recordID: .init(recordName: "list", zoneID: cache.zoneID))
        header["name"] = "Together" as CKRecordValue
        var entry = ManualDemoData.shared()
        let record = CKRecord(recordType: "HouseholdManual", recordID: .init(recordName: "manual-" + entry.id.uuidString, zoneID: cache.zoneID))
        record["payload"] = try JSONEncoder().encode(entry) as CKRecordValue
        try cache.apply(records: [header, record], deleted: [], token: nil)
        cache = try JSONDecoder().decode(SharedZoneCache.self, from: JSONEncoder().encode(cache))
        let restored = try #require(try cache.list()?.manualProgrammes.first)
        #expect(restored.id == entry.id)
        #expect(restored.episodes.count == 10)
        #expect(restored.episodes[0].watchedAt != nil)
        entry.deleted = true
        record["payload"] = try JSONEncoder().encode(entry) as CKRecordValue
        try cache.apply(records: [record], deleted: [], token: nil)
        #expect(try cache.list()?.manualProgrammes.isEmpty == true)
        #expect(try cache.list(removed: true)?.manualProgrammes.first?.id == entry.id)
    }

    @Test func addingAnotherSeasonKeepsOneProgrammeAndExistingProgress() throws {
        var existing = ManualProgramme(title: "Show", traktID: 42)
        existing.episodes = [ManualRelease(season: 1, number: 1, title: "One", manualDay: "2026-01-01", watchedAt: Date())]
        var next = ManualProgramme(title: "Show", traktID: 42)
        next.episodes = [ManualRelease(season: 2, number: 1, title: "Two", manualDay: "2027-01-01")]
        let combined = try ManualSchedule.appending(next, to: existing)
        #expect(combined.id == existing.id)
        #expect(combined.episodes.count == 2)
        #expect(combined.episodes[0].watchedAt == existing.episodes[0].watchedAt)
        #expect(throws: (any Error).self) { try ManualSchedule.appending(next, to: combined) }
    }

    @Test func automaticChecksRespectOptInAndDailyIntervalButBulkChecksBypassIt() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        var entry = ManualProgramme(title: "Upcoming")
        #expect(!entry.needsCheck(automatic: true, now: now))
        #expect(entry.needsCheck(automatic: false, now: now))
        entry.automaticChecks = true
        #expect(entry.needsCheck(automatic: true, now: now))
        entry.lastChecked = now.addingTimeInterval(-86_399)
        #expect(!entry.needsCheck(automatic: true, now: now))
        entry.lastChecked = now.addingTimeInterval(-86_400)
        #expect(entry.needsCheck(automatic: true, now: now))
        entry.deleted = true
        #expect(!entry.needsCheck(automatic: false, now: now))
    }

    @Test func demoChangesNeverWriteAFileOrLeakIntoAnotherScope() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let library = ManualLibrary(directory: directory, inMemory: false)
        library.activate(scope: "demo")
        var entry = try #require(library.entries.first)
        entry.title = "Edited demo"
        try library.save(entry)
        #expect(!FileManager.default.fileExists(atPath: directory.path))
        library.activate(scope: "real-account")
        #expect(library.entries.isEmpty)
    }

    @Test func demoMatchingKeepsProgressAndOnlyLinksAfterSelection() {
        var entry = ManualDemoData.shared()
        let discovered = ManualDemoData.checked(entry)
        #expect(discovered.traktID == nil)
        #expect(!discovered.candidates.isEmpty)
        entry.traktID = discovered.candidates.first?.traktID
        let linked = ManualDemoData.checked(entry)
        #expect(!linked.hasUnmatchedReleases)
        #expect(linked.episodes[0].watchedAt == entry.episodes[0].watchedAt)
        #expect(linked.episodes.map(\.manualDay) == entry.episodes.map(\.manualDay))
    }

    @Test func demoIncludesMissingShowSeasonMovieAndSharedProgress() {
        let examples = ManualDemoData.entries()
        #expect(examples.contains { $0.kind == .show && $0.traktID == nil && $0.episodes.count == 10 })
        #expect(examples.contains { $0.kind == .show && $0.traktID != nil && $0.hasUnmatchedReleases })
        #expect(examples.contains { $0.kind == .movie && $0.episodes.count == 1 })
        #expect(ManualDemoData.shared().episodes.contains { $0.watchedAt != nil })
        let library = ManualLibrary(inMemory: true)
        library.activate(scope: "demo")
        #expect(library.entries.count == 3)
    }

    @Test func personalHistoryUpdatesMatchedProgressButPreservesUntransferredWatches() {
        let watchedAt = Date(timeIntervalSince1970: 1000)
        var entry = ManualProgramme(title: "Linked")
        entry.episodes = [
            ManualRelease(season: 1, number: 1, title: "One", manualDay: "2027-01-01", traktID: 10),
            ManualRelease(season: 1, number: 2, title: "Two", manualDay: "2027-01-08",
                          traktID: 20, watchedAt: watchedAt, historySynced: true),
            ManualRelease(season: 1, number: 3, title: "Three", manualDay: "2027-01-15",
                          traktID: 30, watchedAt: watchedAt)
        ]
        let updated = ManualSchedule.adoptingHistory(entry, watched: [10: watchedAt], knownEpisodeIDs: [10, 20, 30])
        #expect(updated.episodes[0].watchedAt == watchedAt)
        #expect(updated.episodes[0].historySynced)
        #expect(updated.episodes[1].watchedAt == nil)
        #expect(!updated.episodes[1].historySynced)
        #expect(updated.episodes[2].watchedAt == watchedAt)
        #expect(!updated.episodes[2].historySynced)
        #expect(updated.episodes.map(\.manualDay) == entry.episodes.map(\.manualDay))
    }

    @Test func missingLocalCatalogueDoesNotEraseConfirmedManualProgress() {
        var entry = ManualProgramme(title: "Future season")
        entry.episodes = [ManualRelease(season: 3, number: 1, title: "One", manualDay: "2027-01-01",
                                       traktID: 10, watchedAt: Date(), historySynced: true)]
        #expect(ManualSchedule.adoptingHistory(entry, watched: [:], knownEpisodeIDs: []) == entry)
    }

    @Test func datesUseGregorianStorageWithOtherDisplayCalendars() throws {
        let date = try #require(ManualSchedule.date("2027-04-12", calendar: calendar))
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = calendar.timeZone
        #expect(ManualSchedule.day(date, calendar: buddhist) == "2027-04-12")
        #expect(ManualSchedule.date("2027-04-12", calendar: buddhist) == date)
        let releases = try ManualSchedule.releases(start: date, season: 1, firstEpisode: 1,
                                                   count: 2, intervalDays: 7, calendar: buddhist)
        #expect(releases.map(\.manualDay) == ["2027-04-12", "2027-04-19"])
    }

    @Test func sessionRejectsWorkAfterLeavingAndReturningToSameAccount() throws {
        let library = ManualLibrary(inMemory: true)
        library.activate(scope: "account-a")
        let original = library.session
        try library.validateSession(original)
        library.activate(scope: "account-a")
        #expect(library.session == original)
        library.activate(scope: "demo")
        library.activate(scope: "account-a")
        #expect(throws: CancellationError.self) { try library.validateSession(original) }
    }

    @Test func cloudBatchIsAtomicWhenOneRecordCannotDecode() throws {
        let library = ManualLibrary(inMemory: true)
        library.activate(scope: "test")
        var entry = ManualProgramme(title: "Original")
        try library.save(entry)
        let before = try library.cloudSnapshot()
        entry.title = "Remote change"
        let values = ["manual:" + entry.id.uuidString: try JSONEncoder().encode(entry),
                      "manual:invalid": Data("broken".utf8)]
        #expect(throws: (any Error).self) { try library.applyCloud(values) }
        #expect(try library.cloudSnapshot() == before)
    }

    @Test func unchangedCloudBatchDoesNotRewriteLibraryFile() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = ManualLibrary(directory: directory, inMemory: false)
        library.activate(scope: "test")
        try library.save(ManualProgramme(title: "One"))
        try library.save(ManualProgramme(title: "Two"))
        let file = try #require(FileManager.default.contentsOfDirectory(at: directory,
                                    includingPropertiesForKeys: nil).first)
        let before = try FileManager.default.attributesOfItem(atPath: file.path)
        let snapshot = try library.cloudSnapshot()
        try library.applyCloud(snapshot)
        let after = try FileManager.default.attributesOfItem(atPath: file.path)
        #expect(before[.systemFileNumber] as? NSNumber == after[.systemFileNumber] as? NSNumber)
        #expect(try library.cloudSnapshot() == snapshot)
    }

    @Test func deletedRecordsRemainKnownForAccountMigration() throws {
        let library = ManualLibrary(inMemory: true)
        library.activate(scope: "account")
        var entry = ManualProgramme(title: "Previously imported")
        entry.deleted = true
        try library.save(entry)
        #expect(library.entries.isEmpty)
        #expect(library.containsRecord(id: entry.id))
    }

    @Test func staleSessionRejectsHistoryWriteBeforeNetworkAccess() async {
        let library = ManualLibrary(inMemory: true)
        library.activate(scope: "account-a")
        let session = library.session
        library.activate(scope: "account-b")
        await #expect(throws: CancellationError.self) {
            try await TraktService(auth: TraktAuth()).writeManualHistory(id: 123, kind: .show, watchedAt: Date()) {
                try library.validateSession(session)
            }
        }
    }
}
