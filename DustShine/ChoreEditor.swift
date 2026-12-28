import SwiftUI

struct ChoreEditor: View {
    @EnvironmentObject private var store: HouseStore
    @Environment(\.dismiss) private var dismiss
    let item: Chore
    let creating: Bool
    @State private var draft: Chore
    @State private var name: String
    @State private var deleting = false
    @State private var awaiting = false

    init(item: Chore, creating: Bool) {
        self.item = item
        self.creating = creating
        _draft = State(initialValue: item)
        _name = State(initialValue: item.title)
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var scheduleChanged: Bool { draft.lastDone != item.lastDone || draft.cycle != item.cycle }
    private var nextDue: Date { scheduleChanged ? draft.dueDate : draft.effectiveDue }
    private var icons: [String] {
        var result = ["sparkles","drop.fill","wind","leaf.fill","washer.fill","trash.fill","bed.double.fill",
                      "sofa.fill","pawprint.fill","car.fill","fan.fill","shower.fill","fork.knife","house.fill"]
        if !result.contains(draft.icon) { result.insert(draft.icon, at: 0) }
        return result
    }

    private var frequency: Binding<Int> {
        Binding(get: {
            switch draft.cycle {
            case .daily: return 0
            case .weekly: return 1
            case .days: return 2
            case .monthly: return 3
            case .months: return 4
            case .yearly: return 5
            }
        }, set: { draft.cycle = [Cycle.daily, .weekly(1), .days(7), .monthly, .months(3), .yearly][$0] })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        if let room = store.room(item.roomID) {
                            RoomCover(room: room, dirt: item.dirt(at: store.now), small: true)
                                .frame(width: 62, height: 43)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        TextField(L("任务名称"), text: $name).foregroundStyle(Palette.ink)
                            .accessibilityIdentifier("chore.name")
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 37))]) {
                        ForEach(icons, id: \.self) { icon in
                            Button { draft.icon = icon } label: {
                                Image(systemName: icon).frame(width: 37, height: 37)
                                    .foregroundStyle(draft.icon == icon ? Color.white : store.accent)
                                    .background(draft.icon == icon ? store.fill : store.accent.opacity(0.07), in: Circle())
                            }.buttonStyle(.borderless).accessibilityAddTraits(icon == draft.icon ? .isSelected : [])
                        }
                    }
                }.listRowBackground(Palette.card)
                Section {
                    Picker(L("周期"), selection: frequency) {
                        Text(L("每天")).tag(0)
                        Text(L("每周几次")).tag(1)
                        Text(L("按天间隔")).tag(2)
                        Text(L("每月")).tag(3)
                        Text(L("按月间隔")).tag(4)
                        Text(L("每年")).tag(5)
                    }
                    switch draft.cycle {
                    case .weekly(let n):
                        Stepper(draft.cycle.title, value: Binding(get: { n }, set: { draft.cycle = .weekly($0) }), in: 1...7)
                    case .days(let n):
                        Stepper(draft.cycle.title, value: Binding(get: { n }, set: { draft.cycle = .days($0) }), in: 1...365)
                    case .months(let n):
                        Stepper(draft.cycle.title, value: Binding(get: { n }, set: { draft.cycle = .months($0) }), in: 1...24)
                    default: EmptyView()
                    }
                    Stepper(LF("预计 %d 分钟", draft.minutes), value: $draft.minutes, in: 1...240)
                    DatePicker(L("上次完成"), selection: $draft.lastDone, in: ...store.now)
                    Toggle(L("到期提醒"), isOn: Binding(get: { draft.reminder }, set: { enabled in
                        if !enabled { draft.reminder = false }
                        else {
                            awaiting = true
                            Task { draft.reminder = await store.allowReminders(); awaiting = false }
                        }
                    })).disabled(awaiting)
                    if store.notificationsDisabled && draft.reminder {
                        Text(L("系统通知已关闭。请在系统设置中允许通知。")).font(.footnote).foregroundStyle(Palette.warn)
                    }
                    if store.isPro {
                        Picker(L("负责人"), selection: $draft.assignee) {
                            Text(L("未指定")).tag(nil as UUID?)
                            ForEach(store.house.people) { person in
                                Text(person.emoji + " " + person.name).tag(Optional(person.id))
                            }
                        }
                        if store.house.people.isEmpty {
                            Text(L("先在设置中添加家人")).font(.footnote).foregroundStyle(Palette.muted)
                        }
                    }
                } footer: {
                    Text(L("下次到期") + " · " + nextDue.formatted(date: .abbreviated, time: .shortened))
                        .foregroundStyle(Palette.muted)
                }.listRowBackground(Palette.card)
                if !creating {
                    Button(L("删除任务"), role: .destructive) { deleting = true }
                        .listRowBackground(Palette.card)
                }
            }
            .scrollContentBackground(.hidden).houseBackground()
            .navigationTitle(creating ? L("添加任务") : L("编辑任务")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("取消")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("保存")) { save() }.disabled(trimmed.isEmpty || trimmed.count > 80 || awaiting)
                        .accessibilityIdentifier("chore.save")
                }
            }
            .confirmationDialog(L("确定删除这项任务？"), isPresented: $deleting, titleVisibility: .visible) {
                Button(L("删除任务"), role: .destructive) {
                    if store.change(in: [item.roomID], { house in
                        guard house.chores.contains(where: { $0.id == item.id && $0.roomID == item.roomID }) else { return }
                        house.removeChore(item.id)
                    }) { dismiss() }
                }
            }
        }
    }

    private func save() {
        var updated = draft
        updated.name = trimmed == item.title ? item.name : trimmed
        var applied = false
        if store.change(in: [item.roomID], { house in
            guard house.rooms.contains(where: { $0.id == item.roomID }) else { return }
            if creating { house.chores.append(updated) }
            else if let index = house.chores.firstIndex(where: { $0.id == item.id && $0.roomID == item.roomID }) {
                let live = house.chores[index]
                if updated.lastDone == item.lastDone { updated.lastDone = live.lastDone }
                else if live.lastDone != item.lastDone { return }
                updated.snoozedUntil = scheduleChanged ? nil : live.snoozedUntil
                house.chores[index] = updated
            } else { return }
            applied = true
        }) {
            if applied { dismiss() } else { store.problem = L("任务已更新，请检查完成记录。") }
        }
    }
}
