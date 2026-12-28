import SwiftUI

struct PrimaryButton: ButtonStyle {
    @EnvironmentObject private var store: HouseStore
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).frame(maxWidth: .infinity, minHeight: 46)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .foregroundStyle(.white).background(store.fill, in: Capsule())
            .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.45)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}

struct RoomCover: View {
    @EnvironmentObject private var store: HouseStore
    let room: Room
    let dirt: Double
    var small = false
    static let decorationNames = ["", "Plant", "Tulips", "Cat", "Rainbow"]

    static func decorationName(_ index: Int, in house: House) -> String? {
        guard index != 0, decorationNames.indices.contains(index),
              house.unlockedDecoration(index) else { return nil }
        return decorationNames[index]
    }

    var body: some View {
        let source = RoomPreviewSource(template: room.template, compact: small,
                                       filename: store.isDemo ? nil : room.photo,
                                       decoration: Self.decorationName(room.decoration, in: store.house))
        let preview = small && store.demo == "home" && room.template == "bathroom" && dirt >= 1
        RoomPreview(source, dirt: dirt, halfWiped: preview)
    }
}

struct HomeView: View {
    @EnvironmentObject private var store: HouseStore
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var shownClean: Bool?
    let wipePresented: Bool
    @State private var cleanup = false
    private var december: Bool { store.calendar.component(.month, from: store.now) == 12 }

    var body: some View {
        GeometryReader { area in
            let width = min(610, max(1, area.size.width))
            ScrollView {
                VStack(spacing: 0) {
                    masthead(width: width)
                    if store.house.rooms.isEmpty {
                        firstRun
                    } else {
                        album(width: width)
                        if december || store.house.plan != nil { planLink }
                        if store.house.rooms.count > 4 {
                            roomGrid(store.house.rooms.dropFirst(4), width: width)
                                .padding(.vertical, width * 0.025)
                                .frame(width: width * 0.81)
                                .paperCard(radius: width * 0.048)
                                .padding(.top, 16)
                        }
                        Button { store.addRoom() } label: {
                            Label(L("添加房间"), systemImage: "plus.circle").padding()
                        }
                    }
                }
                .frame(width: width)
                .frame(maxWidth: .infinity)
                .padding(.bottom, 14)
            }
        }
        .houseBackground()
        .navigationTitle(L("我家")).navigationBarTitleDisplayMode(.inline)
        .toolbar(widthClass == .regular ? .automatic : .hidden, for: .navigationBar)
        .navigationDestination(isPresented: $cleanup) {
            CleanupView().toolbar(.visible, for: .navigationBar)
        }
    }

