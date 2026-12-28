import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: HouseStore
    @State private var requesting = false
    @State private var showCleanup = false

    private var daily: Binding<Bool> {
        Binding(get: { store.house.settings.daily }, set: { enabled in
            if !enabled { store.change { $0.settings.daily = false }; return }
            requesting = true
            Task {
                if await store.allowReminders() { store.change { $0.settings.daily = true } }
                requesting = false
            }
        })
    }

    private var alarm: Binding<Date> {
        Binding(get: {
            let prefs = store.house.settings
            return store.calendar.date(bySettingHour: prefs.hour, minute: prefs.minute, second: 0, of: store.now) ?? store.now
        }, set: { date in
            store.change {
                $0.settings.hour = store.calendar.component(.hour, from: date)
                $0.settings.minute = store.calendar.component(.minute, from: date)
            }
        })
    }

    var body: some View {
        Form {
            Section {
                if !store.isPro {
                    Button { store.panel = .paywall } label: {
                        HStack(spacing: 12) {
                            RoomArt(template: "living", photo: nil, dirt: 0, compact: true)
                                .frame(width: 74, height: 49).clipShape(RoundedRectangle(cornerRadius: 11))
                                .task { await ArtCache.preload([RoomAssets("living", compact: true).clean]) }
                            Text(L("升级高级版")).font(.headline).foregroundStyle(Palette.ink)
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right").font(.footnote.bold()).accessibilityHidden(true)
                        }
                    }
                }
                Button { Task { await store.purchase(restore: true) } } label: {
                    Label(L("恢复购买"), systemImage: "arrow.clockwise")
                }.disabled(store.purchasing)
                if let message = store.purchaseMessage { Text(message).font(.footnote) }
            }.listRowBackground(Palette.card)
            Section {
                if store.isPro {
                    NavigationLink { PeopleView() } label: { Label(L("家人"), systemImage: "person.2") }
                } else {
                    Button { store.panel = .paywall } label: { Label(L("家人"), systemImage: "person.2") }
                }
                Button {
                    if store.isPro { showCleanup = true } else { store.panel = .paywall }
                } label: { Label(L("大扫除"), systemImage: "calendar") }
                Button { store.panel = .guide } label: { Label(L("小组件"), systemImage: "rectangle.3.group") }
                NavigationLink { BackupView() } label: { Label(L("备份与恢复"), systemImage: "externaldrive") }
            } footer: {
                Text(L("数据只存在这台设备上。换机前请导出备份。")).foregroundStyle(Palette.muted)
            }.listRowBackground(Palette.card)
            Section {
                Toggle(L("每日汇总提醒"), isOn: daily).disabled(requesting)
                DatePicker(L("提醒时间"), selection: alarm, displayedComponents: .hourAndMinute)
                if store.notificationsDisabled {
                    Label(L("系统通知已关闭。请在系统设置中允许通知。"), systemImage: "bell.slash")
                        .font(.footnote).foregroundStyle(Palette.warn)
                } else if Reminders.hasDeferredTasks(store.house, from: store.now) {
                    Text(L("提醒名额已满，部分家务尚未排入。请定期打开应用补排。"))
                        .font(.footnote).foregroundStyle(Palette.warn)
                }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("想单独提醒一项家务？点任务名称即可设置。"))
                    if store.house.settings.daily {
                        Text(L("每日汇总会分批安排，请定期打开应用以继续接收。"))
                    }
                }.foregroundStyle(Palette.muted)
            }.listRowBackground(Palette.card)
            Section {
                Picker(L("主题色"), selection: store.setting(\.theme)) {
                    ForEach(Palette.colors.indices, id: \.self) { index in
                        Label { Text(Palette.names[index]) } icon: {
                            Circle().fill(Palette.colors[index]).frame(width: 18, height: 18)
                        }.tag(index)
                    }
                }
                Picker(L("每周开始于"), selection: store.setting(\.monday)) {
                    Text(L("周一")).tag(true)
                    Text(L("周日")).tag(false)
                }
                Picker(L("擦亮手感"), selection: store.setting(\.automatic)) {
                    Text(L("手指擦")).tag(false)
                    Text(L("自动擦亮")).tag(true)
                }
                Toggle(L("震动"), isOn: store.setting(\.haptics))
            }.listRowBackground(Palette.card)
        }
        .navigationDestination(isPresented: $showCleanup) { CleanupView() }
        .navigationTitle(L("设置")).scrollContentBackground(.hidden).houseBackground()
    }
}

