import Foundation
import UIKit
import XCTest
@testable import DustShine

final class StorageTests: XCTestCase {
    private func repository() -> Repository {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return Repository(root: root)
    }

    private func picture(_ color: UIColor = .cyan) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 1600, height: 800)
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            context.cgContext.setFillColor(color.cgColor)
            context.cgContext.fill(CGRect(origin: .zero, size: size))
        }
    }

    private func january(_ day: Int) throws -> Date {
        try XCTUnwrap(HouseCalendar.current.date(from: DateComponents(year: 2026, month: 1, day: day, hour: 12)))
    }

    private func files(_ folder: String, in repo: Repository) throws -> Set<String> {
        try Set(FileManager.default.contentsOfDirectory(atPath: repo.root.appendingPathComponent(folder).path))
    }

    func testCorruptMainFileStillListsAndRestoresEarlierSnapshot() throws {
        let repo = repository()
        let old = try repo.update { $0.settings.hour = 8 }
        try repo.snapshot(now: january(1))
        try Data("broken".utf8).write(to: repo.root.appendingPathComponent("house.json"), options: .atomic)
        XCTAssertThrowsError(try repo.read())
        let result = try repo.refreshSnapshots(now: january(2))
        XCTAssertNotNil(result.creationError)
        XCTAssertEqual(result.names, ["2026-01-01.json"])
        let backup = try repo.export(snapshot: XCTUnwrap(result.names.first))
        try repo.restore(backup, expected: repo.revision())
        XCTAssertEqual(try repo.read(), old)
    }

    func testDirectoryFailureIsNotAnEmptyBackupList() throws {
        let repo = repository()
        try FileManager.default.createDirectory(at: repo.root, withIntermediateDirectories: true)
        try Data([0]).write(to: repo.root.appendingPathComponent("Backups"))
        XCTAssertThrowsError(try repo.refreshSnapshots())
    }

    func testCorruptOrMissingPhotoNamesRoomAndCannotRotateSnapshots() throws {
        let repo = repository()
        try repo.update { $0.settings.hour = 8 }
        for day in 1...7 { try repo.snapshot(now: january(day)) }
        let previous = try repo.snapshotNames()
        let name = try repo.savePhoto(picture())
        let room = Room(name: "Attic", template: "living", photo: name)
        try repo.update { $0.rooms = [room] }
        let url = repo.root.appendingPathComponent("Photos").appendingPathComponent(name)
        var bytes = try Data(contentsOf: url)
        bytes.removeLast(2)
        try bytes.write(to: url, options: .atomic)
        for missing in [false, true] {
            if missing { try FileManager.default.removeItem(at: url) }
            XCTAssertThrowsError(try repo.export()) { error in
                XCTAssertTrue(error.localizedDescription.contains(room.title))
            }
            let result = try repo.refreshSnapshots(now: january(8))
            XCTAssertTrue(result.creationError?.contains(room.title) == true)
            XCTAssertEqual(result.names, previous)
        }
        XCTAssertTrue(try repo.export(snapshot: "2026-01-01.json").house.rooms.isEmpty)
    }

    func testWidgetCompletionAfterConfirmationRequiresNewRevision() throws {
        let app = repository()
        let widget = Repository(root: app.root)
        let room = Room(name: "Guest", template: "living")
        let date = try january(3)
        let chore = Chore(roomID: room.id, name: "Dust", icon: "sparkles",
                          cycle: .daily, minutes: 5, lastDone: try january(1))
        try app.update { $0 = House(rooms: [room], chores: [chore]) }
        try app.snapshot(now: date)
        let backup = try app.export()
        let expected = try app.revision()
        let latest = try widget.update { _ = $0.finish(chore.id, at: date, personID: nil) }
        XCTAssertEqual(latest.logs.count, 1)
        XCTAssertThrowsError(try app.restore(backup, expected: expected)) { error in
            guard case StorageFailure.changed = error else { return XCTFail("Expected a revision conflict") }
        }
        XCTAssertEqual(try app.read(), latest)
        try app.restore(backup, expected: app.revision())
        XCTAssertEqual(try app.read(), backup.house)
    }

    func testFailedRestoreRemovesOnlyNewPairsAndKeepsReusedSnapshotFiles() throws {
        let repo = repository()
        let keep = try repo.savePhoto(picture())
        let before = try repo.update { $0.rooms = [Room(name: "Office", template: "living", photo: keep)] }
        try repo.snapshot(now: january(1))
        var backup = try repo.export()
        for title in ["Hall", "Deck"] {
            let name = UUID().uuidString + ".jpg"
            backup.house.rooms.append(Room(name: title, template: "living", photo: name))
            backup.photos[name] = backup.photos[keep]
        }
        var reachedCommit = false
        let full = Repository(root: repo.root) { _, _ in
            reachedCommit = true
            XCTAssertEqual(try self.files("Photos", in: repo).count, 3)
            XCTAssertEqual(try self.files("Thumbnails", in: repo).count, 3)
            throw CocoaError(.fileWriteOutOfSpace)
        }
        XCTAssertThrowsError(try full.restore(backup, expected: full.revision()))
        XCTAssertTrue(reachedCommit)
        XCTAssertEqual(try files("Photos", in: repo), Set([keep]))
        XCTAssertEqual(try files("Thumbnails", in: repo), Set([keep]))
        XCTAssertEqual(try repo.read(), before)
        XCTAssertEqual(try repo.export(snapshot: "2026-01-01.json").house, before)
    }

    func testRoomPhotoRollsBackOnNoOpAndFirstCommitFailure() throws {
        let repo = repository()
        let image = picture()
        try repo.update(photo: image) { _, filename in XCTAssertNotNil(filename) }
        let full = Repository(root: repo.root) { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        XCTAssertThrowsError(try full.update(photo: image) { data, filename in
            data.rooms.append(Room(name: "Office", template: "living", photo: filename))
        })
        XCTAssertTrue(try files("Photos", in: repo).isEmpty)
        XCTAssertTrue(try files("Thumbnails", in: repo).isEmpty)
        XCTAssertTrue(try repo.read().rooms.isEmpty)
        let saved = try repo.update(photo: image) { data, filename in
            data.rooms.append(Room(name: "Office", template: "living", photo: filename))
        }
        XCTAssertEqual(try files("Photos", in: repo), saved.photoNames)
        XCTAssertEqual(try files("Thumbnails", in: repo), saved.photoNames)
    }

    func testPortableBackupChecksFileAndTotalBeforeDecodingFirstPhoto() throws {
        let repo = repository()
        try FileManager.default.createDirectory(at: repo.root, withIntermediateDirectories: true)
        let file = repo.root.appendingPathComponent("large.json")
        try Data().write(to: file)
        let output = try FileHandle(forWritingTo: file)
        defer { try? output.close() }
        try output.truncate(atOffset: UInt64(Transfers.maxFileBytes + 1))
        XCTAssertThrowsError(try Transfers.read(file)) { error in
            guard case StorageFailure.tooLarge = error else { return XCTFail("Expected a file size limit") }
        }
        try output.truncate(atOffset: 0)
        try output.seek(toOffset: 0)
        let rooms = (1...10).map { Room(name: "Room \($0)", template: "living", photo: UUID().uuidString + ".jpg") }
        let house = House(rooms: rooms)
        try output.write(contentsOf: Data("{\"house\":".utf8))
        try output.write(contentsOf: JSONEncoder().encode(house))
        try output.write(contentsOf: Data(",\n\"photos\":{\n".utf8))
        for (i, name) in house.photoNames.sorted().enumerated() {
            if i > 0 { try output.write(contentsOf: Data(",\n".utf8)) }
            try output.write(contentsOf: Data("\"\(name)\":\"".utf8))
            try output.seek(toOffset: output.offset() + 5_200_000)
            try output.write(contentsOf: Data([0x22]))
        }
        try output.write(contentsOf: Data("\n}}".utf8))
        XCTAssertThrowsError(try Transfers.read(file)) { error in
            guard case StorageFailure.tooLarge = error else { return XCTFail("Expected the photo budget") }
        }
    }

    func testPortableJSONRoundTripsZeroAndMultipleImagesAndRejectsOversizedExport() throws {
        let repo = repository()
        let url = repo.root.appendingPathComponent("backup.json")
        try repo.update { $0.rooms = [Room(name: "Shelf\n\"A\"", template: "living")] }
        for count in [0, 2] {
            if count > 0 {
                let names = try [UIColor.orange, UIColor.gray].map { try repo.savePhoto(picture($0)) }
                try repo.update { house in
                    house.rooms[0].photo = names[0]
                    house.rooms.append(Room(name: "Hall", template: "living", photo: names[1]))
                }
            }
            let source = try repo.export()
            let bytes = try Transfers.encode(source)
            XCTAssertNoThrow(try JSONSerialization.jsonObject(with: bytes))
            try bytes.write(to: url, options: .atomic)
            let imported = try Transfers.read(url)
            XCTAssertEqual(imported.house, source.house)
            XCTAssertEqual(imported.photos.count, count)
            XCTAssertEqual(imported.photos, source.photos)
        }
        var oversized = try repo.export()
        let name = try XCTUnwrap(oversized.photos.keys.first)
        oversized.photos[name] = Data(count: Transfers.maxPhotoBytes + 1)
        XCTAssertThrowsError(try Transfers.encode(oversized)) { error in
            guard case StorageFailure.tooLarge = error else { return XCTFail("Expected a per-photo limit") }
        }
    }

    func testSevenSnapshotsKeepDeletedPhotosAndRestoreThem() throws {
        let repo = repository()
        let name = try repo.savePhoto(picture())
        let room = Room(name: "Office", template: "living", photo: name)
        try repo.update { $0.rooms.append(room) }
        for day in 1...10 {
            let parts = DateComponents(year: 2026, month: 1, day: day, hour: 10)
            let date = try XCTUnwrap(HouseCalendar.current.date(from: parts))
            try repo.snapshot(now: date)
            try repo.snapshot(now: date)
            if day == 4 { try repo.update { $0.removeRoom(room.id) } }
        }
        let names = try repo.snapshotNames()
        XCTAssertEqual(names.count, 7)
        XCTAssertEqual(names.first, "2026-01-10.json")
        XCTAssertEqual(names.last, "2026-01-04.json")
        XCTAssertTrue(try repo.read().rooms.isEmpty)
        let saved = try repo.export(snapshot: "2026-01-04.json")
        XCTAssertNotNil(saved.photos[name])
        try repo.restore(saved, expected: repo.revision())
        XCTAssertEqual(try repo.read().rooms, [room])
        XCTAssertNotNil(repo.photo(name))
        XCTAssertNotNil(repo.photo(name, thumbnail: true))
    }

    func testPortableRoundTripIncludesJPEGAndRebuildsThumbnail() throws {
        let source = repository()
        let target = repository()
        let photo = try source.savePhoto(picture())
        var original = House.demo("cleanup", now: Date())
        original.settings.hour = 18
        original.rooms[0].photo = photo
        try source.update { $0 = original }
        let full = try XCTUnwrap(source.photo(photo)?.cgImage)
        let thumb = try XCTUnwrap(source.photo(photo, thumbnail: true)?.cgImage)
        XCTAssertEqual(full.width, 1200)
        XCTAssertEqual(full.height, 600)
        XCTAssertEqual(thumb.width, 400)
        XCTAssertEqual(thumb.height, 200)
        let file = source.root.appendingPathComponent("export.json")
        let bytes = try Transfers.encode(source.export())
        try bytes.write(to: file, options: .atomic)
        let backup = try Transfers.read(file)
        let restored = try target.restore(backup, expected: target.revision())
        XCTAssertEqual(restored.settings, original.settings)
        XCTAssertEqual(restored.plan, original.plan)
        XCTAssertEqual(restored.logs, original.logs)
        XCTAssertEqual(restored.chores, original.chores)
        XCTAssertEqual(restored.people, original.people)
        let replacement = try XCTUnwrap(restored.rooms.first?.photo)
        XCTAssertEqual(try target.export().photos[replacement], backup.photos[photo])
        XCTAssertEqual(target.photo(replacement, thumbnail: true)?.cgImage?.width, 400)
        XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("unlocked"))
    }

    func testConflictingPhotoNamesNeverOverwriteEarlierSnapshots() throws {
        let repo = repository()
        let old = try repo.savePhoto(picture())
        let room = Room(name: "Desk", template: "living", photo: old)
        try repo.update { $0.rooms = [room] }
        try repo.snapshot()
        let name = try XCTUnwrap(repo.snapshotNames().first)
        var portable = try repo.export()
        let original = portable.photos[old]
        let red = try XCTUnwrap(repo.photo(try repo.savePhoto(picture(.red))))
        portable.photos[old] = try XCTUnwrap(red.jpegData(compressionQuality: 0.8))
        let fresh = try repo.restore(portable, expected: repo.revision())
        XCTAssertNotEqual(fresh.rooms.first?.photo, old)
        XCTAssertEqual(try repo.export(snapshot: name).photos[old], original)
    }

    func testCorruptAndUnsafeBackupsNeverReplaceLiveState() throws {
        let repo = repository()
        let before = try repo.update { $0.settings.theme = 2 }
        var backup = Backup(house: before, photos: [:])
        backup.house.version = 99
        XCTAssertThrowsError(try repo.restore(backup, expected: repo.revision()))
        backup.house = before
        backup.house.rooms = [Room(name: "Test", template: "kitchen", photo: "../house.json")]
        XCTAssertThrowsError(try repo.restore(backup, expected: repo.revision()))
        XCTAssertNil(repo.photo("../house.json"))
        XCTAssertThrowsError(try repo.export(snapshot: "../house.json"))
        let name = UUID().uuidString + ".jpg"
        backup.house.rooms[0].photo = name
        XCTAssertThrowsError(try repo.restore(backup, expected: repo.revision()))
        backup.photos[name] = Data([0xff, 0xd8, 0xff, 0xd9])
        XCTAssertThrowsError(try repo.restore(backup, expected: repo.revision()))
        backup.photos[name] = try XCTUnwrap(picture().jpegData(compressionQuality: 0.8))
        XCTAssertThrowsError(try repo.restore(backup, expected: repo.revision()))
        XCTAssertThrowsError(try repo.update { $0.settings.minute = 60 })
        XCTAssertEqual(try repo.read(), before)
    }

    func testValidationRejectsOrphansDuplicatesAndOutOfRangeValues() throws {
        let original = House.demo("cleanup", now: Date())
        var bad = original
        bad.chores[0].roomID = UUID()
        XCTAssertThrowsError(try bad.validate())
        bad = original
        bad.chores[0].cycle = .weekly(8)
        XCTAssertThrowsError(try bad.validate())
        bad = original
        bad.rooms.append(original.rooms[0])
        XCTAssertThrowsError(try bad.validate())
        bad = original
        bad.plan?.done.insert(UUID())
        XCTAssertThrowsError(try bad.validate())
        bad = original
        bad.people = (0..<7).map { Person(name: "Person \($0)", emoji: "🐶", color: 1) }
        XCTAssertThrowsError(try bad.validate())
    }

    func testIndependentWritersMergeWidgetAndAppEdits() throws {
        let app = repository()
        let widget = Repository(root: app.root)
        let now = Date()
        let room = Room(name: "Sunroom", template: "living")
        let chore = Chore(roomID: room.id, name: "Dust", icon: "sparkles",
                          cycle: .daily, minutes: 5, lastDone: now.addingTimeInterval(-172800))
        try app.update { $0 = House(rooms: [room], chores: [chore]) }
        try widget.update { _ = $0.finish(chore.id, at: now, personID: nil) }
        try app.update { $0.settings.theme = 3 }
        let stored = try widget.read()
        XCTAssertEqual(stored.logs.count, 1)
        XCTAssertEqual(stored.chores[0].lastDone, now)
        XCTAssertEqual(stored.settings.theme, 3)
    }

    func testCSVQuotesLineBreaksAndNeutralizesFormulas() {
        let room = Room(name: "  =a,\"b\"", template: "living")
        let chore = Chore(roomID: room.id, name: "Dust\nshelf", icon: "sparkles",
                          cycle: .daily, minutes: 3, lastDone: Date())
        let csv = Transfers.csv(House(rooms: [room], chores: [chore]))
        XCTAssertTrue(csv.starts(with: [0xef, 0xbb, 0xbf]))
        let text = String(decoding: csv, as: UTF8.self)
        XCTAssertTrue(text.contains("\"'  =a,\"\"b\"\"\""))
        XCTAssertTrue(text.contains("\"Dust\nshelf\""))
        XCTAssertTrue(text.hasSuffix("\r\n"))
    }
}
