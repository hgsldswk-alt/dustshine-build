import SwiftUI
import Photos

enum ShareContent {
    case comparison(Comparison)
    case report(Date)

    var title: String {
        switch self {
        case .comparison: return L("打扫前后")
        case .report: return L("打扫月报")
        }
    }
}

struct ShareScreen: View {
    @EnvironmentObject private var store: HouseStore
    @Environment(\.dismiss) private var dismiss
    let content: ShareContent
    @State private var picture: UIImage?
    @State private var failed = false
    @State private var saved = false
    @State private var saving = false
    @State private var attempt = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if let picture {
                        Image(uiImage: picture).resizable().scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 25))
                            .shadow(color: Palette.shadow.opacity(0.22), radius: 12, y: 6)
                            .accessibilityLabel(content.title).accessibilityIdentifier("share.image")
                        ShareLink(item: Image(uiImage: picture),
                                  preview: SharePreview(Text(content.title), image: Image(uiImage: picture))) {
                            Label(L("分享图片"), systemImage: "square.and.arrow.up")
                        }.buttonStyle(PrimaryButton())
                        Button { save(picture) } label: {
                            Label(saved ? L("已存进相册") : L("存进相册"), systemImage: saved ? "checkmark.circle.fill" : "square.and.arrow.down")
                        }.disabled(store.isDemo || saved || saving)
                    } else if failed {
                        Button(L("重试")) { failed = false; attempt += 1 }
                    } else { ProgressView() }
                }.frame(maxWidth: 490).padding(20).frame(maxWidth: .infinity)
            }
            .houseBackground().navigationTitle(content.title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("完成")) { dismiss() } } }
            .task(id: attempt) { await render() }
        }
    }

    @MainActor private func render() async {
        let layout: ShareCard.Layout
        var assets = ["Linen", "Broom"]
        switch content {
        case .comparison(let item):
            let photo = await ArtCache.photo(item.room.photo, small: false)
            assets += ["Oak", "Cloth"]
            assets += RoomAssets(item.room.template, compact: false).names(for: photo)
            layout = .comparison(item, photo)
        case .report(let date):
            let stats = store.house.stats(month: date, now: store.now)
            let best = store.house.rooms.max { (stats.rooms[$0.id] ?? 0) < (stats.rooms[$1.id] ?? 0) }
            let focus = best?.template ?? "living"
            let keys = [focus] + Array(["kitchen", "living", "bedroom"].filter { $0 != focus }.prefix(2))
            assets += keys.map { RoomAssets($0, compact: true).clean }
            layout = .report(date, stats, keys)
        }
        await ArtCache.preload(assets)
        guard !Task.isCancelled else { return }
        let card = ShareCard(title: content.title, layout: layout, calendar: store.calendar)
            .environment(\.displayScale, 3)
            .environment(\.colorScheme, .light)
            .environment(\.dynamicTypeSize, .large)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 3
        renderer.isOpaque = true
        picture = renderer.uiImage
        failed = picture == nil
    }

    private func save(_ image: UIImage) {
        saving = true
        Task {
            defer { saving = false }
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else {
                store.problem = L("请允许添加照片，或使用分享按钮保存到文件。")
                return
            }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.creationRequestForAsset(from: image)
                }
                saved = true
            } catch { store.problem = L("照片保存失败，请重试。") }
        }
    }
}

private struct ShareCard: View {
    enum Layout {
        case comparison(Comparison, UIImage?)
        case report(Date, MonthStats, [String])
    }

    let title: String
    let layout: Layout
    let calendar: Calendar
    var body: some View {
        VStack(spacing: 15) {
            HStack(spacing: 7) {
                ArtImage("Broom").scaledToFit().frame(width: 25, height: 25)
                Text(title).font(.headline)
                Spacer()
                Text(L("擦亮小屋")).font(.subheadline.bold()).foregroundStyle(Palette.color(0))
            }
            switch layout {
            case .comparison(let item, let photo): comparison(item, photo: photo)
            case .report(let date, let stats, let keys): report(date, stats: stats, keys: keys)
            }
        }.padding(20).frame(width: 390).foregroundStyle(Palette.ink).houseBackground()
    }

    private func comparison(_ item: Comparison, photo: UIImage?) -> some View {
        let title = item.days == 0 ? L("今天擦亮了") : (item.days == 1 ? L("隔了 1 天") : LF("隔了 %d 天", item.days))
        return VStack(spacing: 12) {
            Text(title).font(.system(size: 36, weight: .heavy, design: .rounded)).foregroundStyle(Palette.coral)
            Text(item.room.title + " · " + item.task).font(.headline).lineLimit(2).multilineTextAlignment(.center)
            FramedComparison(template: item.room.template, photo: photo, dirt: item.dirt)
                .overlay(alignment: .top) {
                    HStack {
                        badge(L("打扫前"))
                        Spacer()
                        badge(L("打扫后"))
                    }.padding(.horizontal, 18).padding(.top, 20)
                }
                .padding(.top, 14).padding(.bottom, 18)
        }
    }

    private func badge(_ title: String) -> some View {
        Text(title).font(.subheadline.bold()).foregroundStyle(.white)
            .padding(.horizontal, 12).padding(.vertical, 7).background(.black.opacity(0.58), in: Capsule())
    }

    private func report(_ date: Date, stats: MonthStats, keys: [String]) -> some View {
        VStack(spacing: 15) {
            Text(date.formatted(.dateTime.year().month(.wide))).font(.title.bold()).foregroundStyle(Palette.coral)
            VStack(spacing: 14) {
                HStack(spacing: 6) {
                    ForEach(keys, id: \.self) { key in
                        RoomArt(template: key, photo: nil, dirt: 0, compact: true)
                            .frame(height: 75).clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }
                SummaryNumbers(stats: stats)
                Heatmap(month: date, counts: stats.days, calendar: calendar, accent: .mintInk)
                if let top = stats.mostDone {
                    Text(L("最常做的家务") + " · " + top).font(.subheadline.bold()).lineLimit(2)
                }
            }.shineCard(12)
        }
    }
}
