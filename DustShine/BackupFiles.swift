import SwiftUI
import UniformTypeIdentifiers

struct HouseFile: FileDocument {
    static let readableContentTypes: [UTType] = [.json, .commaSeparatedText]
    let bytes: Data

    init(_ bytes: Data) { self.bytes = bytes }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        bytes = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: bytes)
    }
}

struct BackupView: View {
    @EnvironmentObject private var store: HouseStore
    @State private var exporting = false
    @State private var importing = false
    @State private var file: HouseFile?
    @State private var format = UTType.json
    @State private var busy = false
    @State private var pending: Backup?
    @State private var confirm = false
    @State private var changed = false
    @State private var message: String?

    var body: some View {
        List {
            Section {
                Button { export(csv: false) } label: {
                    Label(L("导出完整备份"), systemImage: "square.and.arrow.up")
                }
                Button { importing = true } label: {
                    Label(L("从文件恢复"), systemImage: "square.and.arrow.down")
                }
                Button { export(csv: true) } label: {
                    Label(L("导出 CSV"), systemImage: "tablecells")
                }
            } footer: { Text(L("完整备份包含房间、任务、打扫记录、设置和照片。CSV 只用于查看表格。")) }
                .listRowBackground(Palette.card)
            Section {
                if store.backupListFailed {
                    Text(L("无法列出本机备份，请稍后重试。")).foregroundStyle(Palette.warn)
                } else if store.backupNames.isEmpty {
                    Text(L("还没有本机备份")).foregroundStyle(Palette.muted)
                }
                ForEach(store.backupNames, id: \.self) { name in
                    Button { read(snapshot: name) } label: {
                        HStack {
                            Label(String(name.dropLast(5)), systemImage: "clock.arrow.circlepath")
                            Spacer()
                            Text(L("恢复")).font(.subheadline)
                        }
                    }
                }
            } header: { Text(L("本机每日备份")) }
              footer: { Text(L("每天首次运行时自动备份，保留最近 7 份。换手机前请导出完整备份。")) }
                .listRowBackground(Palette.card)
        }
        .onAppear { store.makeSnapshot() }
        .disabled(store.isDemo || busy)
        .overlay { if busy { ProgressView().padding().background(.regularMaterial, in: Capsule()) } }
        .scrollContentBackground(.hidden).houseBackground()
        .navigationTitle(L("备份与恢复"))
        .fileExporter(isPresented: $exporting, document: file, contentType: format,
                      defaultFilename: "DustShine-" + String(Int(store.now.timeIntervalSince1970))) { result in
            file = nil
            if case .failure(let error) = result { message = error.localizedDescription }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url): read(url: url)
            case .failure(let error): message = error.localizedDescription
            }
        }
        .confirmationDialog(L("恢复将覆盖现有房间和记录"), isPresented: $confirm, titleVisibility: .visible) {
            Button(L("确认恢复"), role: .destructive) { restore() }
            Button(L("取消"), role: .cancel) { pending = nil }
        } message: {
            if let pending {
                Text((changed ? L("小屋数据已更新，请重新确认恢复。") + "\n" : "") +
                     LF("备份中有 %d 个房间，%d 张照片。", pending.house.rooms.count, pending.photos.count))
            }
        }
        .alert(L("备份与恢复"), isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button(L("好")) { message = nil }
        } message: { Text(message ?? "") }
    }

    private func export(csv: Bool) {
        busy = true
        Task {
            defer { busy = false }
            do {
                let bytes = try await Task.detached {
                    if csv { return Transfers.csv(try Storage.load()) }
                    return try Transfers.encode(Storage.export())
                }.value
                format = csv ? .commaSeparatedText : .json
                file = HouseFile(bytes)
                exporting = true
            } catch { message = error.localizedDescription }
        }
    }

    private func read(url: URL? = nil, snapshot: String? = nil) {
        pending = nil
        busy = true
        Task {
            defer { busy = false }
            do {
                pending = try await Task.detached {
                    if let url { return try Transfers.read(url) }
                    return try Storage.export(snapshot: snapshot)
                }.value
                changed = false
                confirm = true
            } catch let error as StorageFailure { message = error.localizedDescription }
            catch { message = L("这份备份无法读取。") }
        }
    }

    private func restore() {
        guard let backup = pending else { return }
        let expected: Repository.Revision
        do { expected = try Storage.revision() }
        catch {
            pending = nil
            message = error.localizedDescription
            return
        }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await store.replace(with: backup, expected: expected)
                let wantsReminders = backup.house.settings.daily || backup.house.chores.contains(where: \.reminder)
                message = L("备份已恢复") + (wantsReminders && store.notificationsDisabled
                    ? "\n" + L("系统通知已关闭。请在系统设置中允许通知。") : "")
            } catch StorageFailure.changed {
                store.reload()
                changed = true
                confirm = true
                return
            } catch { message = error.localizedDescription }
            pending = nil
        }
    }
}
