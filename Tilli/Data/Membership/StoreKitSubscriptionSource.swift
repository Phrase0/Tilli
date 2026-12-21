//
//  StoreKitSubscriptionSource.swift
//  Tilli
//
//  唯一碰 StoreKit 的地方：把 App Store 的交易轉成 `EntitlementSnapshot`，不做會員判斷。
//  改到這裡要用 `StoreKit/Tilli.storekit` 在 Xcode 手動測購買流程。
//

import StoreKit
import UIKit

@MainActor
final class StoreKitSubscriptionSource: SubscriptionSource {

    private static let productIds = [MembershipProductID.monthly, MembershipProductID.yearly]
    private var products: [String: Product] = [:]

    // MARK: - 讀訂閱

    func activeSubscription() async -> EntitlementSnapshot? {
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result, Self.productIds.contains(transaction.productID),
                  var snapshot = EntitlementSnapshot(transaction) else { continue }
            // 仍列為有效、但已過到期日 → 寬限期
            if snapshot.phase == .subscribed, snapshot.expiration <= Date() { snapshot.phase = .inGracePeriod }
            return snapshot
        }
        return nil
    }

    func renewalDetail() async -> SubscriptionLookup {
        var latest: Transaction?
        for id in Self.productIds {
            guard let result = await Transaction.latest(for: id) else { continue }
            guard case .verified(let transaction) = result else { return .unavailable }
            if transaction.purchaseDate > latest?.purchaseDate ?? .distantPast { latest = transaction }
        }
        guard let latest else {
            return Self.canTrustEmptyHistory(calendar: Calendar.current.identifier, readsAllCalendars: Self.readsAllCalendars)
                ? .neverSubscribed : .unavailable
        }
        guard let groupId = latest.subscriptionGroupID,
              let statuses = try? await Product.SubscriptionInfo.status(for: groupId) else { return .unavailable }
        let found = statuses.compactMap(EntitlementSnapshot.init(status:))
        guard let best = found.first(where: { $0.phase == .subscribed || $0.phase == .inGracePeriod }) ?? found.first
        else { return .unavailable }
        return .found(best)
    }

    /// 沒有任何紀錄時，能不能當成這個 Apple ID 沒訂閱過。iOS 26.5 以前，手機用非西曆時可能讀不到訂閱
    static func canTrustEmptyHistory(calendar: Calendar.Identifier, readsAllCalendars: Bool) -> Bool {
        readsAllCalendars || calendar == .gregorian || calendar == .iso8601
    }

    private static var readsAllCalendars: Bool {
        if #available(iOS 26.5, *) { return true }
        return false
    }

    func changes() -> AsyncStream<EntitlementSnapshot> {
        AsyncStream { continuation in
            let task = Task {
                for await update in Transaction.updates {
                    guard case .verified(let transaction) = update else { continue }
                    await transaction.finish()
                    if Self.productIds.contains(transaction.productID), let snapshot = EntitlementSnapshot(transaction) {
                        continuation.yield(snapshot)
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - 方案與購買

    func plans() async -> [PaywallPlan] {
        guard let loaded = try? await Product.products(for: Self.productIds) else { return [] }
        products = Dictionary(loaded.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return Self.productIds.compactMap { id in
            products[id].map {
                PaywallPlan(id: id, period: id == MembershipProductID.yearly ? .year : .month,
                            displayPrice: $0.displayPrice, price: $0.price, priceFormat: $0.priceFormatStyle)
            }
        }
    }

    func isIntroOfferEligible() async -> Bool {
        guard let subscription = products.values.compactMap(\.subscription).first(where: { $0.introductoryOffer != nil })
        else { return false }
        return await subscription.isEligibleForIntroOffer
    }

    func purchase(planId: String) async -> PurchaseResponse {
        guard let product = products[planId], let result = try? await product.purchase() else { return .failed }
        switch result {
        case .success(.verified(let transaction)):
            await transaction.finish()
            return EntitlementSnapshot(transaction).map(PurchaseResponse.success) ?? .failed
        case .success(.unverified): return .failed
        case .userCancelled: return .cancelled
        case .pending: return .pending
        @unknown default: return .failed
        }
    }

    func sync() async -> Bool {
        (try? await AppStore.sync()) != nil
    }

    // MARK: - App Store 的視窗

    /// iOS 的訂閱管理（取消、換方案都在那裡）
    func showManageSubscriptions() async {
        guard let scene = Self.activeScene else { return }
        try? await AppStore.showManageSubscriptions(in: scene)
    }

    /// 優惠碼兌換；兌換後的訂閱從 `changes()` 進來
    func presentOfferCodeRedeemSheet() async {
        guard let scene = Self.activeScene else { return }
        try? await AppStore.presentOfferCodeRedeemSheet(in: scene)
    }

    private static var activeScene: UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    }
}

private extension EntitlementSnapshot {
    /// 單看交易本身：不知道有沒有取消續訂，先當會續訂
    init?(_ transaction: Transaction) {
        guard let expiration = transaction.expirationDate else { return nil }
        self.init(expiration: expiration, isInTrial: transaction.offer?.type == .introductory, willAutoRenew: true,
                  phase: transaction.revocationDate == nil ? .subscribed : .revoked)
    }

    init?(status: Product.SubscriptionInfo.Status) {
        guard case .verified(let transaction) = status.transaction, var snapshot = Self(transaction) else { return nil }
        snapshot.phase = RenewalPhase(status.state)
        if case .verified(let renewal) = status.renewalInfo {
            snapshot.willAutoRenew = renewal.willAutoRenew
            if status.state == .inGracePeriod, let graceEnd = renewal.gracePeriodExpirationDate {
                snapshot.expiration = graceEnd
            }
        }
        self = snapshot
    }
}

private extension RenewalPhase {
    init(_ state: Product.SubscriptionInfo.RenewalState) {
        switch state {
        case .subscribed: self = .subscribed
        case .inGracePeriod: self = .inGracePeriod
        case .inBillingRetryPeriod: self = .inBillingRetry
        case .revoked: self = .revoked
        default: self = .expired
        }
    }
}
