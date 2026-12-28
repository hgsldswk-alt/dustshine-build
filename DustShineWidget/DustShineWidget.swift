import AppIntents
import SwiftUI
import UIKit
import WidgetKit

private struct ChoreRow: Identifiable {
    let chore: Chore
    let room: String
    var id: UUID { chore.id }
}

private struct HomeEntry: TimelineEntry {
    let date: Date
    let pro: Bool
    let theme: Int
    let cleanliness: Int
    let count: Int
    let rows: [ChoreRow]
    let next: ChoreRow?
    let room: Room?
    let worst: Chore?
    var thumbnail: UIImage?

    init(_ house: House, at date: Date, pro: Bool) {
        func row(_ chore: Chore) -> ChoreRow {
            let name = house.rooms.first { $0.id == chore.roomID }?.title ?? ""
            return ChoreRow(chore: chore, room: name)
        }

        self.date = date
        self.pro = pro
        theme = house.settings.theme
        cleanliness = house.cleanliness(at: date)
        let due = house.due(at: date)
        count = due.count
        rows = due.prefix(3).map(row)
        let candidate = due.first ?? house.chores.filter {
            ($0.snoozedUntil ?? .distantPast) <= date &&
            !Calendar.current.isDate($0.lastDone, inSameDayAs: date)
        }.min { $0.effectiveDue < $1.effectiveDue }
        next = candidate.map(row)
        let dirtiest = house.chores.max { $0.dirt(at: date) < $1.dirt(at: date) }
        worst = dirtiest
        room = house.rooms.first { $0.id == dirtiest?.roomID } ?? house.rooms.first
    }
}

private struct HomeProvider: TimelineProvider {
    private func makeEntry(in context: Context) -> (House, Date, Bool) -> HomeEntry {
        var photos: [String: UIImage] = [:]
        let family = context.family
        return { house, date, pro in
            var entry = HomeEntry(house, at: date, pro: pro)
            guard family == .systemSmall, let room = entry.room else { return entry }
            if let name = room.photo {
                if photos[name] == nil, let image = Storage.photo(name, thumbnail: true) {
                    photos[name] = image.preparingForDisplay() ?? image
                }
                entry.thumbnail = photos[name]
            }
            let assets = RoomAssets(room.template, compact: true)
            ArtCache.prepare(assets.names(for: entry.thumbnail))
            return entry
        }
    }

    func placeholder(in context: Context) -> HomeEntry {
        let now = Date()
        return makeEntry(in: context)(House.demo("home", now: now), now, true)
    }

    func getSnapshot(in context: Context, completion: @escaping (HomeEntry) -> Void) {
        if context.isPreview {
            completion(placeholder(in: context))
        } else {
            let house = (try? Storage.load()) ?? House()
            completion(makeEntry(in: context)(house, Date(), Access.isPro))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<HomeEntry>) -> Void) {
        let now = Date()
        let house = (try? Storage.load()) ?? House()
        let refresh = now.addingTimeInterval(3600)
        let midnight = house.calendar.dateInterval(of: .day, for: now)?.end ?? refresh
        let due = house.chores.map(\.effectiveDue).filter { $0 > now && $0 < refresh }
        let changes = Set([now, midnight] + due).filter { $0 < refresh }.sorted()
        let pro = Access.isPro
        let entry = makeEntry(in: context)
        let entries = changes.prefix(12).map { entry(house, $0, pro) }
        let reload = changes.count > 12 ? changes[12] : refresh
        completion(Timeline(entries: entries, policy: .after(reload)))
    }
}

