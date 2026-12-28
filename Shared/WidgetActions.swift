import ActivityKit
import AppIntents
import Foundation
import WidgetKit

struct CleaningAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        let deadline: Date?
        let seconds: Int
        let total: Int
    }

    let sessionID: UUID
    let title: String
}

struct CompleteChore: AppIntent {
    static var title: LocalizedStringResource = "记录家务完成"
    static var openAppWhenRun = false
    static var isDiscoverable: Bool { false }

    @Parameter(title: "家务编号") var identifier: String
    @Parameter(title: "家务状态") var version: String

    init() {}

    init(chore: Chore) {
        identifier = chore.id.uuidString
        version = Self.token(chore)
    }

    static func token(_ chore: Chore) -> String {
        [chore.lastDone, chore.effectiveDue]
            .map { String(Int64(($0.timeIntervalSince1970 * 1000).rounded())) }
            .joined(separator: "/")
    }

    @discardableResult
    static func record(_ id: UUID, version: String, in house: inout House, at now: Date) -> Bool {
        guard let chore = house.chores.first(where: { $0.id == id }),
              token(chore) == version,
              chore.lastDone < now, (chore.snoozedUntil ?? .distantPast) <= now else { return false }
        let personID = house.lastPersonID ?? chore.assignee
        return house.finish(id, at: now, personID: personID) != nil
    }

    func perform() async throws -> some IntentResult {
        defer { WidgetCenter.shared.reloadAllTimelines() }
        guard Access.isPro, let id = UUID(uuidString: identifier) else { return .result() }
        let now = Date()
        let saved = try Storage.update { house in
            _ = Self.record(id, version: version, in: &house, at: now)
        }
        await Reminders.schedule(saved)
        return .result()
    }
}
