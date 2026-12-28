import StoreKit
import SwiftUI

enum PurchaseStatus: Equatable {
    case pending, verificationFailed, message(String)

    var text: String {
        switch self {
        case .pending: return L("正在等待购买批准。")
        case .verificationFailed: return L("暂时无法验证购买，请稍后重试。")
        case .message(let text): return text
        }
    }
}

enum EntitlementState: Equatable {
    case absent, unverified, revoked, unlocked

    mutating func includeVerified(revoked: Bool) {
        if !revoked { self = .unlocked }
        else if self != .unlocked { self = .revoked }
    }

    mutating func includeUnverified() {
        if self == .absent { self = .unverified }
    }
}

extension HouseStore {
    static let unlockID = "com.hgsldswk.dustshine.unlock"

    var purchaseMessage: String? { purchaseStatus?.text }

    func listenForPurchases() async {
        guard !isDemo else { return }
        for await verification in StoreKit.Transaction.updates {
            guard !Task.isCancelled else { return }
            switch verification {
            case .verified(let transaction):
                guard transaction.productID == Self.unlockID, transaction.productType == .nonConsumable else { continue }
                applyEntitlement(transaction.revocationDate == nil ? .unlocked : .revoked)
                await transaction.finish()
            case .unverified(let transaction, _):
                if transaction.productID == Self.unlockID { applyEntitlement(.unverified) }
            }
        }
    }

    @discardableResult
    func refreshEntitlements() async -> EntitlementState? {
        guard !isDemo else { return nil }
        entitlementRevision += 1
        let revision = entitlementRevision
        var state = EntitlementState.absent
        for await result in StoreKit.Transaction.currentEntitlements {
            switch result {
            case .verified(let transaction):
                guard transaction.productID == Self.unlockID, transaction.productType == .nonConsumable else { continue }
                state.includeVerified(revoked: transaction.revocationDate != nil)
            case .unverified(let transaction, _):
                if transaction.productID == Self.unlockID { state.includeUnverified() }
            }
        }
        guard revision == entitlementRevision, !Task.isCancelled else { return nil }
        applyEntitlement(state)
        return state
    }

    func loadPrice() async {
        guard !isDemo, product == nil else { return }
        do {
            product = try await Product.products(for: [Self.unlockID]).first { $0.type == .nonConsumable }
        } catch { product = nil }
        if product == nil && purchaseStatus == nil { purchaseStatus = .message(L("暂时无法读取价格，请稍后重试。")) }
    }

    func purchase(restore: Bool) async {
        guard !purchasing && !isDemo else { return }
        purchasing = true
        purchaseStatus = nil
        defer { purchasing = false }
        do {
            if restore {
                try await AppStore.sync()
                guard let state = await refreshEntitlements(), state != .unverified else { return }
                purchaseStatus = .message(state == .unlocked ? L("购买已恢复") : L("没有找到可恢复的购买。"))
                return
            }
            await loadPrice()
            guard let product else { return }
            switch try await product.purchase() {
            case .success(.verified(let transaction)):
                guard transaction.productID == Self.unlockID, transaction.productType == .nonConsumable else {
                    purchaseStatus = .verificationFailed
                    return
                }
                let revoked = transaction.revocationDate != nil
                applyEntitlement(revoked ? .revoked : .unlocked)
                if revoked { purchaseStatus = .message(L("这笔购买已撤销。")) }
                await transaction.finish()
            case .success(.unverified(_, _)):
                applyEntitlement(.unverified)
            case .pending:
                if !isPro { purchaseStatus = .pending }
            case .userCancelled: break
            @unknown default: purchaseStatus = .message(L("请稍后再试。"))
            }
        } catch { purchaseStatus = .message(L("无法完成购买或恢复，请稍后重试。")) }
    }
}

struct PaywallView: View {
    @EnvironmentObject private var store: HouseStore
    @Environment(\.dismiss) private var dismiss

    private var price: String {
        if store.isDemo { return "US$3.99" }
        return store.product?.displayPrice ?? L("查看价格")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    Text(L("让每个房间都亮起来"))
                        .font(.system(.title, design: .rounded).weight(.heavy)).foregroundStyle(Palette.coral)
                        .multilineTextAlignment(.center)
                    RoomArt(template: "living", photo: nil, dirt: 0)
                        .aspectRatio(1.78, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .shineCard(7)
                        .accessibilityHidden(true)
                        .task { await ArtCache.preload([RoomAssets("living", compact: false).clean]) }
                    VStack(alignment: .leading, spacing: 16) {
                        benefit("house.fill", L("不限房间数量"))
                        benefit("rectangle.3.group.fill", L("全部桌面和锁屏小组件"))
                        benefit("person.2.fill", L("家人分工和记名"))
                        benefit("calendar.badge.checkmark", L("大扫除计划和月报图"))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .shineCard()
                    Text(L("免费版含 3 个房间、全部预设、撤销、备份导出和小号组件。"))
                        .font(.footnote).foregroundStyle(Palette.muted)
                    Button {
                        Task { await store.purchase(restore: false) }
                    } label: {
                        Text(LF("一次买断 · %@", price)).font(.headline)
                            .frame(maxWidth: .infinity).padding(.vertical, 9)
                    }
                    .buttonStyle(PrimaryButton())
                    .accessibilityIdentifier("unlock")
                    .disabled(store.purchasing)
                    Text(L("永久使用，无订阅")).font(.footnote).foregroundStyle(Palette.ink)
                    Button(L("恢复购买")) { Task { await store.purchase(restore: true) } }
                        .disabled(store.purchasing)
                    if store.purchasing { ProgressView() }
                    if let message = store.purchaseMessage { Text(message).font(.footnote) }
                }
                .frame(maxWidth: 520).padding(20).frame(maxWidth: .infinity)
            }
            .houseBackground()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark.circle.fill").font(.title2)
                            .foregroundStyle(Palette.muted)
                    }.accessibilityLabel(L("关闭")).accessibilityIdentifier("closePaywall")
                }
            }
        }
        .tint(store.accent)
        .onChange(of: store.isPro) { _, unlocked in if unlocked { dismiss() } }
        .task {
            if case .message? = store.purchaseStatus { store.purchaseStatus = nil }
            await store.loadPrice()
        }
    }

    private func benefit(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).foregroundStyle(store.accent).frame(width: 32)
            Text(text).font(.body.weight(.medium)).foregroundStyle(Palette.ink)
        }
    }
}
