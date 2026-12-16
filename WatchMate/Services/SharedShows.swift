import CloudKit
import Foundation
import Observation
import UIKit

struct SharedEpisode: Codable, Identifiable {
    let id: Int
    let season: Int
    let number: Int
    let watchedAt: Date
}

struct SharedProgramme: Codable, Identifiable {
    let show: RemoteShow
    let addedBy: String
    let episodes: [SharedEpisode]
    var skippedEpisodeIDs: Set<Int>? = nil
    var notes: String? = nil
    var revision: String = UUID().uuidString
    var removalID: String? = nil
    var movedToPersonalLibrary: Bool? = nil
    var discardedBy: Set<String>? = nil
    var id: Int { show.id }
}

struct HouseholdList: Identifiable {
    let zoneID: CKRecordZone.ID
    let name: String
    let shared: Bool
    let programmes: [SharedProgramme]
    var photoData: Data? = nil
    var manualProgrammes: [ManualProgramme] = []
    var id: String { zoneID.ownerName + "/" + zoneID.zoneName }
}

struct SharedHistoryOffer: Identifiable {
    let listID: String
    let listName: String
    let programme: SharedProgramme
    var id: String { listID + ":" + String(programme.id) + ":" + programme.revision }
}

/// Shared progress is independent of every participant's personal Trakt history.
@MainActor @Observable
final class SharedShows {
    let container = CKContainer(identifier: "iCloud.net.andrewroland.WatchMate")
    private(set) var lists: [HouseholdList] = [] {
        didSet {
            let removedIDs = Set(oldValue.map(\.id)).subtracting(lists.map(\.id))
            if !removedIDs.isEmpty, let accountID {
                reviewedOffers = reviewedOffers.filter { offer in
                    !removedIDs.contains { offer.hasPrefix($0 + ":") }
                }
                UserDefaults.standard.set(Array(reviewedOffers), forKey: "sharedHistoryReviewed:" + accountID)
            }
            if Self.listNames(in: oldValue) != widgetListNames { onMembershipChanged?() }
            onProgressChanged?()
        }
    }
    @ObservationIgnored var onRemovedManualProgrammes: (([ManualProgramme]) throws -> Void)?
    @ObservationIgnored var onRemovedProgrammes: (([SharedProgramme]) throws -> Void)?
    @ObservationIgnored var retainedShowIDs: (() throws -> Set<Int>)?
    @ObservationIgnored var onMembershipChanged: (() -> Void)?
    @ObservationIgnored var onProgressChanged: (() -> Void)?
    @ObservationIgnored var onAccountInvalidated: (() -> Void)?
    private(set) var isDemo = false
    private var cachedOwnerVerified = false

    func prepareDemo(shows: [Show]) {
        guard !isDemo else { return }
        activate(accountID: nil)
        isDemo = true
        // Shared demo programmes appear once in combined discovery feeds.
        personalShowIDs = []
        let groups: [(String, String, [Int])] = [
            ("demo-friday", "Friday night TV", [-1, -2, -3]),
            ("demo-family", "Family favourites", [-4, -6])
        ]
        lists = groups.map { key, name, ids in
            let programmes = ids.compactMap { id -> SharedProgramme? in
                guard let show = shows.first(where: { $0.traktID == id }) else { return nil }
                let aired = show.episodes.filter { $0.firstAired.map { AirDates.hasAired($0) } == true }
                    .sorted { ($0.season, $0.number) < ($1.season, $1.number) }
                let watched = aired.prefix(id == -3 ? aired.count : 2).map {
                    SharedEpisode(id: $0.traktID, season: $0.season, number: $0.number,
                                  watchedAt: $0.firstAired ?? .distantPast)
                }
                return SharedProgramme(
                    show: RemoteShow(title: show.title, year: nil, ids: IDs(trakt: id, tmdb: nil)),
                    addedBy: "demo", episodes: watched,
                    notes: "Save the next episode for our next evening together.",
                    revision: key + ":" + String(id))
            }
            return HouseholdList(zoneID: CKRecordZone.ID(zoneName: key, ownerName: "demo"),
                                 name: name, shared: false, programmes: programmes,
                                 manualProgrammes: key == "demo-friday" ? [ManualDemoData.shared()] : [])
        }
    }

    private func replaceDemoProgramme(_ programme: SharedProgramme, in list: HouseholdList) {
        guard let index = lists.firstIndex(where: { $0.id == list.id }) else { return }
        let current = lists[index]
        lists[index] = HouseholdList(zoneID: current.zoneID, name: current.name, shared: current.shared,
                                    programmes: current.programmes.map { $0.id == programme.id ? programme : $0 },
                                    photoData: current.photoData, manualProgrammes: current.manualProgrammes)
    }
    var widgetListNames: [Int: [String]] { Self.listNames(in: lists) }

    private static func listNames(in lists: [HouseholdList]) -> [Int: [String]] {
        var names: [Int: Set<String>] = [:]
        for list in lists {
            for programme in list.programmes { names[programme.id, default: []].insert(list.name) }
        }
        return names.mapValues { $0.sorted() }
    }
    private(set) var loading = false
    var errorMessage: String?
    var invitationReceived = false
    private var generation = UUID()
    private var accountID: String?
    private var reviewedOffers: Set<String> = []
    private(set) var personalShowIDs: Set<Int> = []
    private var cache: SharedShowsCache?
    private var lastSuccessfulRefresh: Date?
    private var refreshRequested = false
    private var cacheRevision = 0
    private(set) var refreshMessage: String?
    @ObservationIgnored private var accountTask: Task<Void, Never>?

    #if DEBUG
    func preparePreview(lists: [HouseholdList]) {
        self.lists = lists
    }
    #endif

