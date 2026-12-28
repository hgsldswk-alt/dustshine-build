import SwiftUI
import PhotosUI
import CoreTransferable
import UniformTypeIdentifiers
import AVFoundation
import ImageIO
import UIKit

struct RoomEditor: View {
    @EnvironmentObject private var store: HouseStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    let original: Room?
    @State private var name: String
    @State private var template: RoomTemplate
    @State private var selected: Set<String>
    @State private var picked: PhotosPickerItem?
    @State private var image: UIImage?
    @State private var removePhoto = false
    @State private var camera = false
    @State private var denied = false
    @State private var loading = false
    @State private var deleting = false
    @State private var lastDone: Date?
    @State private var decoration: Int

    init(original: Room?) {
        self.original = original
        let initial = RoomTemplate.all.first { $0.id == original?.template } ?? RoomTemplate.all[0]
        _template = State(initialValue: initial)
        _name = State(initialValue: original?.title ?? initial.title)
        _decoration = State(initialValue: original?.decoration ?? 0)
        _selected = State(initialValue: Set(initial.presets.filter(\.selected).map(\.id)))
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    templateStrip
                    roomInfo
                    if denied { Text(L("先用模型房间，随时可换照片")).font(.footnote).foregroundStyle(Palette.muted) }
                    if original == nil { presets } else { decorations }
                }.padding(18).frame(maxWidth: 650).frame(maxWidth: .infinity)
            }
            .houseBackground()
            .navigationTitle(original == nil ? L("添加房间") : L("编辑房间"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("取消")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("保存")) { save() }.disabled(trimmed.isEmpty || trimmed.count > 60 || loading)
                        .accessibilityIdentifier("room.save")
                }
            }
            .confirmationDialog(L("删除房间和里面的全部任务？"), isPresented: $deleting, titleVisibility: .visible) {
                Button(L("删除房间"), role: .destructive) {
                    if let original, store.change(in: [original.id], { $0.removeRoom(original.id) }) { dismiss() }
                }
            }
            .fullScreenCover(isPresented: $camera) {
                CameraView { photo in
                    if let photo { picked = nil; image = photo; denied = false }
                    camera = false
                }.ignoresSafeArea()
            }
            .task {
                let rooms = RoomTemplate.all.map { RoomAssets($0.id, compact: true).clean }
                let decor = original == nil ? [] : Array(RoomCover.decorationNames.dropFirst())
                await ArtCache.preload(rooms + decor)
            }
            .task(id: picked) {
                guard let picked else { loading = false; return }
                loading = true
                let photo = try? await picked.loadTransferable(type: WorkingPhoto.self)
                guard !Task.isCancelled, self.picked == picked else { return }
                loading = false
                if let photo {
                    image = UIImage(cgImage: photo.image)
                    denied = false
                }
                else { denied = true }
            }
        }
    }

    private var roomInfo: some View {
        let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 12))
        let source = RoomPreviewSource(template: template.id, compact: true,
                                       filename: store.isDemo || removePhoto || image != nil ? nil : original?.photo,
                                       draft: image, decoration: RoomCover.decorationName(decoration, in: store.house))
        return layout {
            RoomPreview(source, dirt: 0, editing: true)
                .frame(width: 119, height: 93)
                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
            VStack(alignment: .leading, spacing: 8) {
                TextField(L("房间名"), text: $name).textFieldStyle(.roundedBorder)
                    .font(.headline).foregroundStyle(Palette.ink)
                HStack(spacing: 12) {
                    Button { takePhoto() } label: { Label(L("拍照"), systemImage: "camera") }
                    PhotosPicker(selection: $picked, matching: .images) {
                        Label(L("相册"), systemImage: "photo")
                    }.disabled(store.isDemo)
                }.font(.subheadline.bold()).frame(minHeight: 38)
                if image != nil || (!removePhoto && original?.photo != nil) {
                    Button(L("换回模型房间")) { image = nil; picked = nil; removePhoto = true }.font(.footnote)
                }
            }
        }.shineCard(12)
    }

    private var templateStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 12) {
                ForEach(RoomTemplate.all) { item in
                    Button {
                        if trimmed == template.title || trimmed.isEmpty { name = item.title }
                        template = item
                        selected = Set(item.presets.filter(\.selected).map(\.id))
                    } label: {
                        VStack(spacing: 7) {
                            RoomArt(template: item.id, photo: nil, dirt: 0, compact: true)
                                .frame(width: 98, height: 63).clipShape(RoundedRectangle(cornerRadius: 11))
                            Text(item.title).font(.caption.bold()).foregroundStyle(item == template ? store.accent : Palette.muted)
                        }.padding(5).padding(.bottom, 2)
                            .background(Palette.card, in: RoundedRectangle(cornerRadius: 16))
                            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(item == template ? store.accent : .clear, lineWidth: 2) }
                    }.buttonStyle(.plain).accessibilityAddTraits(item == template ? .isSelected : [])
                }
            }
        }
    }

    private var presets: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L("常用家务")).font(.title3.bold()).foregroundStyle(Palette.ink).accessibilityIdentifier("add.presets")
                Spacer()
                Text(LF("已选 %d 件", selected.count)).font(.subheadline).foregroundStyle(store.accent)
            }
            VStack(spacing: 0) {
                ForEach(template.presets) { preset in
                    Button {
                        if !selected.insert(preset.id).inserted { selected.remove(preset.id) }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: preset.icon).frame(width: 30).foregroundStyle(store.accent)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(preset.title).foregroundStyle(Palette.ink)
                                Text(preset.cycle.title + " · " + LF("%d 分钟", preset.minutes))
                                    .font(.caption).foregroundStyle(Palette.muted)
                            }
                            Spacer()
                            Image(systemName: selected.contains(preset.id) ? "checkmark.circle.fill" : "circle")
                                .font(.title3).foregroundStyle(selected.contains(preset.id) ? store.accent : Palette.muted)
                        }.padding(.vertical, 10).contentShape(Rectangle())
                    }.accessibilityAddTraits(selected.contains(preset.id) ? .isSelected : [])
                    if preset != template.presets.last { Divider() }
                }
            }.shineCard()
            DatePicker(L("上次打扫"), selection: Binding(get: { lastDone ?? store.now }, set: { lastDone = $0 }),
                       in: ...store.now, displayedComponents: [.date, .hourAndMinute])
            Text(L("保存后可在房间里自建任务，或分别修改上次完成时间。")).font(.footnote).foregroundStyle(Palette.muted)
        }
    }

    private var decorations: some View {
        let labels = [L("不装扮"), L("绿植"), L("郁金香"), L("小猫"), L("彩虹")]
        return VStack(alignment: .leading, spacing: 14) {
            Text(LF("房间装扮 · %d 擦亮点", store.house.points)).font(.headline).foregroundStyle(Palette.ink)
            Text(L("每完成一件家务得 10 点，达到对应点数即可使用。")).font(.footnote).foregroundStyle(Palette.muted)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: type.isAccessibilitySize ? 110 : 56))]) {
                ForEach(RoomCover.decorationNames.indices, id: \.self) { index in
                    let needed = House.decorationCosts[index]
                    let locked = !store.house.unlockedDecoration(index)
                    Button { decoration = index } label: {
                        VStack {
                            Group {
                                if index == 0 { Image(systemName: "nosign").font(.title2) }
                                else { ArtImage(RoomCover.decorationNames[index]).scaledToFit() }
                            }.frame(width: 42, height: 42).accessibilityHidden(true)
                            HStack(spacing: 2) {
                                if locked { Image(systemName: "lock.fill") }
                                Text("\(needed)")
                            }.font(.caption.weight(.medium))
                        }.frame(maxWidth: .infinity).padding(.vertical, 8)
                            .foregroundStyle(locked ? Palette.muted : store.accent)
                            .background(Palette.card, in: RoundedRectangle(cornerRadius: 14))
                            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(index == decoration ? store.accent : .clear, lineWidth: 2) }
                    }.buttonStyle(.plain).disabled(locked)
                        .accessibilityLabel(labels[index]).accessibilityValue(String(needed))
                        .accessibilityAddTraits(index == decoration ? .isSelected : [])
                }
            }
            Button(L("删除房间"), role: .destructive) { deleting = true }.padding(.vertical, 20)
        }
    }

    private func takePhoto() {
        guard !store.isDemo, UIImagePickerController.isSourceTypeAvailable(.camera) else { denied = true; return }
        Task {
            if await AVCaptureDevice.requestAccess(for: .video) { camera = true }
            else { denied = true }
        }
    }

    private func save() {
        guard !loading else { return }
        var room = original ?? Room(name: template.name, template: template.id)
        room.name = trimmed == template.title ? template.name : (trimmed == original?.title ? room.name : trimmed)
        room.template = template.id
        room.decoration = decoration
        if removePhoto { room.photo = nil }
        let roomIDs = original.map { [$0.id] } ?? []
        if original == nil, !store.house.canAddRoom(pro: store.isPro) {
            store.showPaywall()
            return
        }
        let date = lastDone ?? store.now
        let changes = template.presets.filter { selected.contains($0.id) }.map { $0.chore(roomID: room.id, lastDone: date) }
        var applied = false
        if store.change(in: roomIDs, photo: image, { house, filename in
            if let filename { room.photo = filename }
            if original != nil {
                guard let index = house.rooms.firstIndex(where: { $0.id == room.id }) else { return }
                house.rooms[index] = room
            } else {
                guard house.canAddRoom(pro: store.isPro) else { return }
                house.rooms.append(room)
                house.chores += changes
            }
            applied = true
        }) {
            guard applied else {
                if original == nil { store.showPaywall() }
                else { store.problem = L("房间已更新，请重新打开。") }
                return
            }
            dismiss()
            if original == nil { store.homePath = [room.id] }
        }
    }
}

