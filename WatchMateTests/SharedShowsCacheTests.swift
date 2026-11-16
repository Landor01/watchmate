import CloudKit
import Foundation
import Testing
@testable import WatchMate

struct SharedShowsCacheTests {
    private func zone(_ name: String = "Household-test", shared: Bool = false) -> SharedZoneCache {
        SharedZoneCache(zoneID: .init(zoneName: name, ownerName: "owner"), shared: shared)
    }

    private func header(_ zone: SharedZoneCache, name: String = "Together") -> CKRecord {
        let record = CKRecord(recordType: "HouseholdList", recordID: .init(recordName: "list", zoneID: zone.zoneID))
        record["name"] = name as CKRecordValue
        return record
    }

    private func show(_ zone: SharedZoneCache) throws -> CKRecord {
        let record = CKRecord(recordType: "HouseholdShow", recordID: .init(recordName: "show-1", zoneID: zone.zoneID))
        let programme = SharedProgramme(show: RemoteShow(title: "Show", year: nil, ids: IDs(trakt: 1, tmdb: nil)),
                                        addedBy: "trakt", episodes: [], revision: "revision")
        record["payload"] = try JSONEncoder().encode(programme) as CKRecordValue
        return record
    }

    @Test func replacedRevisionDropsOnlyObsoleteEventsAndSurvivesReload() throws {
        var cache = zone()
        let programme = try show(cache)
        func event(_ name: String, revision: String, id: Int) -> CKRecord {
            let record = CKRecord(recordType: "HouseholdEpisode", recordID: .init(recordName: name, zoneID: cache.zoneID))
            record["showID"] = 1 as CKRecordValue
            record["episodeID"] = id as CKRecordValue
            record["season"] = 1 as CKRecordValue
            record["number"] = id as CKRecordValue
            record["revision"] = revision as CKRecordValue
            record["watchedAt"] = Date(timeIntervalSince1970: 100) as CKRecordValue
            return record
        }
        let old = event("old-event", revision: "revision", id: 10)
        let new = event("new-event", revision: "replacement", id: 20)
        try cache.apply(records: [header(cache), programme, old], deleted: [], token: nil)
        // A new revision's events can arrive before its header. Do not discard them.
        try cache.apply(records: [new], deleted: [], token: nil)
        #expect(cache.recordData["new-event"] != nil)
        var replacement = try JSONDecoder().decode(SharedProgramme.self, from: #require(programme["payload"] as? Data))
        replacement.revision = "replacement"
        programme["payload"] = try JSONEncoder().encode(replacement) as CKRecordValue
        try cache.apply(records: [programme], deleted: [], token: nil)
        #expect(cache.recordData["old-event"] == nil)
        #expect(try cache.list()?.programmes.first?.episodes.map(\.id) == [20])
        cache = try JSONDecoder().decode(SharedZoneCache.self, from: JSONEncoder().encode(cache))
        try cache.apply(records: [old], deleted: [], token: nil)
        #expect(cache.recordData["old-event"] == nil)
        #expect(try cache.list()?.programmes.first?.episodes.map(\.id) == [20])
        programme["removed"] = 1 as CKRecordValue
        try cache.apply(records: [programme], deleted: [], token: nil)
        #expect(cache.recordData["new-event"] != nil)
        #expect(try cache.list()?.programmes.isEmpty == true)
        #expect(try cache.list(removed: true)?.programmes.first?.episodes.map(\.id) == [20])
        cache = try JSONDecoder().decode(SharedZoneCache.self, from: JSONEncoder().encode(cache))
        programme["removed"] = 0 as CKRecordValue
        try cache.apply(records: [programme], deleted: [], token: nil)
        #expect(try cache.list()?.programmes.first?.episodes.map(\.id) == [20])
    }

    @Test func removalRetainsUnwatchesSkipsNotesAndRecoversLegacyDiscardedEvents() throws {
        var cache = zone()
        let record = try show(cache)
        var programme = try JSONDecoder().decode(SharedProgramme.self, from: #require(record["payload"] as? Data))
        programme = SharedProgramme(show: programme.show, addedBy: programme.addedBy,
            episodes: [SharedEpisode(id: 10, season: 1, number: 1, watchedAt: .distantPast)],
            notes: "Friday night", revision: programme.revision, removalID: "removal")
        record["payload"] = try JSONEncoder().encode(programme) as CKRecordValue
        record["removed"] = 1 as CKRecordValue
        let event = CKRecord(recordType: "HouseholdEpisode", recordID: .init(recordName: "event", zoneID: cache.zoneID))
        event["showID"] = 1 as CKRecordValue
        event["episodeID"] = 10 as CKRecordValue
        event["revision"] = programme.revision as CKRecordValue
        event["skipped"] = 1 as CKRecordValue
        cache.obsoleteEpisodeRevisions = [programme.revision]
        try cache.apply(records: [event, record, header(cache)], deleted: [], token: nil)
        let removed = try #require(try cache.list(removed: true)?.programmes.first)
        #expect(removed.episodes.isEmpty)
        #expect(removed.skippedEpisodeIDs == [10])
        #expect(removed.notes == "Friday night")
        #expect(removed.removalID == "removal")
        #expect(cache.obsoleteEpisodeRevisions == nil)
        cache = try JSONDecoder().decode(SharedZoneCache.self, from: JSONEncoder().encode(cache))
        record["removed"] = 0 as CKRecordValue
        try cache.apply(records: [record], deleted: [], token: nil)
        let restored = try #require(try cache.list()?.programmes.first)
        #expect(restored.episodes.isEmpty)
        #expect(restored.skippedEpisodeIDs == [10])
        #expect(restored.notes == "Friday night")
    }

    @Test @MainActor func confirmedAddAppearsWithoutAnInitializedCache() throws {
        let service = SharedShows()
        let cache = zone()
        let list = HouseholdList(zoneID: cache.zoneID, name: "Together", shared: false,
                                 programmes: [], photoData: Data([1, 2, 3]))
        service.preparePreview(lists: [list])

        try service.publishAddedProgramme(show(cache), in: list)

        let displayed = try #require(service.lists.first)
        #expect(displayed.programmes.map(\.id) == [1])
        #expect(displayed.photoData == list.photoData)
        #expect(service.widgetListNames[1] == ["Together"])
    }

    @Test @MainActor func repeatedConfirmedAddDoesNotDuplicateProgramme() throws {
        let service = SharedShows()
        let cache = zone(shared: true)
        let list = HouseholdList(zoneID: cache.zoneID, name: "Together", shared: true, programmes: [])
        let record = try show(cache)
        var programme = try JSONDecoder().decode(SharedProgramme.self, from: #require(record["payload"] as? Data))
        programme.notes = "Existing shared notes"
        record["payload"] = try JSONEncoder().encode(programme) as CKRecordValue

        try service.publishAddedProgramme(record, in: list)
        try service.publishAddedProgramme(record, in: list)

        #expect(service.lists.count == 1)
        let displayed = try #require(service.lists.first?.programmes.first)
        #expect(service.lists.first?.programmes.count == 1)
        #expect(displayed.revision == programme.revision)
        #expect(displayed.notes == "Existing shared notes")
    }

    @Test func incrementalEpisodeChangesPreserveUnchangedListAndShow() throws {
        var cache = zone()
        try cache.apply(records: [header(cache), show(cache)], deleted: [], token: nil)
        let event = CKRecord(recordType: "HouseholdEpisode", recordID: .init(recordName: "episode-1", zoneID: cache.zoneID))
        event["showID"] = 1 as CKRecordValue
        event["episodeID"] = 10 as CKRecordValue
        event["season"] = 1 as CKRecordValue
        event["number"] = 1 as CKRecordValue
        event["revision"] = "revision" as CKRecordValue
        event["watchedAt"] = Date(timeIntervalSince1970: 100) as CKRecordValue
        try cache.apply(records: [event], deleted: [], token: nil)
        let list = try #require(try cache.list())
        #expect(list.name == "Together")
        #expect(list.programmes.count == 1)
        #expect(list.programmes.first?.episodes.first?.id == 10)
    }

    @Test func sharedNotesSurviveUpdatesAndDiskReload() throws {
        var cache = zone(shared: true)
        let record = try show(cache)
        var programme = try JSONDecoder().decode(SharedProgramme.self, from: #require(record["payload"] as? Data))
        programme.notes = "Watch together on Friday"
        record["payload"] = try JSONEncoder().encode(programme) as CKRecordValue
        try cache.apply(records: [header(cache), record], deleted: [], token: nil)
        let restored = try JSONDecoder().decode(SharedZoneCache.self, from: JSONEncoder().encode(cache))
        #expect(try restored.list()?.programmes.first?.notes == "Watch together on Friday")
        #expect(try restored.list()?.programmes.first?.revision == "revision")

        programme.notes = ""
        record["payload"] = try JSONEncoder().encode(programme) as CKRecordValue
        try cache.apply(records: [record], deleted: [], token: nil)
        #expect(try cache.list()?.programmes.first?.notes == "")
    }

    @Test func olderSharedPayloadWithoutNotesStillLoads() throws {
        var cache = zone()
        let record = try show(cache)
        let data = try #require(record["payload"] as? Data)
        var payload = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        payload.removeValue(forKey: "notes")
        record["payload"] = try JSONSerialization.data(withJSONObject: payload) as CKRecordValue
        try cache.apply(records: [header(cache), record], deleted: [], token: nil)
        let programme = try #require(try cache.list()?.programmes.first)
        #expect(programme.notes == nil)
        #expect(programme.id == 1)
    }

    @Test func deletionsRemoveCachedShowsAndHeaders() throws {
        var cache = zone()
        let record = try show(cache)
        try cache.apply(records: [header(cache), record], deleted: [], token: nil)
        try cache.apply(records: [], deleted: [record.recordID], token: nil)
        #expect(try cache.list()?.programmes.isEmpty == true)
        try cache.apply(records: [], deleted: [header(cache).recordID], token: nil)
        #expect(try cache.list() == nil)
    }

    @Test func diskRoundTripRetainsPhotoAndUnchangedRecords() throws {
        var cache = zone()
        let listHeader = header(cache)
        let photo = Data([1, 2, 3])
        listHeader["photoData"] = photo as CKRecordValue
        try cache.apply(records: [listHeader, show(cache)], deleted: [], token: nil)
        let restored = try JSONDecoder().decode(SharedZoneCache.self, from: JSONEncoder().encode(cache))
        #expect(try restored.list()?.photoData == photo)
        #expect(try restored.list()?.programmes.first?.id == 1)
        #expect(restored.zoneID == cache.zoneID)
        #expect(try restored.changeToken() == nil)
    }

    @Test func revokedSharedZoneDoesNotRemoveOwnedLists() throws {
        var owned = zone("Household-owned")
        var invited = zone("Household-invited", shared: true)
        try owned.apply(records: [header(owned)], deleted: [], token: nil)
        try invited.apply(records: [header(invited)], deleted: [], token: nil)
        var cache = SharedShowsCache(ownerID: "apple", zones: [owned.key: owned, invited.key: invited])
        cache.retainZones([], shared: true)
        #expect(cache.zones[owned.key] != nil)
        #expect(cache.zones[invited.key] == nil)
        #expect(try cache.lists().count == 1)
    }

    @Test func emptyIncrementalResponseDoesNotClearExistingData() throws {
        var cache = zone()
        try cache.apply(records: [header(cache), show(cache)], deleted: [], token: nil)
        let previous = cache.recordData
        try cache.apply(records: [], deleted: [], token: nil)
        #expect(cache.recordData == previous)
        #expect(try cache.list()?.programmes.count == 1)
    }

    @Test func retainedHistoryRequiresEveryKnownParticipantToReleaseTheirCopy() {
        #expect(!SharedHistoryRetention.canDiscard(discardedBy: ["owner"], participants: ["owner", "guest"]))
        #expect(SharedHistoryRetention.canDiscard(discardedBy: ["owner", "guest"], participants: ["owner", "guest"]))
        #expect(SharedHistoryRetention.canDiscard(discardedBy: ["owner"], participants: ["owner"]))
        #expect(!SharedHistoryRetention.canDiscard(discardedBy: ["owner"], participants: nil))
        #expect(!SharedHistoryRetention.canDiscard(discardedBy: ["owner"], participants: []))
    }

    @Test func fullyDiscardedArchiveDropsEventsAndCannotRestoreProgress() throws {
        var cache = zone()
        let record = try show(cache)
        record["removed"] = 1 as CKRecordValue
        let event = CKRecord(recordType: "HouseholdEpisode", recordID: .init(recordName: "old", zoneID: cache.zoneID))
        event["showID"] = 1 as CKRecordValue
        event["episodeID"] = 10 as CKRecordValue
        event["revision"] = "revision" as CKRecordValue
        try cache.apply(records: [header(cache), record, event], deleted: [], token: nil)
        #expect(try cache.records(forShowID: 1).count == 2)
        record["payload"] = nil
        try cache.apply(records: [record], deleted: [], token: nil)
        #expect(try cache.list(removed: true)?.programmes.isEmpty == true)
        #expect(cache.recordData["old"] == nil)
        try cache.apply(records: [event], deleted: [], token: nil)
        #expect(cache.recordData["old"] == nil)
    }

    @Test func recentAutomaticRefreshIsSkippedButManualRefreshIsNot() {
        let now = Date(timeIntervalSince1970: 1000)
        #expect(!SharedRefreshPolicy.needsRefresh(automatic: true, lastSuccess: now.addingTimeInterval(-10), now: now))
        #expect(SharedRefreshPolicy.needsRefresh(automatic: false, lastSuccess: now, now: now))
        #expect(SharedRefreshPolicy.needsRefresh(automatic: true, lastSuccess: nil, now: now))
        #expect(SharedRefreshPolicy.needsRefresh(automatic: true, lastSuccess: now.addingTimeInterval(-60), now: now))
    }

    @Test func differentAppleAccountCannotRestorePreviousCache() throws {
        let account = "cache-test-" + UUID().uuidString
        defer { try? FileManager.default.removeItem(at: SharedShowsCache.url(accountID: account)) }
        var saved = zone()
        try saved.apply(records: [header(saved)], deleted: [], token: nil)
        let cache = SharedShowsCache(ownerID: "apple-a", zones: [saved.key: saved])
        try cache.save(accountID: account)
        #expect(try SharedShowsCache.read(accountID: account, ownerID: "apple-a").zones.count == 1)
        #expect(try SharedShowsCache.read(accountID: account, ownerID: "apple-b").zones.isEmpty)
    }

    @Test func damagedTokenCanBeDetectedWithoutLosingCachedDisplay() throws {
        var cache = zone()
        try cache.apply(records: [header(cache)], deleted: [], token: nil)
        cache.tokenData = Data("invalid archive".utf8)
        #expect(throws: (any Error).self) { try cache.changeToken() }
        #expect(try cache.list()?.name == "Together")
    }
}