    init() {
        guard !PreviewEnvironment.isRunning else { return }
        accountTask = Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: .CKAccountChanged) {
                guard !Task.isCancelled else { return }
                self?.invalidateCloudAccount()
            }
        }
    }

    deinit { accountTask?.cancel() }

    private func invalidateCloudAccount() {
        guard !isDemo else { return }
        generation = UUID()
        cache = nil
        cachedOwnerVerified = false
        lists = []
        lastSuccessfulRefresh = nil
        refreshMessage = nil
        if let accountID { try? FileManager.default.removeItem(at: SharedShowsCache.url(accountID: accountID)) }
        onAccountInvalidated?()
        Task { [weak self] in await self?.refresh(reportErrors: false) }
    }

    var showIDs: Set<Int> { Set(lists.flatMap { $0.programmes.map(\.id) }) }

    var historyOffers: [SharedHistoryOffer] {
        guard let accountID else { return [] }
        return lists.flatMap { list in
            list.programmes.compactMap { programme in
                let offer = SharedHistoryOffer(listID: list.id, listName: list.name, programme: programme)
                return programme.addedBy != accountID && !reviewedOffers.contains(offer.id) ? offer : nil
            }
        }
    }

    func review(_ offer: SharedHistoryOffer) {
        guard let accountID else { return }
        reviewedOffers.insert(offer.id)
        UserDefaults.standard.set(Array(reviewedOffers), forKey: "sharedHistoryReviewed:" + accountID)
    }

    func activate(accountID: String?) {
        guard self.accountID != accountID || isDemo else { return }
        isDemo = false
        self.accountID = accountID
        personalShowIDs = Set(UserDefaults.standard.array(forKey: "sharedPersonalShows:" + (accountID ?? "")) as? [Int] ?? [])
        reviewedOffers = Set(UserDefaults.standard.stringArray(forKey: "sharedHistoryReviewed:" + (accountID ?? "")) ?? [])
        generation = UUID()
        lists = []
        cache = nil
        cachedOwnerVerified = false
        lastSuccessfulRefresh = nil
        refreshMessage = nil
        // Restore the last local state without requiring a network round trip. Account
        // notifications clear it, and the next refresh verifies its iCloud owner.
        if let accountID, let saved = SharedShowsCache.readForLaunch(accountID: accountID) {
            cache = saved
            lists = (try? saved.lists()) ?? []
        }
        if loading { refreshRequested = true }
    }

    func database(for list: HouseholdList) -> CKDatabase {
        list.shared ? container.sharedCloudDatabase : container.privateCloudDatabase
    }

    func refresh(reportErrors: Bool = true, automatic: Bool = false) async {
        guard !PreviewEnvironment.isRunning, !isDemo else { return }
        guard let accountID else { return }
        if loading {
            // A write or pull-to-refresh during a fetch needs a follow-up, not a dropped refresh.
            if !automatic { refreshRequested = true }
            return
        }
        guard SharedRefreshPolicy.needsRefresh(automatic: automatic, lastSuccess: lastSuccessfulRefresh) else { return }
        loading = true
        let session = generation
        defer {
            loading = false
            if refreshRequested {
                refreshRequested = false
                Task { [weak self] in await self?.refresh(reportErrors: false) }
            }
        }
        do {
            let status = try await container.accountStatus()
            guard session == generation else { return }
            guard status == .available else {
                if status == .noAccount || status == .restricted { clearCachedLists() }
                throw APIError.message("Sign in to iCloud in device Settings to use Shared Shows.")
            }
            if !cachedOwnerVerified {
                // Revalidate the saved owner before merging any server changes.
                let owner = try await container.userRecordID().recordName
                guard session == generation else { return }
                let ownerChanged = cache.map { $0.ownerID != owner } ?? false
                cache = (try? SharedShowsCache.read(accountID: accountID, ownerID: owner)) ?? SharedShowsCache(ownerID: owner)
                cachedOwnerVerified = true
                do { lists = try cache?.lists() ?? [] }
                catch { cache = SharedShowsCache(ownerID: owner); lists = [] }
                if ownerChanged { onAccountInvalidated?() }
            }

            // Enumerate the two databases concurrently; removed zones also remove revoked invitations.
            let revision = cacheRevision
            async let owned = container.privateCloudDatabase.allRecordZones()
            async let invited = container.sharedCloudDatabase.allRecordZones()
            let inventories = try await [(false, owned), (true, invited)]
            guard session == generation else { return }
            guard revision == cacheRevision else { refreshRequested = true; return }
            let previousLists = lists
            let previousKeys = Set(cache?.zones.keys.map { $0 } ?? [])
            for (shared, zones) in inventories {
                let ids = Set(zones.filter { $0.zoneID.zoneName.hasPrefix("Household-") }.map(\.zoneID))
                cache?.retainZones(ids, shared: shared)
            }
            if previousKeys != Set(cache?.zones.keys.map { $0 } ?? []) {
                publishCache()
                let remainingIDs = Set(lists.map(\.id))
                try onRemovedManualProgrammes?(previousLists.filter { !remainingIDs.contains($0.id) }.flatMap(\.manualProgrammes))
            }

            var firstError: Error?
            for (shared, zones) in inventories {
                let database = shared ? container.sharedCloudDatabase : container.privateCloudDatabase
                let previous = zones.filter { $0.zoneID.zoneName.hasPrefix("Household-") }.map { zone in
                    cache?.zones[SharedZoneCache.key(zoneID: zone.zoneID, shared: shared)]
                        ?? SharedZoneCache(zoneID: zone.zoneID, shared: shared)
                }
                let revision = cacheRevision
                let results = await SharedZoneBatchFetch.fetch(previous, database: database)
                guard session == generation else { return }
                guard revision == cacheRevision else { refreshRequested = true; continue }
                for zone in previous {
                    do {
                        guard let result = results[zone.zoneID] else {
                            throw APIError.message("iCloud did not return a shared list.")
                        }
                        let updated: SharedZoneCache
                        do { updated = try result.get() }
                        catch let error as CKError where error.code == .changeTokenExpired {
                            // Only the expired zone needs a new full snapshot.
                            updated = try await fetchZone(SharedZoneCache(zoneID: zone.zoneID, shared: shared), database: database)
                        }
                        guard session == generation else { return }
                        guard revision == cacheRevision else { refreshRequested = true; continue }
                        let updatedList = try updated.list()
                        cache?.zones[zone.key] = updated
                        if updated.recordData != zone.recordData {
                            publishList(updatedList, zoneID: zone.zoneID)
                        }
                    } catch {
                        guard session == generation else { return }
                        guard revision == cacheRevision else { refreshRequested = true; continue }
                        if let cloudError = error as? CKError,
                           [.zoneNotFound, .userDeletedZone, .permissionFailure].contains(cloudError.code) {
                            cache?.zones.removeValue(forKey: zone.key)
                            publishList(nil, zoneID: zone.zoneID)
                        } else {
                            // An individual record can return unknownItem without the zone
                            // being revoked. Keep the saved list and retry on the next fetch.
                            firstError = firstError ?? error
                        }
                    }
                }
            }
            try cache?.save(accountID: accountID)
            if let firstError { throw firstError }
            guard session == generation else { return }
            lastSuccessfulRefresh = Date()
            refreshMessage = nil
            try reconcileRemovedProgrammes()
            try await retainHistory(for: (try retainedShowIDs?() ?? []).union(showIDs))
        } catch {
            guard session == generation else { return }
            if let cloudError = error as? CKError, cloudError.code == .notAuthenticated { clearCachedLists() }
            refreshMessage = lists.isEmpty ? error.localizedDescription : "Couldn’t refresh. Showing saved shared lists."
            if reportErrors && !automatic { errorMessage = error.localizedDescription }
        }
    }

    private func fetchZone(_ previous: SharedZoneCache, database: CKDatabase) async throws -> SharedZoneCache {
        var updated = previous
        var retried = false
        while true {
            do {
                let token: CKServerChangeToken?
                do { token = try updated.changeToken() }
                catch { updated = SharedZoneCache(zoneID: previous.zoneID, shared: previous.shared); token = nil }
                let page = try await database.recordZoneChanges(inZoneWith: previous.zoneID, since: token)
                let records = try page.modificationResultsByID.values.map { try $0.get().record }
                try updated.apply(records: records, deleted: page.deletions.map(\.recordID), token: page.changeToken)
                if !page.moreComing { return updated }
            } catch let error as CKError where error.code == .changeTokenExpired && !retried {
                // An expired token requires a fresh snapshot of this zone, not every shared list.
                retried = true
                updated = SharedZoneCache(zoneID: previous.zoneID, shared: previous.shared)
            }
        }
    }

    private func publishCache(persist: Bool = true) {
        guard let cache, let accountID else { return }
        do {
            lists = try cache.lists()
            if persist { try cache.save(accountID: accountID) }
        } catch {
            refreshMessage = "Shared lists are available, but could not be saved on this device."
        }
    }

    private func publishList(_ list: HouseholdList?, zoneID: CKRecordZone.ID) {
        var updated = lists.filter { $0.zoneID != zoneID }
        if let list { updated.append(list) }
        lists = updated.sorted { $0.name < $1.name }
    }

    private func clearCachedLists() {
        cache = nil
        cachedOwnerVerified = false
        lists = []
        lastSuccessfulRefresh = nil
        if let accountID { try? FileManager.default.removeItem(at: SharedShowsCache.url(accountID: accountID)) }
        onAccountInvalidated?()
    }

    /// Merge acknowledged writes immediately, without advancing the server's change token.
    private func remember(_ record: CKRecord, shared: Bool, session: UUID) {
        remember([record], shared: shared, session: session)
    }

    private func remember(_ records: [CKRecord], shared: Bool, session: UUID, deleted: [CKRecord.ID] = []) {
        guard session == generation, let record = records.first else { return }
        cacheRevision += 1
        guard cache != nil else { return }
        let key = SharedZoneCache.key(zoneID: record.recordID.zoneID, shared: shared)
        var zone = cache?.zones[key] ?? SharedZoneCache(zoneID: record.recordID.zoneID, shared: shared)
        do {
            let token = try zone.changeToken()
            try zone.apply(records: records, deleted: deleted, token: token)
            let list = try zone.list()
            cache?.zones[key] = zone
            publishList(list, zoneID: zone.zoneID)
            if let accountID {
                do { try cache?.save(accountID: accountID) }
                catch { refreshMessage = "Shared lists are available, but could not be saved on this device." }
            }
        } catch {
            // Recover with a full fetch of this zone if its saved token or record is damaged.
            cache?.zones.removeValue(forKey: key)
            lastSuccessfulRefresh = nil
        }
    }

    func create(name: String) async throws {
        let session = generation
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, accountID != nil else { return }
        let zone = CKRecordZone(zoneName: "Household-" + UUID().uuidString)
        let database = container.privateCloudDatabase
        _ = try await database.save(zone)
        let header = CKRecord(recordType: "HouseholdList", recordID: .init(recordName: "list", zoneID: zone.zoneID))
        header["name"] = name as CKRecordValue
        let saved = try await database.save(header)
        remember(saved, shared: false, session: session)
        await refresh()
    }

    func delete(_ list: HouseholdList) async throws {
        guard !isDemo, accountID != nil else { return }
        let session = generation
        let database = database(for: list)
        if list.shared {
            // Participants leave the share without deleting the owner's records.
            let shareID = CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: list.zoneID)
            _ = try await database.deleteRecord(withID: shareID)
        } else {
            _ = try await database.deleteRecordZone(withID: list.zoneID)
        }
        guard session == generation else { throw CancellationError() }
        // Invalidate in-flight refresh results so they cannot restore the deleted list.
        cacheRevision += 1
        cache?.zones.removeValue(forKey: SharedZoneCache.key(zoneID: list.zoneID, shared: list.shared))
        lists.removeAll { $0.id == list.id }
        try onRemovedManualProgrammes?(list.manualProgrammes)
        lastSuccessfulRefresh = nil
        if loading { refreshRequested = true }
        if let accountID {
            do { try cache?.save(accountID: accountID) }
            catch {
                // Never leave the removed list's progress in a stale launch cache.
                // Other lists remain in memory and will be cached again on refresh.
                let url = SharedShowsCache.url(accountID: accountID)
                if FileManager.default.fileExists(atPath: url.path) {
                    try FileManager.default.removeItem(at: url)
                }
            }
        }
    }

    func setPhoto(_ image: UIImage?, for list: HouseholdList) async throws {
        let session = generation
        let data = try image.map { try Settings.profilePhotoData(for: $0) }
        let database = database(for: list)
        let headerID = CKRecord.ID(recordName: "list", zoneID: list.zoneID)
        let shareID = CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: list.zoneID)
        let fetched = try await database.records(for: list.shared ? [headerID] : [headerID, shareID])
        guard let headerResult = fetched[headerID] else {
            throw APIError.message("iCloud did not return the shared list.")
        }
        let header = try headerResult.get()
        header["photoData"] = data as CKRecordValue?
        var saving = [header]
        if !list.shared {
            guard let shareResult = fetched[shareID] else {
                throw APIError.message("iCloud did not return the list invitation.")
            }
            do {
                if let share = try shareResult.get() as? CKShare {
                    share[CKShare.SystemFieldKey.thumbnailImageData] = SharedListAvatar.image(name: list.name, photoData: data).pngData() as CKRecordValue?
                    saving.append(share)
                }
            } catch let error as CKError where error.code == .unknownItem {
                // A list need not have an invitation yet.
            }
        }
        let result = try await database.modifyRecords(saving: saving, deleting: [], savePolicy: .ifServerRecordUnchanged, atomically: true)
        for outcome in result.saveResults.values {
            let saved = try outcome.get()
            if saved.recordType == "HouseholdList" { remember(saved, shared: list.shared, session: session) }
        }
        guard session == generation else { return }
        if let index = lists.firstIndex(where: { $0.id == list.id }) {
            lists[index].photoData = data
        }
    }

    func share(for list: HouseholdList) async throws -> CKShare {
        let database = database(for: list)
        let id = CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: list.zoneID)
        do {
            guard let share = try await database.record(for: id) as? CKShare else {
                throw APIError.message("The invitation could not be loaded.")
            }
            let thumbnail = SharedListAvatar.image(name: list.name, photoData: list.photoData).pngData()
            if !list.shared, share[CKShare.SystemFieldKey.thumbnailImageData] as? Data != thumbnail {
                share[CKShare.SystemFieldKey.thumbnailImageData] = thumbnail as CKRecordValue?
                guard let saved = try await database.save(share) as? CKShare else {
                    throw APIError.message("The invitation image could not be saved.")
                }
                return saved
            }
            return share
        } catch let error as CKError where error.code == .unknownItem && !list.shared {
            let share = CKShare(recordZoneID: list.zoneID)
            share[CKShare.SystemFieldKey.title] = list.name as CKRecordValue
            share[CKShare.SystemFieldKey.thumbnailImageData] = SharedListAvatar.image(name: list.name, photoData: list.photoData).pngData() as CKRecordValue?
            share.publicPermission = .none
            guard let saved = try await database.save(share) as? CKShare else {
                throw APIError.message("The invitation could not be saved.")
            }
            return saved
        }
    }

    func accept(_ metadata: CKShare.Metadata) async {
        do {
            guard metadata.containerIdentifier == container.containerIdentifier else { return }
            _ = try await container.accept(metadata)
            invitationReceived = true
            await refresh()
        } catch { errorMessage = error.localizedDescription }
    }

    /// Re-following a show withdraws this participant's previous cleanup vote.
    func retainHistory(for showIDs: Set<Int>) async throws {
        guard !showIDs.isEmpty, let cache else { return }
        let owner = cache.ownerID
        let session = generation
        for zone in cache.zones.values {
            let candidates = try zone.list(removed: true)?.programmes.filter {
                showIDs.contains($0.id) && $0.discardedBy?.contains(owner) == true
            } ?? []
            let database = zone.shared ? container.sharedCloudDatabase : container.privateCloudDatabase
            for programme in candidates {
                let record = try await database.record(for: .init(recordName: "show-\(programme.id)", zoneID: zone.zoneID))
                guard session == generation else { throw CancellationError() }
                guard let data = record["payload"] as? Data else { continue }
                var current = try JSONDecoder().decode(SharedProgramme.self, from: data)
                guard current.discardedBy?.remove(owner) != nil else { continue }
                record["payload"] = try JSONEncoder().encode(current) as CKRecordValue
                let saved = try await database.save(record)
                guard session == generation else { throw CancellationError() }
                remember(saved, shared: zone.shared, session: session)
            }
        }
    }

    /// A participant's final removal must not destroy another participant's recovery data.
    /// Every accepted participant must explicitly release their final copy first.
    func discardRetainedHistory(_ showID: Int) async throws -> Bool {
        guard !isDemo else { return !showIDs.contains(showID) }
        guard !loading, accountID != nil else {
            throw APIError.message("Please wait for shared lists to finish updating.")
        }
        let session = generation
        await refresh()
        guard session == generation else { throw CancellationError() }
        guard refreshMessage == nil, let cache else {
            throw APIError.message("Could not check all shared lists. Your show and history have been kept. Try again when connected.")
        }
        guard !showIDs.contains(showID) else { return false }
        let owner = try await container.userRecordID().recordName
        guard session == generation else { throw CancellationError() }
        var archives: [(SharedZoneCache, [CKRecord])] = []
        // Check every zone before erasing any history; a failed fetch must leave archives intact.
        for seed in cache.zones.values {
            let database = seed.shared ? container.sharedCloudDatabase : container.privateCloudDatabase
            let zone = try await fetchZone(SharedZoneCache(zoneID: seed.zoneID, shared: seed.shared), database: database)
            guard session == generation else { throw CancellationError() }
            let records = try zone.records(forShowID: showID)
            guard let record = records.first(where: { $0.recordType == "HouseholdShow" }) else { continue }
            guard (record["removed"] as? Int ?? 0) != 0 else {
                throw APIError.message("This programme was added to a shared list. Refresh before removing it from My Shows.")
            }
            archives.append((seed, records))
        }
        for (seed, records) in archives {
            let database = seed.shared ? container.sharedCloudDatabase : container.privateCloudDatabase
            guard var record = records.first(where: { $0.recordType == "HouseholdShow" }) else { continue }
            if let payload = record["payload"] as? Data {
                var programme = try JSONDecoder().decode(SharedProgramme.self, from: payload)
                var discarded = programme.discardedBy ?? []
                discarded.insert(owner)
                programme.discardedBy = discarded
                let participants = try await retentionParticipants(in: seed, owner: owner)
                guard session == generation else { throw CancellationError() }
                if SharedHistoryRetention.canDiscard(discardedBy: discarded, participants: participants) {
                    record["payload"] = nil
                } else {
                    record["payload"] = try JSONEncoder().encode(programme) as CKRecordValue
                }
            }
            let deleting = record["payload"] == nil
                ? records.filter { $0.recordType == "HouseholdEpisode" }.map(\.recordID) : []
            // Save the archive's change tag with every batch. A concurrent restoration
            // aborts cleanup rather than deleting events from a newly active programme.
            let batches = max(1, (deleting.count + 99) / 100)
            for batch in 0..<batches {
                let ids = Array(deleting.dropFirst(batch * 100).prefix(100))
                let result = try await database.modifyRecords(saving: [record], deleting: ids,
                    savePolicy: .ifServerRecordUnchanged, atomically: true)
                guard session == generation else { throw CancellationError() }
                guard let saved = result.saveResults[record.recordID] else {
                    throw APIError.message("iCloud did not confirm history cleanup.")
                }
                record = try saved.get()
                for id in ids {
                    guard let outcome = result.deleteResults[id] else {
                        throw APIError.message("iCloud did not confirm episode cleanup.")
                    }
                    try outcome.get()
                }
                remember([record], shared: seed.shared, session: session, deleted: ids)
            }
        }
        return true
    }

    private func retentionParticipants(in zone: SharedZoneCache, owner: String) async throws -> Set<String>? {
        let database = zone.shared ? container.sharedCloudDatabase : container.privateCloudDatabase
        do {
            guard let share = try await database.record(for: .init(recordName: CKRecordNameZoneWideShare,
                                                                   zoneID: zone.zoneID)) as? CKShare else { return nil }
            guard share.publicPermission == .none else { return nil }
            let participants = share.participants.filter { $0.acceptanceStatus == .accepted || $0.role == .owner }
            let ids = participants.compactMap { $0.userIdentity.userRecordID?.recordName }
            guard ids.count == participants.count, !ids.isEmpty else { return nil }
            return Set(ids)
        } catch let error as CKError where error.code == .unknownItem && !zone.shared {
            return [owner] // An owned list without an invitation has only its owner.
        }
    }

    private func reconcileRemovedProgrammes() throws {
        let removedManual = try cache?.zones.values.flatMap {
            try $0.list(removed: true)?.manualProgrammes ?? []
        } ?? []
        try onRemovedManualProgrammes?(removedManual)
        let activeIDs = showIDs
        let removed = try cache?.zones.values.flatMap {
            try $0.list(removed: true)?.programmes ?? []
        } ?? []
        let owner = cache?.ownerID
        try onRemovedProgrammes?(removed.filter { programme in
            !activeIDs.contains(programme.id)
                && owner.map { programme.discardedBy?.contains($0) != true } != false
        })
    }

    func saveManual(_ entry: ManualProgramme, in list: HouseholdList, expectedRevision: UUID?) async throws {
        let session = generation
        if isDemo || PreviewEnvironment.isRunning {
            guard let index = lists.firstIndex(where: { $0.id == list.id }) else { throw CancellationError() }
            if let expectedRevision, lists[index].manualProgrammes.first(where: { $0.id == entry.id })?.revision != expectedRevision {
                throw APIError.message("This entry changed. Open it again.")
            }
            lists[index].manualProgrammes.removeAll { $0.id == entry.id }
            if !entry.deleted { lists[index].manualProgrammes.append(entry) }
            if entry.deleted { try onRemovedManualProgrammes?([entry]) }
            return
        }
        guard accountID != nil else { throw APIError.message("Connect your account to edit shared entries.") }
        let database = database(for: list)
        let id = CKRecord.ID(recordName: "manual-" + entry.id.uuidString, zoneID: list.zoneID)
        let record: CKRecord
        do { record = try await database.record(for: id) }
        catch let error as CKError where error.code == .unknownItem {
            guard expectedRevision == nil else { throw APIError.message("This entry was removed. Refresh the list.") }
            record = CKRecord(recordType: "HouseholdManual", recordID: id)
        }
        guard session == generation else { throw CancellationError() }
        if let expectedRevision {
            guard let data = record["payload"] as? Data,
                  try JSONDecoder().decode(ManualProgramme.self, from: data).revision == expectedRevision else {
                throw APIError.message("Someone changed this entry. Refresh before saving.")
            }
        } else if let payload = record["payload"] as? Data,
                  try !JSONDecoder().decode(ManualProgramme.self, from: payload).deleted {
            throw APIError.message("This entry already exists. Refresh before editing.")
        }
        record["payload"] = try JSONEncoder().encode(entry) as CKRecordValue
        let result = try await database.modifyRecords(saving: [record], deleting: [], savePolicy: .ifServerRecordUnchanged, atomically: true)
        guard session == generation else { throw CancellationError() }
        guard let outcome = result.saveResults[id] else { throw APIError.message("iCloud did not confirm this entry.") }
        let saved = try outcome.get()
        remember(saved, shared: list.shared, session: session)
        if let index = lists.firstIndex(where: { $0.id == list.id }) {
            lists[index].manualProgrammes.removeAll { $0.id == entry.id }
            if !entry.deleted { lists[index].manualProgrammes.append(entry) }
        }
        if entry.deleted { try onRemovedManualProgrammes?([entry]) }
    }

    func showInMyShows(_ showID: Int, visible: Bool = true) {
        if visible { personalShowIDs.insert(showID) }
        else { personalShowIDs.remove(showID) }
        if let accountID {
            UserDefaults.standard.set(Array(personalShowIDs), forKey: "sharedPersonalShows:" + accountID)
        }
    }

    /// Save the destination first: a failed copy must never remove the source.
    func move(_ programme: SharedProgramme, from source: HouseholdList, to destination: HouseholdList) async throws {
        guard source.id != destination.id else { return }
        let session = generation
        let zone = try await fetchZone(SharedZoneCache(zoneID: source.zoneID, shared: source.shared),
                                       database: database(for: source))
        guard session == generation else { throw CancellationError() }
        guard let current = try zone.list()?.programmes.first(where: { $0.id == programme.id }),
              current.revision == programme.revision else {
            throw APIError.message("This programme has changed or been removed. Refresh the list and try again.")
        }
        var copy = current
        copy.revision = UUID().uuidString
        try await add(copy, to: destination, failIfExists: true)
        guard session == generation else { throw CancellationError() }
        do { try await remove(current, from: source) }
        catch {
            throw APIError.message("The programme was added to the destination, but could not be removed from the original list. It is in both lists. Remove it from the original list when ready. " + error.localizedDescription)
        }
    }

    func add(_ programme: SharedProgramme, to list: HouseholdList, failIfExists: Bool = false) async throws {
        if isDemo || PreviewEnvironment.isRunning {
            guard let index = lists.firstIndex(where: { $0.id == list.id }) else { throw CancellationError() }
            let current = lists[index]
            if current.programmes.contains(where: { $0.id == programme.id }) {
                if failIfExists { throw APIError.message("This programme is already in the destination list.") }
                return
            }
            lists[index] = HouseholdList(zoneID: current.zoneID, name: current.name, shared: current.shared,
                                         programmes: current.programmes + [programme], photoData: current.photoData,
                                         manualProgrammes: current.manualProgrammes)
            return
        }
        let session = generation
        let id = CKRecord.ID(recordName: "show-\(programme.id)", zoneID: list.zoneID)
        let database = database(for: list)
        let record: CKRecord
        do {
            record = try await database.record(for: id)
        } catch let error as CKError where error.code == .unknownItem {
            record = CKRecord(recordType: "HouseholdShow", recordID: id)
        }
        guard session == generation else { throw CancellationError() }
        if record["payload"] != nil && (record["removed"] as? Int ?? 0) == 0 {
            if failIfExists {
                throw APIError.message("This programme is already in the destination list. Its progress has not been overwritten.")
            }
            // A previous attempt may have saved successfully without updating this device.
            try publishAddedProgramme(record, in: list)
            return
        }
        // Restore this list's own seed and revision, so its episode events (including
        // unwatches and skips) remain authoritative instead of importing personal history.
        var restored = programme
        if let data = record["payload"] as? Data {
            restored = try JSONDecoder().decode(SharedProgramme.self, from: data)
        }
        restored.removalID = nil
        restored.movedToPersonalLibrary = nil
        restored.discardedBy = nil
        record["payload"] = try JSONEncoder().encode(restored) as CKRecordValue
        record["removed"] = 0 as CKRecordValue
        let saved = try await database.save(record)
        guard session == generation else { throw CancellationError() }
        try publishAddedProgramme(saved, in: list)
        await refresh()
    }

    /// A confirmed add must be visible even when the disk cache needs recovery.
    func publishAddedProgramme(_ record: CKRecord, in list: HouseholdList) throws {
        guard let data = record["payload"] as? Data else {
            throw APIError.message("The shared programme could not be read.")
        }
        let programme = try JSONDecoder().decode(SharedProgramme.self, from: data)
        remember(record, shared: list.shared, session: generation)
        if lists.first(where: { $0.id == list.id })?.programmes.contains(where: { $0.id == programme.id }) == true {
            return
        }

        // Keep the confirmed server payload visible if remember could not retain it.
        // The next refresh will recover the cache; adding must not depend on that fetch.
        let current = lists.first(where: { $0.id == list.id }) ?? list
        var programmes = current.programmes.filter { $0.id != programme.id }
        programmes.append(programme)
        let updated = HouseholdList(zoneID: current.zoneID, name: current.name, shared: current.shared,
                                    programmes: programmes.sorted { $0.show.title < $1.show.title },
                                    photoData: current.photoData, manualProgrammes: current.manualProgrammes)
        if let index = lists.firstIndex(where: { $0.id == list.id }) {
            lists[index] = updated
        } else {
            lists.append(updated)
            lists.sort { $0.name < $1.name }
        }
        lastSuccessfulRefresh = nil
    }

    func setNotes(_ notes: String, for programme: SharedProgramme, in list: HouseholdList) async throws {
        if isDemo {
            guard var current = lists.first(where: { $0.id == list.id })?.programmes.first(where: { $0.id == programme.id }) else { return }
            current.notes = notes
            replaceDemoProgramme(current, in: list)
            return
        }
        let session = generation
        let database = database(for: list)
        let id = CKRecord.ID(recordName: "show-\(programme.id)", zoneID: list.zoneID)
        let record = try await database.record(for: id)
        guard session == generation else { throw CancellationError() }
        guard (record["removed"] as? Int ?? 0) == 0,
              let data = record["payload"] as? Data else {
            throw APIError.message("This programme is no longer shared.")
        }
        var current = try JSONDecoder().decode(SharedProgramme.self, from: data)
        guard current.revision == programme.revision,
              (current.notes ?? "") == (programme.notes ?? "") else {
            remember(record, shared: list.shared, session: session)
            throw APIError.message("The shared notes have changed. Your draft has been kept. Close the editor and reopen it to review the latest notes before trying again.")
        }
        // Preserve the latest programme payload and leave episode event records untouched.
        current.notes = notes
        record["payload"] = try JSONEncoder().encode(current) as CKRecordValue
        let result = try await database.modifyRecords(saving: [record], deleting: [],
                                                      savePolicy: .ifServerRecordUnchanged, atomically: true)
        guard let outcome = result.saveResults[id] else {
            throw APIError.message("iCloud did not confirm that the notes were saved.")
        }
        let saved = try outcome.get()
        guard session == generation else { throw CancellationError() }
        remember(saved, shared: list.shared, session: session)
    }

    func remove(_ programme: SharedProgramme, from list: HouseholdList,
                movingToPersonalLibrary: Bool = false) async throws {
        let session = generation
        let database = database(for: list)
        let id = CKRecord.ID(recordName: "show-\(programme.id)", zoneID: list.zoneID)
        let record = try await database.record(for: id)
        guard session == generation else { throw CancellationError() }
        guard let payload = record["payload"] as? Data else {
            throw APIError.message("This shared programme could not be read.")
        }
        var current = try JSONDecoder().decode(SharedProgramme.self, from: payload)
        guard current.revision == programme.revision else {
            throw APIError.message("This programme has been replaced. Refresh the list before removing it.")
        }
        // Keep the revision and every episode event for accidental-removal recovery.
        // A separate removal identifier makes repeated remove/restore cycles distinguishable.
        if (record["removed"] as? Int ?? 0) == 0 {
            current.removalID = UUID().uuidString
            current.movedToPersonalLibrary = movingToPersonalLibrary ? true : nil
            record["payload"] = try JSONEncoder().encode(current) as CKRecordValue
        }
        record["removed"] = 1 as CKRecordValue
        let result = try await database.modifyRecords(saving: [record], deleting: [],
                                                      savePolicy: .ifServerRecordUnchanged, atomically: true)
        guard let outcome = result.saveResults[id] else {
            throw APIError.message("iCloud did not confirm the removal.")
        }
        let saved = try outcome.get()
        guard session == generation else { throw CancellationError() }
        remember(saved, shared: list.shared, session: session)
        // A confirmed removal must also work when the local cache needs recovery.
        if let index = lists.firstIndex(where: { $0.id == list.id }) {
            let existing = lists[index]
            lists[index] = HouseholdList(zoneID: existing.zoneID, name: existing.name,
                shared: existing.shared, programmes: existing.programmes.filter { $0.id != programme.id },
                photoData: existing.photoData, manualProgrammes: existing.manualProgrammes)
        }
        if !showIDs.contains(programme.id) { try onRemovedProgrammes?([current]) }
        await refresh()
    }

    func setWatched(_ episode: RemoteEpisode, showID: Int, in list: HouseholdList, watched: Bool) async throws {
        try await updateEpisodes([episode], showID: showID, in: list, action: .watched(watched))
    }

    /// Fetch and save episodes in batches, retaining confirmed saves if part of a batch fails.
    func updateEpisodes(_ episodes: [RemoteEpisode], showID: Int, in list: HouseholdList,
                        action: SharedEpisodeAction, progress: (Int) -> Void = { _ in }) async throws {
        if isDemo {
            guard let current = lists.first(where: { $0.id == list.id })?.programmes.first(where: { $0.id == showID }) else {
                throw APIError.message("This programme is no longer shared.")
            }
            var watched = current.episodes
            var skipped = current.skippedEpisodeIDs ?? []
            for episode in episodes {
                switch action {
                case .watched(let value):
                    if value {
                        guard Dates.parse(episode.firstAired).map({ AirDates.hasAired($0) }) != false else { continue }
                        if !watched.contains(where: { $0.id == episode.ids.trakt }) {
                            watched.append(SharedEpisode(id: episode.ids.trakt, season: episode.season,
                                                         number: episode.number, watchedAt: Date()))
                        }
                        skipped.remove(episode.ids.trakt)
                    } else {
                        watched.removeAll { $0.id == episode.ids.trakt }
                    }
                case .skipped(let value):
                    if value && !watched.contains(where: { $0.id == episode.ids.trakt }) {
                        skipped.insert(episode.ids.trakt)
                    } else {
                        skipped.remove(episode.ids.trakt)
                    }
                }
            }
            replaceDemoProgramme(SharedProgramme(show: current.show, addedBy: current.addedBy, episodes: watched,
                                                skippedEpisodeIDs: skipped, notes: current.notes, revision: current.revision), in: list)
            progress(episodes.count)
            return
        }
        let database = database(for: list)
        let session = generation
        guard let programme = list.programmes.first(where: { $0.id == showID }) else {
            throw APIError.message("This programme is no longer shared.")
        }
        do {
            let showRecord = try await database.record(for: .init(recordName: "show-\(showID)", zoneID: list.zoneID))
            guard (showRecord["removed"] as? Int ?? 0) == 0,
                  let data = showRecord["payload"] as? Data else {
                throw APIError.message("This shared programme has changed. Refresh the list before editing its progress.")
            }
            let seed = try JSONDecoder().decode(SharedProgramme.self, from: data)
            guard seed.revision == programme.revision else {
                throw APIError.message("This shared programme has changed. Refresh the list before editing its progress.")
            }
            var completed = 0
            var seen = Set<Int>()
            let unique = episodes.filter { seen.insert($0.ids.trakt).inserted }
            // Bound requests for unusually long seasons while batching ordinary seasons.
            for offset in stride(from: 0, to: unique.count, by: 100) {
                try Task.checkCancellation()
                guard session == generation else { throw APIError.message("Your account changed. Update stopped.") }
                let chunk = Array(unique[offset..<min(offset + 100, unique.count)])
                let ids = chunk.map {
                    CKRecord.ID(recordName: "episode-\(programme.revision)-\($0.ids.trakt)", zoneID: list.zoneID)
                }
                let fetched = try await database.records(for: ids)
                guard session == generation else { throw APIError.message("Your account changed. Update stopped.") }
                var records: [CKRecord] = []
                for (episode, id) in zip(chunk, ids) {
                    guard let result = fetched[id] else {
                        throw APIError.message("iCloud did not return an episode. Refresh and try again.")
                    }
                    let record: CKRecord
                    do { record = try result.get() }
                    catch let error as CKError where error.code == .unknownItem {
                        record = CKRecord(recordType: "HouseholdEpisode", recordID: id)
                        record["watchedAt"] = seed.episodes.first { $0.id == episode.ids.trakt }?.watchedAt as CKRecordValue?
                    }
                    record["revision"] = programme.revision as CKRecordValue
                    record["showID"] = showID as CKRecordValue
                    record["episodeID"] = episode.ids.trakt as CKRecordValue
                    record["season"] = episode.season as CKRecordValue
                    record["number"] = episode.number as CKRecordValue
                    switch action {
                    case .watched(let watched):
                        if watched && Dates.parse(episode.firstAired).map({ !AirDates.hasAired($0) }) == true {
                            completed += 1
                            continue
                        }
                        if watched {
                            if record["watchedAt"] == nil { record["watchedAt"] = Date() as CKRecordValue }
                            record["skipped"] = 0 as CKRecordValue
                        } else { record["watchedAt"] = nil }
                    case .skipped(let skipped):
                        // Preserve watches made by another participant after this screen loaded.
                        record["skipped"] = (skipped && record["watchedAt"] == nil ? 1 : 0) as CKRecordValue
                    }

                    records.append(record)
                }
                try Task.checkCancellation()
                guard session == generation else { throw APIError.message("Your account changed. Update stopped.") }
                if !records.isEmpty {
                    let result = try await database.modifyRecords(saving: records, deleting: [],
                                                                  savePolicy: .ifServerRecordUnchanged, atomically: false)
                    guard session == generation else { throw APIError.message("Your account changed. Update stopped.") }
                    var failure: (any Error)?
                    var savedRecords: [CKRecord] = []
                    // Retain every successful save, even when another record conflicts.
                    for record in records {
                        switch result.saveResults[record.recordID] {
                        case .success(let saved):
                            savedRecords.append(saved)
                            completed += 1
                        case .failure(let error):
                            failure = failure ?? error
                        case nil:
                            failure = failure ?? APIError.message("iCloud did not confirm an episode update.")
                        }
                    }
                    remember(savedRecords, shared: list.shared, session: session)
                    progress(completed)
                    if let failure { throw failure }
                } else {
                    progress(completed)
                }
            }
        } catch {
            await refresh(reportErrors: false)
            throw error
        }
        // Confirmed records have already been merged by remember. A full refresh
        // here adds a round trip for every shared list to each progress update.
        // Only recover synchronously if the local cache could not retain the saves.
        let key = SharedZoneCache.key(zoneID: list.zoneID, shared: list.shared)
        if cache?.zones[key] == nil {
            await refresh()
        }
    }

}

