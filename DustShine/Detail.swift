import SwiftUI

struct RoomDetail: View {
    @EnvironmentObject private var store: HouseStore
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    private var tasks: [Chore] {
        store.house.chores.filter { $0.roomID == id }.sorted { $0.dirt(at: store.now) > $1.dirt(at: store.now) }
    }
    private var available: [Preset] {
        let existing = Set(tasks.map(\.name))
        let template = RoomTemplate.all.first { $0.id == store.room(id)?.template }
        return template?.presets.filter { !existing.contains($0.name) } ?? []
    }
    private var history: [CleanLog] {
        store.house.logs.filter { $0.roomID == id }.sorted { $0.date > $1.date }
    }

    var body: some View {
        List {
            if let room = store.room(id) {
                Section {
                    RoomCover(room: room, dirt: tasks.first?.dirt(at: store.now) ?? 0)
                        .aspectRatio(1.74, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .listRowInsets(EdgeInsets(top: 7, leading: 7, bottom: 3, trailing: 7))
                        .listRowSeparator(.hidden)
                    HStack {
                        Button { store.editRoom(room) } label: {
                            Label(L("照片与装扮"), systemImage: "photo")
                        }
                        Spacer()
                        if let next = tasks.first {
                            Button {
                                let item = Comparison(room: room, task: next.title,
                                                      days: next.ageDays(at: store.now), dirt: next.dirt(at: store.now))
                                store.panel = .share(item)
                            } label: { Label(L("分享对比"), systemImage: "square.and.arrow.up") }
                        }
                    }.font(.subheadline.bold()).buttonStyle(.borderless)
                }.listRowBackground(Palette.card)
                Section {
                    ForEach(tasks) { item in ChoreRow(item: item) }
                    if store.house.isReadOnly(id, pro: store.isPro) {
                        Label(L("免费版从第 4 间起只读，可查看和导出。"), systemImage: "lock.fill")
                            .font(.footnote).foregroundStyle(Palette.muted)
                        Button { store.panel = .paywall } label: { Label(L("添加任务"), systemImage: "plus.circle") }
                    } else { addMenu }
                } header: { Text(L("家务清单")).foregroundStyle(Palette.muted) }
                    .listRowBackground(Palette.card)
                if !tasks.isEmpty {
                    Button { store.startTimer(tasks) } label: {
                        Label(L("整间计时打扫"), systemImage: "timer")
                    }.buttonStyle(PrimaryButton())
                        .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                }
                if !history.isEmpty {
                    Section(L("完成记录")) {
                        ForEach(history.prefix(12)) { item in HistoryRow(log: item) }
                    }.listRowBackground(Palette.card)
                }
            }
        }
        .scrollContentBackground(.hidden).houseBackground()
        .navigationTitle(store.room(id)?.title ?? "").navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(L("编辑")) { if let room = store.room(id) { store.editRoom(room) } }
            }
        }
        .onChange(of: store.room(id) == nil) { _, deleted in if deleted { dismiss() } }
    }

    private var addMenu: some View {
        Menu {
            Button {
                let item = Chore(roomID: id, name: "", icon: "sparkles", cycle: .days(7), minutes: 5, lastDone: store.now)
                store.editChore(item, creating: true)
            } label: { Label(L("自建任务"), systemImage: "pencil") }
            ForEach(available) { preset in
                Button { store.editChore(preset.chore(roomID: id, lastDone: store.now), creating: true) } label: {
                    Label(preset.title, systemImage: preset.icon)
                }
            }
        } label: { Label(L("添加任务"), systemImage: "plus.circle") }
    }
}

struct HistoryRow: View {
    @EnvironmentObject private var store: HouseStore
    let log: CleanLog

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(log.choreTitle).font(.subheadline.bold()).foregroundStyle(Palette.ink)
                Text([log.roomTitle, log.date.formatted(date: .abbreviated, time: .shortened),
                      store.isPro ? log.personName : nil].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(Palette.muted)
            }
            Spacer()
            if let data = store.comparison(log) {
                Button { store.panel = .share(data) } label: {
                    Image(systemName: "square.and.arrow.up")
                }.accessibilityLabel(L("分享对比"))
            }
            Button(L("撤销")) { store.undo([log]) }.font(.subheadline)
        }.buttonStyle(.borderless).padding(.vertical, 4)
    }
}