private struct PeopleView: View {
    @EnvironmentObject private var store: HouseStore
    var body: some View {
        List {
            Section {
                ForEach(store.house.people) { person in
                    Button { store.panel = .person(person) } label: {
                        HStack {
                            Text(person.emoji).font(.title).frame(width: 50, height: 50)
                                .background(Palette.color(person.color).opacity(0.2), in: Circle())
                            Text(person.name).foregroundStyle(Palette.ink)
                            Spacer()
                            Text(LF("完成 %d 次", store.house.logs.filter { $0.personID == person.id }.count))
                                .font(.footnote).foregroundStyle(Palette.muted)
                            Image(systemName: "chevron.right")
                        }
                    }
                }
                Button { store.panel = .person(nil) } label: {
                    Label(L("添加家人"), systemImage: "person.badge.plus")
                }.disabled(store.house.people.count >= 6)
            } footer: { Text(L("最多 6 人。完成时可选名字，默认沿用上次的人。")) }
                .listRowBackground(Palette.card)
        }.navigationTitle(L("家人")).scrollContentBackground(.hidden).houseBackground()
    }
}

struct PersonEditor: View {
    @EnvironmentObject private var store: HouseStore
    @Environment(\.dismiss) private var dismiss
    let original: Person?
    @State private var draft: Person
    @State private var deleting = false
    private let emoji = ["🐰","🦊","🐼","🐶","🐱","🐨","🐸","🐻","🐳","🦁","🐧","🐯"]

    init(original: Person?) {
        self.original = original
        _draft = State(initialValue: original ?? Person(name: "", emoji: "🐰", color: 0))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(L("名字"), text: $draft.name)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 45))]) {
                        ForEach(emoji, id: \.self) { value in
                            Button { draft.emoji = value } label: {
                                Text(value).font(.title).frame(width: 46, height: 46)
                                    .background(Palette.color(draft.color).opacity(draft.emoji == value ? 0.3 : 0), in: Circle())
                            }.buttonStyle(.borderless).accessibilityAddTraits(draft.emoji == value ? .isSelected : [])
                        }
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 38))]) {
                        ForEach(Palette.colors.indices, id: \.self) { index in
                            Button { draft.color = index } label: {
                                Circle().fill(Palette.fills[index]).frame(width: 36, height: 36)
                                    .overlay { if draft.color == index { Image(systemName: "checkmark").foregroundStyle(.white) } }
                            }.buttonStyle(.borderless).accessibilityLabel(Palette.names[index])
                                .accessibilityAddTraits(draft.color == index ? .isSelected : [])
                        }
                    }
                }.listRowBackground(Palette.card)
                if original != nil {
                    Button(L("移除家人"), role: .destructive) { deleting = true }
                        .listRowBackground(Palette.card)
                }
            }
            .scrollContentBackground(.hidden).houseBackground()
            .navigationTitle(L("家人")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("取消")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("保存")) {
                        guard store.isPro else { store.showPaywall(); return }
                        draft.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
                        if store.change({ data in
                            if let index = data.people.firstIndex(where: { $0.id == draft.id }) { data.people[index] = draft }
                            else if data.people.count < 6 { data.people.append(draft) }
                        }) { dismiss() }
                    }.disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.name.count > 30)
                }
            }
            .confirmationDialog(L("确定移除这位家人？"), isPresented: $deleting, titleVisibility: .visible) {
                Button(L("移除家人"), role: .destructive) {
                    guard store.isPro else { store.showPaywall(); return }
                    if store.change({ $0.removePerson(draft.id) }) { dismiss() }
                }
            }
        }
    }
}
