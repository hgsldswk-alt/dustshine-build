import Darwin
import Foundation
import ImageIO
import UIKit

enum StorageFailure: LocalizedError {
    case container, unavailable, invalid, photo
    case roomPhoto(String), changed, tooLarge

    var errorDescription: String? {
        switch self {
        case .container: return L("无法打开共享目录，请检查应用组配置。")
        case .unavailable: return L("无法读取数据，请稍后再试或恢复备份。")
        case .invalid: return L("文件不完整或版本不兼容。原有数据未改动。")
        case .photo: return L("无法读取房间照片。")
        case .roomPhoto(let title): return LF("“%@”的照片缺失或损坏，请更换照片后重试。", title)
        case .changed: return L("小屋数据已更新，请重新确认恢复。")
        case .tooLarge: return L("备份过大。文件最多 64 MB，照片合计最多 36 MB，单张最多 4 MB。")
        }
    }
}

private enum PhotoFile {
    static func valid(_ name: String) -> Bool {
        guard name.hasSuffix(".jpg"), let id = UUID(uuidString: String(name.dropLast(4))) else { return false }
        return name == id.uuidString + ".jpg"
    }

    static func jpeg(_ image: UIImage, edge: CGFloat) throws -> Data {
        let pixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        guard pixels.width > 0, pixels.height > 0,
              pixels.width.isFinite, pixels.height.isFinite else { throw StorageFailure.photo }
        let ratio = min(1, edge / max(pixels.width, pixels.height))
        let size = CGSize(width: max(1, (pixels.width * ratio).rounded()),
                          height: max(1, (pixels.height * ratio).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.jpegData(withCompressionQuality: 0.85) { context in
            let bounds = CGRect(origin: .zero, size: size)
            context.cgContext.setFillColor(UIColor.white.cgColor)
            context.cgContext.fill(bounds)
            image.draw(in: bounds)
        }
    }

    static func check(_ bytes: Data) throws {
        guard bytes.starts(with: [0xff, 0xd8]), bytes.suffix(2).elementsEqual([0xff, 0xd9]),
              let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              CGImageSourceGetCount(source) == 1,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int,
              let height = info[kCGImagePropertyPixelHeight] as? Int,
              (1...1200).contains(width), (1...1200).contains(height),
              CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) != nil,
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else { throw StorageFailure.photo }
    }
}

extension House {
    var photoNames: Set<String> { Set(rooms.compactMap(\.photo)) }

    func photoFailure(_ name: String) -> StorageFailure {
        guard let room = rooms.first(where: { $0.photo == name }) else { return .photo }
        return .roomPhoto(room.title)
    }

    func validatePhoto(_ bytes: Data, named name: String) throws {
        do { try autoreleasepool { try PhotoFile.check(bytes) } }
        catch { throw photoFailure(name) }
    }

    func validate() throws {
        let roomIDs = Set(rooms.map(\.id))
        let choreIDs = Set(chores.map(\.id))
        let peopleIDs = Set(people.map(\.id))
        let templates = Set(RoomTemplate.all.map(\.id))
        func validName(_ name: String) -> Bool {
            !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && name.count <= 200
        }
        func validDate(_ date: Date?) -> Bool {
            guard let date else { return true }
            return date >= .distantPast && date <= .distantFuture
        }
        guard version == 1, roomIDs.count == rooms.count, choreIDs.count == chores.count,
              people.count <= 6, peopleIDs.count == people.count,
              lastPersonID.map({ peopleIDs.contains($0) }) ?? true,
              Set(logs.map(\.id)).count == logs.count, (0...5).contains(settings.theme),
              (0...23).contains(settings.hour), (0...59).contains(settings.minute) else {
            throw StorageFailure.invalid
        }
        for room in rooms {
            guard validName(room.name), templates.contains(room.template), (0...4).contains(room.decoration),
                  room.photo.map(PhotoFile.valid) ?? true else { throw StorageFailure.invalid }
        }
        for person in people {
            guard validName(person.name), !person.emoji.isEmpty, person.emoji.count <= 16,
                  (0...5).contains(person.color) else { throw StorageFailure.invalid }
        }
        for chore in chores {
            guard roomIDs.contains(chore.roomID), validName(chore.name), validName(chore.icon),
                  chore.cycle.valid, (1...240).contains(chore.minutes),
                  validDate(chore.lastDone), validDate(chore.snoozedUntil),
                  chore.assignee.map({ peopleIDs.contains($0) }) ?? true else { throw StorageFailure.invalid }
        }
        for log in logs {
            guard validName(log.roomName), validName(log.choreName), log.personName.map(validName) ?? true,
                  validDate(log.date), validDate(log.previous), validDate(log.previousSnooze),
                  log.previous <= log.date, log.cycle.valid, (0...10_000_000).contains(log.dirt),
                  (1...240).contains(log.minutes) else { throw StorageFailure.invalid }
        }
        if let plan {
            let planned = Set(plan.days.joined())
            guard validDate(plan.start), [3, 7, 14].contains(plan.days.count), planned.count == plan.total,
                  planned.isSubset(of: choreIDs), plan.done.isSubset(of: planned) else { throw StorageFailure.invalid }
        }
    }
}

struct Backup {
    var house: House
    var photos: [String: Data]

