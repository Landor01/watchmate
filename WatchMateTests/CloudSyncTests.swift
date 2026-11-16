import Foundation
import Testing
import UIKit
@testable import WatchMate

struct CloudSyncTests {
    @Test @MainActor func photoIsDownsampledBeforeCropping() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let original = UIGraphicsImageRenderer(size: CGSize(width: 3000, height: 2000), format: format).image { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 3000, height: 2000))
        }
        let data = try #require(original.jpegData(compressionQuality: 0.8))
        let decoded = try #require(Settings.photoForCropping(data))
        #expect(decoded.cgImage?.width == 2048)
        #expect((decoded.cgImage?.height ?? 0) <= 1366)
        let camera = Settings.photoForCropping(original)
        #expect(camera.size.width * camera.scale == 2048)
        #expect(Settings.photoForCropping(Data("invalid".utf8)) == nil)
    }

    @Test func singleNoteEditPreservesOtherBaselinesAndSurvivesRelaunch() throws {
        var journal = CloudSyncJournal()
        let region = Data("GB".utf8)
        let note = Data("Updated note".utf8)
        journal.capture(["region": region, "notes:7": Data()])
        journal.pending = []
        let regionRevision = journal.values["region"]
        journal.captureValue(note, for: "notes:7")
        let restored = try JSONDecoder().decode(CloudSyncJournal.self, from: JSONEncoder().encode(journal))
        #expect(restored.baseline["region"] == region)
        #expect(restored.values["region"] == regionRevision)
        #expect(restored.values["notes:7"]?.data == note)
        #expect(restored.pending == ["notes:7"])
        let edited = journal.values
        journal.captureValue(note, for: "notes:7")
        journal.capture(["region": region, "notes:7": note])
        #expect(journal.values == edited)
    }

    @Test func finalShowRemovalClearsPreferencesWithoutTouchingAnotherShow() throws {
        var journal = CloudSyncJournal()
        journal.capture(["show:7": Data("metadata".utf8), "notes:7": Data("notes".utf8),
                         "skip:7:1:1": Data("skip".utf8), "notes:70": Data("keep".utf8),
                         "skip:70:1:1": Data("keep skip".utf8)])
        let older = try #require(journal.values["notes:7"])
        try journal.clearShowPreferences(7)
        journal = try JSONDecoder().decode(CloudSyncJournal.self, from: JSONEncoder().encode(journal))
        journal.merge("notes:7", value: older)
        #expect(journal.values["show:7"]?.data.isEmpty == true)
        #expect(journal.values["notes:7"]?.data.isEmpty == true)
        #expect(journal.values["skip:7:1:1"]?.data.isEmpty == true)
        #expect(try JSONDecoder().decode(Bool.self, from: #require(journal.values["following:7"]?.data)) == false)
        #expect(journal.values["notes:70"]?.data == Data("keep".utf8))
        #expect(journal.values["skip:70:1:1"]?.data == Data("keep skip".utf8))
    }

    @Test func unchangedSnapshotDoesNotCreateAnotherRevision() {
        var journal = CloudSyncJournal()
        let snapshot = ["region": Data("GB".utf8)]
        journal.capture(snapshot)
        let first = journal.values
        journal.pending = []
        journal.capture(snapshot)
        #expect(journal.values == first)
        #expect(journal.pending.isEmpty)
    }

    @Test func editDuringSyncSurvivesOlderServerResponse() throws {
        var journal = CloudSyncJournal()
        journal.capture(["region": Data("GB".utf8)])
        let sent = try #require(journal.values["region"])
        let edited = CloudValue(data: Data("FR".utf8),
                                modifiedAt: sent.modifiedAt.addingTimeInterval(1), revision: "new-edit")
        journal.values["region"] = edited
        journal.baseline["region"] = edited.data
        journal.pending.insert("region")
        journal.merge("region", value: sent)
        #expect(journal.values["region"] == edited)
        #expect(journal.pending.contains("region"))
    }

    @Test @MainActor func profilePhotoIsBoundedForCloudRecord() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 1800, height: 1200), format: format).image { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1800, height: 1200))
        }
        let data = try Settings.profilePhotoData(for: image)
        let decoded = try #require(UIImage(data: data))
        #expect(data.count <= 512_000)
        #expect(decoded.size.width <= 512)
        #expect(decoded.size.height <= 512)
    }

    @Test func profilePhotoRestoresOnAnotherDeviceWithoutReupload() throws {
        let photo = Data([0xFF, 0xD8, 0x00, 0xFF, 0xD9])
        var source = CloudSyncJournal()
        source.capture(["profilePhoto": photo])
        let restored = try JSONDecoder().decode(CloudSyncJournal.self, from: JSONEncoder().encode(source))
        var destination = CloudSyncJournal()
        destination.capture([:], initial: true)
        destination.merge("profilePhoto", value: try #require(restored.values["profilePhoto"]))
        destination.baseline = ["profilePhoto": photo]
        destination.capture(["profilePhoto": photo])
        #expect(destination.values["profilePhoto"]?.data == photo)
        #expect(destination.pending.isEmpty)
    }

    private func value(_ text: String, date: TimeInterval = 100, revision: String = "remote") -> CloudValue {
        CloudValue(data: Data(text.utf8), modifiedAt: Date(timeIntervalSince1970: date), revision: revision)
    }

    @Test func existingCloudChoicesWinDuringMigration() {
        var journal = CloudSyncJournal()
        journal.capture(["region": Data("GB".utf8)], initial: true)
        let remote = CloudValue(data: Data("FR".utf8), modifiedAt: .distantPast, revision: "old-import")
        journal.merge("region", value: remote)
        #expect(journal.values["region"] == remote)
        #expect(!journal.pending.contains("region"))
    }

    @Test func editsToDifferentEpisodesMergeIndependently() {
        var journal = CloudSyncJournal()
        journal.capture(["skip:1:1:1": Data("true".utf8)])
        journal.merge("skip:1:1:2", value: value("true"))
        #expect(journal.values.count == 2)
        #expect(journal.pending == ["skip:1:1:1"])
    }

    @Test func unskipIsAnExplicitValueAndSurvivesRelaunch() throws {
        var journal = CloudSyncJournal()
        journal.capture(["skip:1:1:1": Data("true".utf8)])
        journal.capture(["skip:1:1:1": Data("false".utf8)])
        let restored = try JSONDecoder().decode(CloudSyncJournal.self, from: JSONEncoder().encode(journal))
        #expect(restored.values["skip:1:1:1"]?.data == Data("false".utf8))
        #expect(restored.pending == ["skip:1:1:1"])
    }

    @Test func olderRemoteValueCannotUndoAnOfflineEdit() {
        var journal = CloudSyncJournal()
        journal.capture(["following:1": Data("false".utf8)])
        journal.merge("following:1", value: value("true"))
        #expect(journal.values["following:1"]?.data == Data("false".utf8))
        #expect(journal.pending.contains("following:1"))
    }

    @Test func acceptedRemoteValuesAreNotUploadedAgain() {
        var journal = CloudSyncJournal()
        journal.merge("region", value: value("FR"))
        journal.baseline = ["region": Data("FR".utf8)]
        journal.capture(["region": Data("FR".utf8)])
        #expect(journal.pending.isEmpty)
    }

    @Test func clearingLocalCacheDoesNotDeleteCloudChoices() {
        var journal = CloudSyncJournal()
        journal.capture(["following:1": Data("false".utf8)])
        journal.capture([:])
        #expect(journal.values["following:1"]?.data == Data("false".utf8))
        #expect(journal.pending.contains("following:1"))
    }

    @Test func equalTimestampConflictsHaveDeterministicWinner() {
        var first = CloudSyncJournal()
        var second = CloudSyncJournal()
        let a = value("true", revision: "a")
        let b = value("false", revision: "b")
        first.merge("skip:1:1:1", value: a)
        first.merge("skip:1:1:1", value: b)
        second.merge("skip:1:1:1", value: b)
        second.merge("skip:1:1:1", value: a)
        #expect(first.values == second.values)
    }
}