private struct HomeWidgetView: View {
    let entry: HomeEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.showsWidgetContainerBackground) private var hasBackground
    @Environment(\.widgetRenderingMode) private var mode

    private var locked: Bool { family != .systemSmall && !entry.pro }
    private var onPaper: Bool {
        hasBackground && mode == .fullColor && (family == .systemSmall || family == .systemMedium)
    }
    private var accent: Color { onPaper ? Palette.color(entry.theme) : .primary }
    private var ink: Color { onPaper ? Palette.ink : .primary }
    private var muted: Color { onPaper ? Palette.muted : .secondary }

    private func broom(_ edge: CGFloat) -> some View {
        ArtImage("BroomSmall").scaledToFit().frame(width: edge, height: edge)
            .accessibilityHidden(true)
    }

    private var destination: URL? {
        if locked { return URL(string: "dustshine://unlock") }
        if entry.room == nil { return URL(string: "dustshine://home") }
        if family == .systemSmall, let room = entry.room {
            return URL(string: "dustshine://room/" + room.id.uuidString)
        }
        return URL(string: "dustshine://today")
    }

    var body: some View {
        Group {
            if locked {
                VStack(spacing: 3) {
                    HStack(spacing: 4) {
                        broom(17)
                        Image(systemName: "lock.fill").font(.caption)
                    }.foregroundStyle(accent)
                    Text(L("高级版")).font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.65)
                }
            } else {
                content
            }
        }
        .foregroundStyle(ink)
        .widgetURL(destination)
        .containerBackground(for: .widget) {
            if family == .systemSmall || family == .systemMedium {
                LinearGradient(colors: [Palette.card, Palette.paper],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            } else {
                Color.clear
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch family {
        case .systemSmall:
            if let room = entry.room { small(room) } else { empty }
        case .systemMedium:
            if entry.rows.isEmpty { empty } else { checklist }
        case .accessoryCircular:
            Gauge(value: Double(entry.cleanliness) / 100) {
                broom(13)
            } currentValueLabel: {
                Text(verbatim: "\(entry.cleanliness)%").minimumScaleFactor(0.55)
            }
            .gaugeStyle(.accessoryCircular)
            .accessibilityLabel(L("整屋清洁度"))
            .accessibilityValue("\(entry.cleanliness)%")
        case .accessoryRectangular:
            if let row = entry.next {
                HStack(spacing: 4) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            broom(13)
                            Text(row.room).font(.caption)
                        }
                        Text(row.chore.title).font(.headline)
                    }
                    .lineLimit(1).minimumScaleFactor(0.7).privacySensitive()
                    Spacer(minLength: 1)
                    check(row)
                }
            } else { empty }
        default:
            empty
        }
    }

    private var empty: some View {
        VStack(spacing: 4) {
            broom(family == .accessoryRectangular ? 16 : 24)
            Text(entry.room == nil ? L("添加房间") : L("今天没有要做的"))
                .font(.subheadline.bold()).multilineTextAlignment(.center)
                .lineLimit(2).minimumScaleFactor(0.7)
        }
    }

    private func small(_ room: Room) -> some View {
        VStack(spacing: 5) {
            RoomArt(template: room.template, photo: entry.thumbnail,
                    dirt: entry.worst?.dirt(at: entry.date) ?? 0, compact: true)
                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                .layoutPriority(-1)
            VStack(spacing: 1) {
                Text(room.title).font(.headline).foregroundStyle(ink)
                if let task = entry.worst {
                    let days = task.ageDays(at: entry.date)
                    Text(days == 0 ? L("今天打扫过") : LF("上次打扫在 %d 天前", days))
                        .font(.caption.weight(.medium)).foregroundStyle(muted)
                }
            }
            .lineLimit(1).minimumScaleFactor(0.68)
            .padding(.horizontal, 3).padding(.bottom, 3)
        }
        .padding(7).privacySensitive()
    }

    private var checklist: some View {
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                broom(19)
                Text(L("今天三件")).foregroundStyle(accent).widgetAccentable()
                Spacer(minLength: 0)
                Text(LF("今天该做 %d 件", entry.count)).foregroundStyle(ink)
            }
            .font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.72)
            .padding(.bottom, 3)
            ForEach(entry.rows) { row in
                HStack(spacing: 7) {
                    Image(systemName: row.chore.icon)
                        .foregroundStyle(accent).frame(width: 19)
                    Text(row.chore.title).font(.subheadline.weight(.semibold)).layoutPriority(1)
                    Spacer(minLength: 0)
                    Text(row.room).font(.caption).foregroundStyle(muted)
                    check(row)
                }
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxHeight: 38).privacySensitive()
            }
        }
        .padding(.horizontal, 15).padding(.vertical, 5)
    }

    private func check(_ row: ChoreRow) -> some View {
        Button(intent: CompleteChore(chore: row.chore)) {
            Image(systemName: "checkmark.circle.fill").font(.title2)
                .foregroundStyle(family == .systemMedium ? accent : Color.primary)
                .frame(width: 36, height: 36).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L("做完了") + " · " + row.room + " · " + row.chore.title)
    }
}

private struct DustiestRoom: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "DustiestRoom", provider: HomeProvider()) { HomeWidgetView(entry: $0) }
            .configurationDisplayName(Text(L("最脏的房间")))
            .description(Text(L("看看哪个房间最需要打扫。")))
            .supportedFamilies([.systemSmall])
            .contentMarginsDisabled()
    }
}

private struct TopThree: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "TopThree", provider: HomeProvider()) { HomeWidgetView(entry: $0) }
            .configurationDisplayName(Text(L("今天三件")))
            .description(Text(L("按脏度排列，轻点对勾记完成。")))
            .supportedFamilies([.systemMedium])
            .contentMarginsDisabled()
    }
}

private struct CleanGauge: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "CleanGauge", provider: HomeProvider()) { HomeWidgetView(entry: $0) }
            .configurationDisplayName(Text(L("整屋清洁度")))
            .description(Text(L("在锁屏上查看全屋清洁度。")))
            .supportedFamilies([.accessoryCircular])
    }
}

private struct NextChore: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "NextChore", provider: HomeProvider()) { HomeWidgetView(entry: $0) }
            .configurationDisplayName(Text(L("下一件家务")))
            .description(Text(L("从锁屏直接记录完成。")))
            .supportedFamilies([.accessoryRectangular])
    }
}

@main
struct DustShineWidget: WidgetBundle {
    init() {
        ArtCache.prepare(["BroomSmall"])
    }

    var body: some Widget {
        DustiestRoom()
        TopThree()
        CleanGauge()
        NextChore()
        CleaningActivity()
    }
}
