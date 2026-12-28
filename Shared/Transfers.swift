import Foundation

enum Transfers {
    static let maxFileBytes = 64_000_000
    static let maxPhotosBytes = 36_000_000
    static let maxPhotoBytes = 4_000_000

    private static let start = Data("{\"house\":".utf8)
    private static let divider = Data(",\n\"photos\":{\n".utf8)
    private static let end = Data("\n}}".utf8)
    private static func key(_ name: String, first: Bool) -> Data {
        Data(((first ? "" : ",\n") + "\"\(name)\":\"").utf8)
    }

    private static func addPhoto(_ size: Int, to total: inout Int) throws {
        guard size <= maxPhotoBytes, size <= maxPhotosBytes - total else { throw StorageFailure.tooLarge }
        total += size
    }

    static func encode(_ backup: Backup) throws -> Data {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data().write(to: url, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: url) }
        let output = try FileHandle(forWritingTo: url)
        defer { try? output.close() }
        var written = 0
        func append(_ data: Data) throws {
            guard data.count <= maxFileBytes - written else { throw StorageFailure.tooLarge }
            try output.write(contentsOf: data)
            written += data.count
        }
        try append(start)
        try append(JSONEncoder().encode(backup.house))
        try append(divider)
        var total = 0
        for (index, name) in backup.photos.keys.sorted().enumerated() {
            guard let bytes = backup.photos[name] else { throw StorageFailure.invalid }
            try addPhoto(bytes.count, to: &total)
            try append(key(name, first: index == 0))
            try autoreleasepool { try append(bytes.base64EncodedData()) }
            try append(Data([0x22]))
        }
        try append(end)
        try output.synchronize()
        return try Data(contentsOf: url, options: .alwaysMapped)
    }

    static func read(_ url: URL) throws -> Backup {
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard info.isRegularFile == true, let size = info.fileSize else { throw StorageFailure.invalid }
        guard size <= maxFileBytes else { throw StorageFailure.tooLarge }
        let bytes = try Data(contentsOf: url, options: .alwaysMapped)
        guard bytes.count <= maxFileBytes else { throw StorageFailure.tooLarge }
        guard bytes.starts(with: start), let boundary = bytes.range(of: divider),
              boundary.lowerBound > start.count else { throw StorageFailure.invalid }
        let house = try JSONDecoder().decode(House.self, from: bytes[start.count..<boundary.lowerBound])
        try house.validate()

        var cursor = boundary.upperBound
        var total = 0
        var fields: [(String, Range<Int>)] = []
        for name in house.photoNames.sorted() {
            let prefix = key(name, first: fields.isEmpty)
            guard bytes[cursor...].starts(with: prefix) else { throw StorageFailure.invalid }
            cursor += prefix.count
            guard let stop = bytes.range(of: Data([0x22]), in: cursor..<bytes.endIndex)?.lowerBound else {
                throw StorageFailure.invalid
            }
            let field = cursor..<stop
            guard !field.isEmpty, field.count.isMultiple(of: 4) else { throw StorageFailure.invalid }
            let padding = bytes[stop - 1] == 0x3d ? (bytes[stop - 2] == 0x3d ? 2 : 1) : 0
            try addPhoto(field.count / 4 * 3 - padding, to: &total)
            fields.append((name, field))
            cursor = stop + 1
        }
        guard bytes[cursor...].elementsEqual(end) else { throw StorageFailure.invalid }
        var photos: [String: Data] = [:]
        for (name, field) in fields {
            photos[name] = try autoreleasepool {
                guard let decoded = Data(base64Encoded: bytes[field]) else { throw house.photoFailure(name) }
                return decoded
            }
        }
        let backup = Backup(house: house, photos: photos)
        try backup.validate()
        return backup
    }

    static func csv(_ data: House) -> Data {
        func row(_ fields: [String]) -> String {
            fields.map { value in
                let first = value.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1)
                let formula = ["=", "+", "-", "@"].contains(String(first))
                    || ["\t", "\r", "\n"].contains(String(value.prefix(1)))
                let safe = (formula ? "'" : "") + value.replacingOccurrences(of: "\"", with: "\"\"")
                return "\"" + safe + "\""
            }.joined(separator: ",")
        }
        let format = ISO8601DateFormatter()
        format.timeZone = .current
        var lines = [row([L("完成时间"), L("房间"), L("家务"), L("打扫人"), L("预计分钟"),
                          L("周期"), L("间隔天数"), L("脏度百分比")])]
        var seen: Set<UUID> = []
        for log in data.logs.sorted(by: { $0.date < $1.date }) {
            seen.insert(log.choreID)
            let days = HouseCalendar.days(from: log.previous, to: log.date)
            lines.append(row([format.string(from: log.date), log.roomTitle, log.choreTitle, log.personName ?? "",
                              String(log.minutes), log.cycle.title, String(days), String(Int((log.dirt * 100).rounded()))]))
        }
        for chore in data.chores where !seen.contains(chore.id) {
            let room = data.rooms.first { $0.id == chore.roomID }?.title ?? ""
            lines.append(row(["", room, chore.title, "", String(chore.minutes), chore.cycle.title, "", ""]))
        }
        return Data(("\u{FEFF}" + lines.joined(separator: "\r\n") + "\r\n").utf8)
    }
}