    func validate() throws {
        try house.validate()
        guard Set(photos.keys) == house.photoNames else { throw StorageFailure.photo }
        for (name, bytes) in photos { try house.validatePhoto(bytes, named: name) }
    }
}

struct Repository {
    let root: URL
    private let commit: (Data, URL) throws -> Void

    init(root: URL, commit: @escaping (Data, URL) throws -> Void = { data, url in
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }) {
        self.root = root
        self.commit = commit
    }

    private var file: URL { root.appendingPathComponent("house.json") }
    private var photos: URL { root.appendingPathComponent("Photos", isDirectory: true) }
    private var thumbnails: URL { root.appendingPathComponent("Thumbnails", isDirectory: true) }
    private var backups: URL { root.appendingPathComponent("Backups", isDirectory: true) }
    private var candidates: URL { root.appendingPathComponent("unused.json") }

    private func withLock<T>(preparePhotos: Bool = true, _ action: () throws -> T) throws -> T {
        for url in (preparePhotos ? [root, photos, thumbnails, backups] : [root, backups]) {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        }
        let path = root.appendingPathComponent("house.lock").path
        let fd = open(path, O_CREAT | O_RDWR, mode_t(S_IRUSR | S_IWUSR))
        guard fd >= 0 else { throw StorageFailure.unavailable }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw StorageFailure.unavailable }
        defer { flock(fd, LOCK_UN) }
        return try action()
    }

    private func decode(_ url: URL) throws -> House {
        let house = try JSONDecoder().decode(House.self, from: Data(contentsOf: url))
        try house.validate()
        return house
    }

    private func current() throws -> House {
        do { return try decode(file) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return House() }
    }

    private func write(_ house: House) throws {
        try house.validate()
        try commit(JSONEncoder().encode(house), file)
    }

    struct Revision: Equatable {
        fileprivate let bytes: Data?
    }

    private func currentRevision() throws -> Revision {
        do { return Revision(bytes: try Data(contentsOf: file, options: .alwaysMapped)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return Revision(bytes: nil)
        }
    }

    func revision() throws -> Revision { try withLock { try currentRevision() } }

    func read() throws -> House { try withLock { try current() } }

    @discardableResult
    func update(_ body: (inout House) -> Void) throws -> House {
        try update(photo: nil) { house, _ in body(&house) }
    }

    @discardableResult
    func update(photo image: UIImage?, _ body: (inout House, String?) -> Void) throws -> House {
        let pair = try image.map { try Self.photoPair($0) }
        return try withLock {
            let original = try current()
            let added = try pair.map { try store($0.full, thumbnail: $0.small) }
            var retained = false
            defer { if let added, !retained { removePair(added) } }
            var house = original
            body(&house, added)
            guard original != house else { return house }
            for name in house.photoNames.subtracting(original.photoNames) {
                guard PhotoFile.valid(name),
                      FileManager.default.fileExists(atPath: photos.appendingPathComponent(name).path),
                      FileManager.default.fileExists(atPath: thumbnails.appendingPathComponent(name).path) else {
                    throw StorageFailure.photo
                }
            }
            try write(house)
            if let added { retained = house.photoNames.contains(added) }
            return house
        }
    }

    private func removePair(_ name: String) {
        try? FileManager.default.removeItem(at: photos.appendingPathComponent(name))
        try? FileManager.default.removeItem(at: thumbnails.appendingPathComponent(name))
    }

    private func store(_ bytes: Data, thumbnail: Data) throws -> String {
        let name = UUID().uuidString + ".jpg"
        let path = photos.appendingPathComponent(name)
        let options: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        try bytes.write(to: path, options: options)
        do {
            try thumbnail.write(to: thumbnails.appendingPathComponent(name), options: options)
        } catch {
            try? FileManager.default.removeItem(at: path)
            throw error
        }
        return name
    }

    private static func photoPair(_ image: UIImage) throws -> (full: Data, small: Data) {
        (try PhotoFile.jpeg(image, edge: 1200), try PhotoFile.jpeg(image, edge: 400))
    }

    func savePhoto(_ image: UIImage) throws -> String {
        let pair = try Self.photoPair(image)
        return try withLock { try store(pair.full, thumbnail: pair.small) }
    }

    func photo(_ name: String?, thumbnail: Bool = false) -> UIImage? {
        guard let name, PhotoFile.valid(name) else { return nil }
        return UIImage(contentsOfFile: (thumbnail ? thumbnails : photos).appendingPathComponent(name).path)
    }

    private func names() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: backups.path)
            .filter { $0.range(of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}\.json$"#, options: .regularExpression) != nil }
            .sorted(by: >)
    }

    func snapshotNames() throws -> [String] { try withLock(preparePhotos: false) { try names() } }

    func refreshSnapshots(now: Date = Date()) throws -> (names: [String], creationError: String?) {
        var warning: String?
        do { try snapshot(now: now) }
        catch StorageFailure.roomPhoto(let title) { warning = StorageFailure.roomPhoto(title).localizedDescription }
        catch { warning = L("自动备份失败，请检查存储空间。") }
        return (try snapshotNames(), warning)
    }