private struct WorkingPhoto: Transferable {
    let image: CGImage

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { file in
            let options = [kCGImageSourceShouldCache: false] as CFDictionary
            guard let source = CGImageSourceCreateWithURL(file.file as CFURL, options),
                  let preview = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                      kCGImageSourceCreateThumbnailFromImageAlways: true,
                      kCGImageSourceCreateThumbnailWithTransform: true,
                      kCGImageSourceShouldCacheImmediately: true,
                      kCGImageSourceThumbnailMaxPixelSize: 1200
                  ] as CFDictionary) else { throw StorageFailure.photo }
            return WorkingPhoto(image: preview)
        }
    }

    static func cameraPreview(_ original: UIImage) -> UIImage? {
        let pixels = CGSize(width: original.size.width * original.scale, height: original.size.height * original.scale)
        guard pixels.width > 0, pixels.height > 0 else { return nil }
        let ratio = min(1, 1200 / max(pixels.width, pixels.height))
        let size = CGSize(width: max(1, (pixels.width * ratio).rounded()),
                          height: max(1, (pixels.height * ratio).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            original.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

private struct CameraView: UIViewControllerRepresentable {
    let output: (UIImage?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(output) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let controller = UIImagePickerController()
        controller.sourceType = .camera
        controller.delegate = context.coordinator
        return controller
    }
    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        let output: (UIImage?) -> Void
        init(_ output: @escaping (UIImage?) -> Void) { self.output = output }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { output(nil) }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            let original = info[.originalImage] as? UIImage
            output(original.flatMap(WorkingPhoto.cameraPreview))
        }
    }
}