    private func masthead(width: CGFloat) -> some View {
        ZStack {
            Text(L("擦亮小屋"))
                .font(.system(size: min(63, width * 0.124), weight: .heavy, design: .rounded))
                .foregroundStyle(Palette.coral)
                .minimumScaleFactor(0.54).lineLimit(1)
                .frame(maxWidth: width * 0.60)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 0) {
                Button { store.panel = .guide } label: {
                    Label(L("小组件"), systemImage: "rectangle.3.group")
                        .labelStyle(.iconOnly).frame(width: 44, height: 44)
                }
                Spacer()
                Menu {
                    Button { store.addRoom() } label: { Label(L("添加房间"), systemImage: "plus") }
                    Button(action: openPlan) {
                        Label(december ? L("年末大扫除") : L("大扫除"), systemImage: "calendar")
                    }
                } label: {
                    Image(systemName: "plus.circle").frame(width: 44, height: 44)
                }
                .accessibilityLabel(L("添加房间")).accessibilityIdentifier("home.add")
            }
            .font(.title3.weight(.medium)).foregroundStyle(Palette.ink)
            .padding(.horizontal, width * 0.038)
        }
        .padding(.top, width * 0.038).padding(.bottom, width * 0.044)
    }

    private func album(width: CGFloat) -> some View {
        let score = store.house.cleanliness(at: store.now)
        let count = store.house.due(at: store.now).count
        let clean = score >= 95 && count == 0
        let visible = store.tab == 0 && store.homePath.isEmpty && !cleanup &&
            !wipePresented && store.wiping == nil && store.panel == nil
        let update: Bool? = visible || reduceMotion ? clean : nil
        let panel = width * 0.81
        return VStack(spacing: 0) {
            Button { store.tab = 1 } label: {
                VStack(spacing: 0) {
                    HomeSummary(score: score, count: count, clean: clean, width: width)
                        .frame(width: panel)
                        .padding(.top, width * 0.024)
                        .padding(.bottom, width * 0.03)
                    FramedComparison(template: "kitchen", photo: nil, dirt: 1.5,
                                     allClean: reduceMotion ? clean : (shownClean ?? clean))
                        .frame(width: width * 0.855)
                        .onChange(of: update, initial: true) { _, value in
                            if let value { shownClean = value }
                        }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("home.summary")
            .accessibilityHint(L("做完后，用手指擦亮"))
            roomGrid(store.house.rooms.prefix(4), width: width)
                .frame(width: panel)
                .padding(.top, width * 0.071)
                .padding(.bottom, width * 0.027)
        }
        .frame(width: panel)
        .paperCard(radius: width * 0.048)
        .task { await ArtCache.preload(RoomAssets("kitchen", compact: false).names(for: nil)) }
    }

    private func roomGrid(_ rooms: ArraySlice<Room>, width: CGFloat) -> some View {
        let columns = type.isAccessibilitySize || width < 310 ? 1 : 2
        let gap = width * 0.029
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: gap), count: columns),
                         spacing: gap) {
            ForEach(rooms) { room in
                RoomTile(room: room)
            }
        }.padding(.horizontal, width * 0.022)
    }

    private func openPlan() {
        if store.isPro { cleanup = true } else { store.panel = .paywall }
    }

    private var planLink: some View {
        Button(action: openPlan) {
            HStack {
                Label(december ? L("年末大扫除") : L("大扫除"), systemImage: "calendar.badge.clock")
                if let plan = store.house.plan { ProgressView(value: plan.progress).frame(maxWidth: 100) }
                Image(systemName: "chevron.right").font(.caption.bold())
            }.font(.subheadline.bold()).padding(.horizontal, 16).frame(minHeight: 44)
                .background(Palette.card, in: Capsule())
        }.padding(.top, 20)
    }

    private var firstRun: some View {
        VStack(spacing: 16) {
            EmptyHouseArt().frame(maxWidth: 330).aspectRatio(1.25, contentMode: .fit)
            Text(L("先拍一张房间照")).font(.title.bold()).foregroundStyle(Palette.ink)
            Text(L("也可以选一间模型小屋。做完家务，亲手擦去房间里的灰。"))
                .multilineTextAlignment(.center).foregroundStyle(Palette.muted)
            Button { store.addRoom() } label: { Label(L("添加房间"), systemImage: "plus") }
                .buttonStyle(PrimaryButton()).padding(.top, 10)
        }
        .shineCard(20).frame(maxWidth: 440).padding(.horizontal, 24)
        .task { await ArtCache.preload(["EmptyHouse"]) }
    }
}

private struct HomeSummary: View {
    @EnvironmentObject private var store: HouseStore
    @Environment(\.dynamicTypeSize) private var type
    let score: Int
    let count: Int
    let clean: Bool
    let width: CGFloat