enum SharedHistoryPlan {
    /// Compare episode identities, not counts: histories may have different gaps.
    static func changes(shared: [SharedEpisode], watched: Set<String>, catalogue: [RemoteEpisode]) throws -> [SharedHistoryChange] {
        let target = Set(shared.map { "\($0.season):\($0.number)" })
        let known = Set(catalogue.map { "\($0.season):\($0.number)" })
        guard watched.subtracting(target).isSubset(of: known) else {
            throw APIError.message("Some watched episodes could not be found in Trakt's catalogue. No history has been changed. Try again later.")
        }
        var seen = Set<Int>()
        var changes = shared.filter {
            !watched.contains("\($0.season):\($0.number)") && seen.insert($0.id).inserted
        }.map { SharedHistoryChange(episode: $0, watched: true) }
        changes += catalogue.filter {
            let key = "\($0.season):\($0.number)"
            return watched.contains(key) && !target.contains(key) && seen.insert($0.ids.trakt).inserted
        }.map {
            SharedHistoryChange(episode: SharedEpisode(id: $0.ids.trakt, season: $0.season,
                                                       number: $0.number, watchedAt: .distantPast), watched: false)
        }
        return changes.sorted { ($0.episode.season, $0.episode.number) < ($1.episode.season, $1.episode.number) }
    }
}
