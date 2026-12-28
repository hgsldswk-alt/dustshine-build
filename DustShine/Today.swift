import SwiftUI

struct TodayView: View {
    @EnvironmentObject private var store: HouseStore
    @Environment(\.dynamicTypeSize) private var type
    @State private var groupByRoom = false
    @State private var budget = 0
    @State private var postponed: Chore?
    @State private var date = Date()
    private var due: [Chore] { store.house.due(at: store.now) }
    private var tasks: [Chore] { budget == 0 ? due : store.house.pick(minutes: budget, at: store.now) }
    private var roomIDs: [UUID] {
        tasks.reduce(into: [UUID]()) { result, item in
            if !result.contains(item.roomID) { result.append(item.roomID) }
        }
    }

    var body: some View {
        List {
            Section {
                picker.listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
            }
            if tasks.isEmpty {
                Section {
                    VStack(spacing: 12) {
                        SleepingDustArt().frame(height: 165).accessibilityHidden(true)
                            .task { await ArtCache.preload(["SleepingDust"]) }
                        Text(due.isEmpty ? L("今天没有要做的") : L("这段时间不够，换个时长试试"))
                            .font(.headline).multilineTextAlignment(.center).foregroundStyle(Palette.ink)
                        if !due.isEmpty { Button(L("显示全部")) { budget = 0 } }
                    }.frame(maxWidth: .infinity).listRowBackground(Color.clear)
                }
            } else if groupByRoom {
                ForEach(roomIDs, id: \.self) { id in
                    Section(store.room(id)?.title ?? "") { rows(tasks.filter { $0.roomID == id }) }
                        .listRowBackground(Palette.card)
                }
            } else {
                Section(L("从最需要打扫的开始")) { rows(tasks) }
                    .listRowBackground(Palette.card)
            }
            let deferred = store.house.chores.filter { ($0.snoozedUntil ?? .distantPast) > store.now }
            if !deferred.isEmpty {
                Section(L("已推迟")) {
                    ForEach(deferred) { item in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(item.title).foregroundStyle(Palette.ink)
                                Text(item.effectiveDue.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption).foregroundStyle(Palette.muted)
                            }
                            Spacer()
                            Button(L("取消推迟")) { snooze(item, until: nil) }.buttonStyle(.borderless)
                        }
                    }
                }.listRowBackground(Palette.card)
            }
        }
        .scrollContentBackground(.hidden).houseBackground()
        .navigationTitle(L("今天"))
        .onAppear { if store.demo == "today" { budget = 20 } }
        .sheet(item: $postponed, onDismiss: {
            store.editingDate = false
            store.resumeDeferredTimer()
        }) { item in
            NavigationStack {
                Form {
                    DatePicker(L("改到"), selection: $date, in: store.now..., displayedComponents: [.date,.hourAndMinute])
                        .listRowBackground(Palette.card)
                }
                .scrollContentBackground(.hidden).houseBackground()
                .navigationTitle(item.title).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(L("取消")) { postponed = nil } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L("保存")) { snooze(item, until: date); postponed = nil }
                    }
                }
            }.presentationDetents([.medium, .large])
        }
    }

    private var picker: some View {
        VStack(alignment: .leading, spacing: 13) {
            Picker(L("查看方式"), selection: $groupByRoom) {
                Text(L("按任务")).tag(false)
                Text(L("按房间")).tag(true)
            }.pickerStyle(.segmented)
            HStack(spacing: 8) {
                ArtImage("Broom").scaledToFit().frame(width: 29, height: 29).accessibilityHidden(true)
                Text(L("我有多少时间？")).font(.headline).foregroundStyle(Palette.ink)
                    .accessibilityIdentifier("today.budget")
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6),
                                     count: type >= .xxLarge ? 2 : 4), spacing: 6) {
                ForEach([0,10,20,30], id: \.self) { value in
                    Button { budget = value } label: {
                        Text(value == 0 ? L("全部") : LF("%d 分钟", value))
                            .font(.subheadline.bold()).multilineTextAlignment(.center)
                            .padding(.horizontal, 4).frame(maxWidth: .infinity, minHeight: 44)
                            .foregroundStyle(budget == value ? Color.white : store.accent)
                            .background(budget == value ? store.fill : store.accent.opacity(0.1), in: Capsule())
                    }.buttonStyle(.plain).accessibilityAddTraits(budget == value ? .isSelected : [])
                }
            }
            if !tasks.isEmpty {
                Button { store.startTimer(tasks) } label: {
                    Label(LF("计时打扫 %d 件 · %d 分钟", tasks.count, tasks.reduce(0) { $0 + $1.minutes }), systemImage: "timer")
                }.buttonStyle(PrimaryButton())
            }
        }.shineCard(14).padding(.vertical, 4)
    }

    private func rows(_ items: [Chore]) -> some View {
        ForEach(items) { item in
            ChoreRow(item: item, showRoom: !groupByRoom)
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button(L("改天")) {
                        guard store.requireWritable([item.roomID]) else { return }
                        date = store.calendar.date(byAdding: .day, value: 1, to: store.now) ?? store.now
                        store.editingDate = true
                        postponed = item
                    }.tint(.orange)
                    Button(L("跳过")) {
                        snooze(item, until: item.cycle.next(after: store.now))
                    }.tint(.gray)
                }
        }
    }

    private func snooze(_ item: Chore, until date: Date?) {
        store.change(in: [item.roomID]) { house in
            if let i = house.chores.firstIndex(where: { $0.id == item.id && $0.roomID == item.roomID && $0.lastDone == item.lastDone }) {
                house.chores[i].snoozedUntil = date
            }
        }
    }
}