    var body: some View {
        let stacked = type.isAccessibilitySize || width < 310
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: width * 0.065))
        layout {
            dial(diameter: stacked ? 145 : width * 0.258)
            HStack(spacing: width * 0.013) {
                let edge = width * 0.054
                ArtImage("Broom").scaledToFit().frame(width: edge, height: edge)
                Text(clean ? L("全屋亮堂堂") : LF("今天该做 %d 件", count))
                    .font(stacked ? .headline : .system(size: width * 0.043, weight: .bold))
                    .minimumScaleFactor(0.78).lineLimit(stacked ? nil : 2)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Palette.ink)
            }
        }
        .padding(.horizontal, width * 0.04)
    }

    private func dial(diameter: CGFloat) -> some View {
        let line = diameter * 0.065
        return ZStack {
            Circle().fill(LinearGradient(colors: [Palette.foam, Palette.pool],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay {
                    Circle().strokeBorder(store.accent.opacity(0.26), lineWidth: 2)
                        .blur(radius: 2).offset(y: 1).clipShape(Circle())
                }
            Circle().fill(Palette.foam)
                .overlay(Circle().strokeBorder(Palette.rim.opacity(0.64), lineWidth: 1))
                .shadow(color: Color.black.opacity(0.14), radius: 3, y: 3)
                .padding(diameter * 0.115)
            if score > 0 {
                Circle().trim(from: 0, to: CGFloat(score) / 100)
                    .stroke(store.accent.gradient, style: StrokeStyle(lineWidth: line, lineCap: .round))
                    .padding(diameter * 0.078).rotationEffect(.degrees(-90))
                    .shadow(color: store.accent.opacity(0.28), radius: 2, y: 3)
            }
            VStack(spacing: 0) {
                Text(L("整屋清洁度")).font(.system(size: diameter * 0.113, weight: .semibold))
                    .lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.center)
                Text(verbatim: "\(score)%")
                    .font(.system(size: diameter * 0.231, weight: .bold, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.76)
            }.frame(width: diameter * 0.63).foregroundStyle(store.accent)
        }.frame(width: diameter, height: diameter)
    }
}

private struct RoomTile: View {
    @EnvironmentObject private var store: HouseStore
    @Environment(\.dynamicTypeSize) private var type
    let room: Room

    private var next: Chore? { store.house.nextChore(in: room.id, at: store.now) }
    private var dirt: Double { store.house.worst(in: room.id, at: store.now)?.dirt(at: store.now) ?? 0 }
    private var locked: Bool { store.house.isReadOnly(room.id, pro: store.isPro) }

    var body: some View {
        let item = next
        let level = dirt
        VStack(spacing: 0) {
            ZStack(alignment: .bottomTrailing) {
                NavigationLink(value: room.id) {
                    VStack(spacing: 0) {
                        RoomCover(room: room, dirt: level, small: true)
                            .aspectRatio(1.64, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        HStack(spacing: 3) {
                            if locked {
                                Image(systemName: "lock.fill").font(.caption).accessibilityLabel(L("只读"))
                            }
                            Text(room.title).font(.headline).minimumScaleFactor(0.72)
                                .lineLimit(type.isAccessibilitySize ? nil : 1)
                        }
                        .foregroundStyle(Palette.ink)
                        .padding(.horizontal, 23)
                        .frame(maxWidth: .infinity, minHeight: 29)
                    }.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityValue(level >= 1.5 ? L("好久没管我了") : "")
                quickAction(item, dirt: level)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(store.accent)
            }
            .overlay(alignment: .bottomLeading) {
                if level >= 1.5 {
                    Circle().fill(Palette.warn).frame(width: 6, height: 6)
                        .padding(.leading, 7).padding(.bottom, 11)
                        .accessibilityHidden(true).allowsHitTesting(false)
                }
            }
            .padding([.top, .horizontal], 5)
            details(item, dirt: level).padding(.horizontal, 5).padding(.bottom, 6)
        }
        .paperCard(radius: 16)
        .contextMenu {
            Button { store.editRoom(room) } label: { Label(L("编辑房间"), systemImage: "pencil") }
            if let item {
                Button { store.panel = .share(Comparison(room: room, task: item.title, days: item.ageDays(at: store.now), dirt: item.dirt(at: store.now))) } label: {
                    Label(L("分享对比"), systemImage: "square.and.arrow.up")
                }
            }
        }
    }

    @ViewBuilder private func details(_ item: Chore?, dirt: Double) -> some View {
        if let item {
            let days = item.ageDays(at: store.now)
            let age = days > 0 ? LF("%d 天前", days) : L("今天做过")
            let ageLabel = Text(age).foregroundStyle(dirt >= 1.5 ? Palette.warn : Palette.muted)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    Text(item.title)
                    ageLabel
                }.fixedSize(horizontal: true, vertical: false)
                VStack(spacing: 1) {
                    Text(item.title).lineLimit(type.isAccessibilitySize ? nil : 1)
                    ageLabel
                }
            }
            .font(.caption2).foregroundStyle(Palette.muted)
            .accessibilityElement(children: .combine)
        } else {
            Text(L("添加任务")).font(.caption2).foregroundStyle(store.accent)
        }
    }

    private func shortcutIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .frame(width: 24, height: 29)
            .frame(width: 44, height: 44, alignment: .bottomTrailing)
            .contentShape(Rectangle())
    }

    @ViewBuilder private func quickAction(_ item: Chore?, dirt: Double) -> some View {
        if let item {
            Button { store.finish([item]) } label: {
                shortcutIcon(dirt < 0.1 ? "sparkles" : "hand.draw")
            }.accessibilityLabel(LF("擦亮 %@", item.title))
        } else if locked {
            Button { store.panel = .paywall } label: {
                shortcutIcon("plus.circle")
            }.accessibilityLabel(L("添加任务"))
        } else {
            NavigationLink(value: room.id) {
                shortcutIcon("plus.circle")
            }.accessibilityLabel(L("添加任务"))
        }
    }
}
