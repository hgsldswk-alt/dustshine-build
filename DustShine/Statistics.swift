import SwiftUI

struct StatsView: View {
    @EnvironmentObject private var store: HouseStore
    @State private var offset = 0
    private var month: Date {
        let start = store.calendar.dateInterval(of: .month, for: store.now)?.start ?? store.now
        return store.calendar.date(byAdding: .month, value: offset, to: start) ?? start
    }
    private var records: [CleanLog] {
        store.house.logs.filter { store.calendar.isDate($0.date, equalTo: month, toGranularity: .month) }
            .sorted { $0.date > $1.date }
    }

    var body: some View {
        let stats = store.house.stats(month: month, now: store.now)
        ScrollView {
            VStack(spacing: 18) {
                HStack {
                    Button { offset -= 1 } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }
                        .accessibilityLabel(L("上个月"))
                    Spacer()
                    Button { offset = 0 } label: {
                        Text(month.formatted(.dateTime.year().month(.wide))).font(.title3.bold()).foregroundStyle(Palette.ink)
                    }.accessibilityHint(L("回到本月"))
                    Spacer()
                    Button { offset += 1 } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
                        .disabled(offset == 0).accessibilityLabel(L("下个月"))
                }
                VStack(spacing: 18) {
                    SummaryNumbers(stats: stats)
                    Divider()
                    Heatmap(month: month, counts: stats.days, calendar: store.calendar, accent: store.accent)
                }.shineCard()
                highlights(stats)
                if !store.house.rooms.isEmpty { byRoom(stats) }
                if store.isPro && !store.house.people.isEmpty { byPerson(stats) }
                if !records.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(L("完成记录")).font(.headline).foregroundStyle(Palette.ink)
                        ForEach(records) { item in
                            Divider()
                            HistoryRow(log: item)
                        }
                    }.shineCard()
                }
            }.padding(.horizontal).padding(.bottom, 20).frame(maxWidth: 730).frame(maxWidth: .infinity)
        }
        .houseBackground().navigationTitle(L("统计"))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { store.panel = store.isPro ? .report(month) : .paywall } label: {
                    Label(L("月报图"), systemImage: "square.and.arrow.up").labelStyle(.titleAndIcon)
                }.accessibilityIdentifier("stats.report")
            }
        }
    }

    private func highlights(_ stats: MonthStats) -> some View {
        VStack(spacing: 13) {
            LabeledContent(L("最常做的家务"), value: stats.mostDone ?? "—")
            Divider()
            LabeledContent(L("最常拖延的家务"), value: stats.mostDelayed ?? "—")
            if store.isPro {
                Divider()
                LabeledContent(L("本月最勤的人"), value: stats.star ?? "—")
            }
        }.foregroundStyle(Palette.ink, Palette.muted).shineCard()
    }

    private func byRoom(_ stats: MonthStats) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L("各房间次数")).font(.headline).foregroundStyle(Palette.ink)
            ForEach(store.house.rooms) { room in
                let count = stats.rooms[room.id] ?? 0
                HStack(spacing: 12) {
                    RoomCover(room: room, dirt: 0, small: true).frame(width: 75, height: 50)
                        .clipShape(RoundedRectangle(cornerRadius: 11))
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(room.title).foregroundStyle(Palette.ink)
                            Spacer()
                            Text(LF("%d 次", count)).font(.subheadline.bold()).foregroundStyle(store.accent)
                        }
                        ProgressView(value: Double(count), total: Double(max(1, stats.rooms.values.max() ?? 0)))
                    }
                }
            }
        }.foregroundStyle(Palette.ink, Palette.muted).shineCard()
    }

    private func byPerson(_ stats: MonthStats) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(L("家人")).font(.headline)
            ForEach(store.house.people) { person in
                LabeledContent(person.emoji + " " + person.name, value: LF("%d 次", stats.people[person.id] ?? 0))
            }
        }.foregroundStyle(Palette.ink, Palette.muted).shineCard()
    }
}

struct SummaryNumbers: View {
    @Environment(\.dynamicTypeSize) private var type
    let stats: MonthStats
    var body: some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 16)) : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        layout {
            cell(stats.total, L("完成次数"))
            cell(stats.minutes, L("打扫分钟"))
            cell(stats.streak, L("连续天数"))
        }
    }
    private func cell(_ value: Int, _ name: String) -> some View {
        VStack(spacing: 4) {
            Text(String(value)).font(.system(.title, design: .rounded).bold()).foregroundStyle(Palette.color(0))
                .lineLimit(1).minimumScaleFactor(0.55).monospacedDigit()
            Text(name).font(.caption).multilineTextAlignment(.center).foregroundStyle(Palette.muted)
        }.frame(maxWidth: .infinity).accessibilityElement(children: .combine)
    }
}

struct Heatmap: View {
    let month: Date
    let counts: [Int:Int]
    let calendar: Calendar
    let accent: Color

    var body: some View {
        let start = calendar.dateInterval(of: .month, for: month)?.start ?? month
        let count = calendar.range(of: .day, in: .month, for: start)?.count ?? 0
        let offset = (calendar.component(.weekday, from: start) - calendar.firstWeekday + 7) % 7
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 6) {
            ForEach(0..<7, id: \.self) { i in
                Text(symbols[(calendar.firstWeekday + i - 1) % 7])
                    .font(.caption.bold()).foregroundStyle(Palette.muted)
                    .lineLimit(1).minimumScaleFactor(0.5)
            }
            ForEach(0..<(count + offset), id: \.self) { i in
                if i < offset { Color.clear.frame(height: 1) }
                else { day(i - offset + 1) }
            }
        }
    }

    private func day(_ number: Int) -> some View {
        let n = counts[number] ?? 0
        let strong = n >= 4
        let background = strong ? Color.mintInk : accent.opacity(n == 0 ? 0.045 : 0.08 + 0.07 * Double(n))
        return Text(String(number))
            .font(.system(.subheadline, design: .rounded).weight(n == 0 ? .regular : .semibold))
            .lineLimit(1).minimumScaleFactor(0.5)
            .foregroundStyle(strong ? Color.white : Palette.ink)
            .frame(maxWidth: .infinity, minHeight: 34)
            .background(background, in: RoundedRectangle(cornerRadius: 9))
            .accessibilityLabel(LF("%d 日，完成 %d 次", number, n))
    }
}