struct ChoreRow: View {
    @EnvironmentObject private var store: HouseStore
    @Environment(\.dynamicTypeSize) private var type
    let item: Chore
    var showRoom = false
    @State private var backfill = false
    @State private var when = Date()
    @State private var pending: Date?
    private var dirt: Double { item.dirt(at: store.now) }
    private var color: Color { dirt >= 1.5 ? Palette.warn : (dirt >= 1 ? Palette.amber : store.accent) }
    private var age: String {
        let days = item.ageDays(at: store.now)
        return days > 0 ? LF("上次 %d 天前", days) : L("今天做过")
    }
    private var status: String {
        let late = HouseCalendar.days(from: item.effectiveDue, to: store.now)
        if late > 0 { return LF("逾期 %d 天", late) }
        let left = HouseCalendar.days(from: store.now, to: item.effectiveDue)
        return left > 0 ? LF("还有 %d 天到期", left) : L("今天到期")
    }

    private var details: String {
        var parts = [LF("%d 分钟", item.minutes), item.cycle.title]
        if showRoom, let room = store.room(item.roomID) { parts.insert(room.title, at: 0) }
        if store.isPro, let p = store.person(item.assignee) { parts.append(p.emoji + " " + p.name) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            Button { store.editChore(item) } label: {
                HStack(spacing: 10) {
                    if showRoom, let room = store.room(item.roomID) {
                        RoomCover(room: room, dirt: dirt, small: true)
                            .frame(width: 57, height: 48)
                            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    } else {
                        Image(systemName: item.icon).foregroundStyle(color).frame(width: 34, height: 38)
                            .background(color.opacity(0.11), in: RoundedRectangle(cornerRadius: 12))
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Text(item.title).font(.headline).foregroundStyle(Palette.ink)
                        Text(details).font(.caption).foregroundStyle(Palette.muted)
                        Text(status + " · " + age)
                            .font(.caption.bold()).foregroundStyle(color)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHint(L("编辑任务"))
            HStack(spacing: 6) {
                Button { store.finish([item]) } label: {
                    Text(L("做完了")).font(.caption.bold()).foregroundStyle(.white)
                        .padding(.horizontal, 11).padding(.vertical, 9).background(store.fill, in: Capsule())
                        .frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("chore.done")
                Menu {
                    Button { store.startTimer([item]) } label: { Label(L("打扫计时"), systemImage: "timer") }
                    Button {
                        guard store.requireWritable([item.roomID]) else { return }
                        store.editingDate = true
                        when = store.now
                        backfill = true
                    } label: { Label(L("补记"), systemImage: "clock.arrow.circlepath") }
                    Button { store.editChore(item) } label: { Label(L("编辑任务"), systemImage: "pencil") }
                } label: {
                    Image(systemName: "ellipsis.circle").frame(width: 26, height: 44)
                }.accessibilityLabel(L("更多操作")).buttonStyle(.borderless)
            }
        }.padding(.vertical, 5)
        .sheet(isPresented: $backfill, onDismiss: {
            store.editingDate = false
            if let date = pending { pending = nil; store.finish([item], date: date) }
            store.resumeDeferredTimer()
        }) {
            NavigationStack {
                Form {
                    DatePicker(L("完成时间"), selection: $when, in: ...store.now)
                        .listRowBackground(Palette.card)
                }
                    .scrollContentBackground(.hidden).houseBackground()
                    .navigationTitle(L("补记")).navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button(L("取消")) { backfill = false } }
                        ToolbarItem(placement: .confirmationAction) {
                            Button(L("下一步")) {
                                pending = when
                                backfill = false
                            }
                        }
                    }
            }.presentationDetents([.medium,.large])
        }
    }
}