    private func photoBytes(_ name: String, in house: House) throws -> Data {
        let url = photos.appendingPathComponent(name)
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
            guard let size, size > 0 else { throw StorageFailure.photo }
            guard size <= Transfers.maxPhotoBytes else { throw StorageFailure.tooLarge }
            return try Data(contentsOf: url, options: .alwaysMapped)
        } catch StorageFailure.tooLarge { throw StorageFailure.tooLarge }
        catch { throw house.photoFailure(name) }
    }

    func snapshot(now: Date = Date()) throws {
        try withLock {
            guard FileManager.default.fileExists(atPath: file.path) else { return }
            let parts = HouseCalendar.current.dateComponents([.year, .month, .day], from: now)
            let name = String(format: "%04d-%02d-%02d.json", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
            let destination = backups.appendingPathComponent(name)
            guard !FileManager.default.fileExists(atPath: destination.path) else { return }
            let house = try current()
            var live = house.photoNames
            for filename in live {
                try house.validatePhoto(photoBytes(filename, in: house), named: filename)
            }
            try JSONEncoder().encode(house).write(to: destination, options: .atomic)
            let saved = try names()
            for old in saved.dropFirst(7) { try FileManager.default.removeItem(at: backups.appendingPathComponent(old)) }
            let files = try FileManager.default.contentsOfDirectory(atPath: photos.path).filter(PhotoFile.valid)
            guard files.contains(where: { !live.contains($0) }) else { return }
            for item in saved.prefix(7) {
                live.formUnion(try decode(backups.appendingPathComponent(item)).photoNames)
            }
            let previous = (try? JSONDecoder().decode(Set<String>.self, from: Data(contentsOf: candidates))) ?? []
            let unused = Set(files).subtracting(live)
            for stale in unused.intersection(previous) {
                removePair(stale)
            }
            try JSONEncoder().encode(unused).write(to: candidates, options: .atomic)
        }
    }

    func export(snapshot name: String? = nil) throws -> Backup {
        try withLock {
            let house: House
            if let name {
                guard try names().contains(name) else { throw StorageFailure.invalid }
                house = try decode(backups.appendingPathComponent(name))
            } else {
                house = try current()
            }
            var data: [String: Data] = [:]
            var total = 0
            for filename in house.photoNames {
                let bytes = try photoBytes(filename, in: house)
                total += bytes.count
                if name == nil, total > Transfers.maxPhotosBytes { throw StorageFailure.tooLarge }
                data[filename] = bytes
            }
            let backup = Backup(house: house, photos: data)
            try backup.validate()
            return backup
        }
    }

    @discardableResult
    func restore(_ backup: Backup, expected: Revision) throws -> House {
        try backup.validate()
        return try withLock {
            guard try currentRevision() == expected else { throw StorageFailure.changed }
            var house = backup.house
            var replacements: [String: String] = [:]
            var committed = false
            defer { if !committed { replacements.values.forEach(removePair) } }
            for (name, bytes) in backup.photos {
                let existing = try? photoBytes(name, in: house)
                if existing == bytes && photo(name, thumbnail: true) != nil { continue }
                replacements[name] = try autoreleasepool {
                    guard let image = UIImage(data: bytes) else { throw StorageFailure.photo }
                    return try store(bytes, thumbnail: PhotoFile.jpeg(image, edge: 400))
                }
            }
            for i in house.rooms.indices {
                if let old = house.rooms[i].photo, let new = replacements[old] { house.rooms[i].photo = new }
            }
            try write(house)
            committed = true
            return house
        }
    }
}

enum Storage {
    static let group = "group.com.hgsldswk.dustshine"

    private static func shared() throws -> Repository {
        guard let root = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
        else { throw StorageFailure.container }
        return Repository(root: root.appendingPathComponent("DustShine", isDirectory: true))
    }

    static func load() throws -> House { try shared().read() }

    @discardableResult
    static func update(_ body: (inout House) -> Void) throws -> House {
        try update(photo: nil) { house, _ in body(&house) }
    }

    @discardableResult
    static func update(photo image: UIImage?, _ body: (inout House, String?) -> Void) throws -> House {
        let repo = try shared()
        let house = try repo.update(photo: image, body)
        try? repo.snapshot()
        return house
    }

    static func photo(_ name: String?, thumbnail: Bool = false) -> UIImage? {
        guard let name, let repo = try? shared() else { return nil }
        return repo.photo(name, thumbnail: thumbnail)
    }

    static func snapshot(now: Date = Date()) throws { try shared().snapshot(now: now) }
    static func refreshSnapshots() throws -> (names: [String], creationError: String?) {
        try shared().refreshSnapshots()
    }
    static func export(snapshot name: String? = nil) throws -> Backup { try shared().export(snapshot: name) }
    static func revision() throws -> Repository.Revision { try shared().revision() }
    static func restore(_ backup: Backup, expected: Repository.Revision) throws -> House {
        try shared().restore(backup, expected: expected)
    }
}