struct CleanupView: View {
    @EnvironmentObject private var store: HouseStore
    @State private var days = 7
    @State private var replace = false
    @State private var ending = false
    @State private var reversing: CleanLog?

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 15) {
                    HStack(spacing: 12) {
                        ArtImage("Broom").scaledToFit().frame(width: 38, height: 38).accessibilityHidden(true)
                        if let plan = store.house.plan {
                            Text(LF("已完成 %d / %d 件", plan.done.count, plan.total))
                                .font(.title2.bold()).foregroundStyle(Palette.ink)
                        } else {
                            Text(L("按预计时长把所有家务分到每天，先做最脏的。"))
                                .foregroundStyle(Palette.ink)
                        }
                    }
                    if let plan = store.house.plan {
                        ProgressView(value: plan.progress).scaleEffect(x: 1, y: 2)
                    }
                    Picker(L("计划天数"), selection: $days) {
                        ForEach([3,7,14], id: \.self) { d in Text(LF("%d 天", d)).tag(d) }
                    }.pickerStyle(.segmented)
                    Button {
                        if store.house.plan == nil { start() } else { replace = true }
                    } label: {
                        Label(store.house.plan == nil ? L("生成计划") : L("重新安排"), systemImage: "calendar.badge.plus")
                    }.buttonStyle(PrimaryButton()).disabled(store.house.chores.isEmpty)
                        .accessibilityIdentifier("cleanup.plan")
                    if store.house.chores.isEmpty { Text(L("请先添加房间和任务")).font(.footnote) }
                }.padding(.vertical, 8)
            }.listRowBackground(Palette.card)
            if let plan = store.house.plan {
                ForEach(plan.days.indices, id: \.self) { index in
                    daySection(plan, index)
                }
                Button(L("结束计划"), role: .destructive) { ending = true }
                    .listRowBackground(Palette.card)
            }
        }
        .navigationTitle(L("大扫除"))
        .scrollContentBackground(.hidden).houseBackground()
        .onAppear { days = store.house.plan?.days.count ?? 7 }
        .confirmationDialog(L("重新安排会替换当前计划，保留完成记录。"), isPresented: $replace, titleVisibility: .visible) {
            Button(L("重新安排")) { start() }
        }
        .alert(L("撤销这条完成记录？"), isPresented: Binding(get: { reversing != nil }, set: { if !$0 { reversing = nil } }),
               presenting: reversing) { entry in
            Button(L("撤销"), role: .destructive) { store.undo([entry]) }
            Button(L("取消"), role: .cancel) {}
        } message: { entry in
            Text(entry.choreTitle + " · " + entry.date.formatted(date: .abbreviated, time: .shortened))
        }
        .confirmationDialog(L("结束当前计划？"), isPresented: $ending, titleVisibility: .visible) {
            Button(L("结束计划"), role: .destructive) { store.change { $0.plan = nil } }
        }
    }

    private func start() {
        if store.isPro { store.change { $0.startPlan(days: days, at: store.now) } }
        else { store.panel = .paywall }
    }

    private func daySection(_ plan: CleanPlan, _ index: Int) -> some View {
        let date = store.calendar.date(byAdding: .day, value: index, to: plan.start) ?? plan.start
        let items = plan.days[index].compactMap { store.chore($0) }
        return Section {
            ForEach(items) { item in
                let done = plan.done.contains(item.id)
                Button {
                    if !done { store.finish([item]) }
                    else if let log = store.house.logs.last(where: { $0.choreID == item.id && $0.date >= plan.start }) {
                        reversing = log
                    }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: done ? "checkmark.circle.fill" : "circle").font(.title2)
                        VStack(alignment: .leading) {
                            Text(item.title).strikethrough(done).foregroundStyle(done ? Palette.muted : Palette.ink)
                            Text(store.room(item.roomID)?.title ?? "").font(.caption).foregroundStyle(Palette.muted)
                        }
                        Spacer()
                        Text(LF("%d 分钟", item.minutes)).font(.caption)
                    }
                }.accessibilityAddTraits(done ? .isSelected : [])
            }
            if items.isEmpty { Text(L("休息日")).foregroundStyle(Palette.muted) }
        } header: {
            Text(LF("第 %d 天", index + 1) + " · " + date.formatted(.dateTime.month().day().weekday()))
        }.listRowBackground(Palette.card)
    }
}
