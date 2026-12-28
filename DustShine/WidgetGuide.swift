import SwiftUI

struct WidgetGuide: View {
    let isPro: Bool
    let unlock: () -> Void
    @EnvironmentObject private var store: HouseStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @State private var checked = Set<Int>()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(L("主屏幕")).font(.title2.bold()).foregroundStyle(Palette.coral)
                        .accessibilityIdentifier("widgets.guide")
                    Text(L("长按主屏幕空白处，选择添加小组件，搜索「擦亮小屋」并选取样式。"))
                        .foregroundStyle(Palette.muted)
                    let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 14))
                    layout {
                        VStack(spacing: 6) {
                            RoomArt(template: "kitchen", photo: nil, dirt: 1.3, compact: true)
                                .frame(width: 103, height: 68)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            Text(L("厨房")).font(.caption.bold())
                        }.padding(6).background(Palette.paper, in: RoundedRectangle(cornerRadius: 16))
                            .accessibilityHidden(true)
                        details(L("最脏的房间"), L("照片和灰尘会随打扫记录更新。轻点进入房间。"), pro: false)
                    }.shineCard()
                    VStack(alignment: .leading, spacing: 10) {
                        details(L("今天三件"), L("轻点对勾即可记录。试一试，下方示例不会写入记录。"))
                        sampleList
                    }.shineCard()
                    Text(L("锁定屏幕")).font(.title2.bold()).foregroundStyle(Palette.coral).padding(.top, 4)
                    Text(L("长按锁定屏幕，轻点自定，再轻点时间下方的小组件区域，找到「擦亮小屋」。"))
                        .foregroundStyle(Palette.muted)
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(spacing: 16) {
                            Gauge(value: 0.76) { ArtImage("BroomSmall").scaledToFit().frame(width: 14, height: 14) }
                                currentValueLabel: { Text(verbatim: "76%") }
                                .gaugeStyle(.accessoryCircular).tint(store.accent).accessibilityHidden(true)
                            details(L("整屋清洁度"), L("圆形表盘显示全屋清洁度。"))
                        }
                        Divider()
                        HStack(spacing: 16) {
                            HStack(spacing: 6) {
                                ArtImage("BroomSmall").scaledToFit().frame(width: 21, height: 21)
                                Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(store.accent)
                            }.frame(width: 58)
                                .accessibilityHidden(true)
                            details(L("下一件家务"), L("长条组件显示房间和任务，点对勾就能记完成。"))
                        }
                    }.shineCard()
                    if !isPro {
                        Button(action: unlock) {
                            Label(L("解锁全部小组件"), systemImage: "lock.open.fill")
                                .font(.headline).frame(maxWidth: .infinity, minHeight: 36)
                        }
                        .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                        .tint(store.fill).foregroundStyle(.white)
                    }
                }
                .padding().frame(maxWidth: 600)
            }
            .frame(maxWidth: .infinity).houseBackground()
            .foregroundStyle(Palette.ink)
            .navigationTitle(L("小组件")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(L("完成")) { dismiss() } }
            }
            .task { await ArtCache.preload(RoomAssets("kitchen", compact: true).names(for: nil) + ["BroomSmall"]) }
        }
    }

    private func details(_ title: String, _ subtitle: String, pro: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title).font(.headline)
                if pro && !isPro {
                    Image(systemName: "lock.fill").font(.caption)
                        .foregroundStyle(Palette.amber).accessibilityLabel(L("高级版"))
                }
            }
            Text(subtitle).font(.subheadline).foregroundStyle(Palette.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var sampleList: some View {
        let titles = [L("擦灶台"), L("刷浴缸"), L("换床单")]
        return VStack(spacing: 0) {
            ForEach(titles.indices, id: \.self) { index in
                let done = checked.contains(index)
                Button {
                    if done { checked.remove(index) } else { checked.insert(index) }
                } label: {
                    HStack {
                        Text(titles[index]).strikethrough(done)
                            .foregroundStyle(done ? Palette.muted : Palette.ink)
                        Spacer()
                        Image(systemName: done ? "checkmark.circle.fill" : "circle")
                            .font(.title2).foregroundStyle(store.accent)
                    }
                    .frame(minHeight: 42).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(done ? L("已完成") : L("待打扫"))
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 5)
        .background(store.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
    }
}
