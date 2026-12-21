//
//  SubscriptionSource.swift
//  Tilli
//
//  會員需要 App Store 提供的資料與動作。正式版是 `StoreKitSubscriptionSource`，測試用假來源。
//

import Foundation

enum PurchaseResult: Equatable {
    case success
    case cancelled
    /// 等待核准（例如「購買前詢問」）；核准後從 `changes()` 進來
    case pending
    case failed
}

/// 一次購買的回應；成功時帶著這筆訂閱的資料
enum PurchaseResponse: Equatable {
    case success(EntitlementSnapshot)
    case cancelled
    case pending
    case failed
}

/// 續訂細節的查詢結果
enum SubscriptionLookup: Equatable {
    case neverSubscribed
    case found(EntitlementSnapshot)
    case unavailable
}

@MainActor
protocol SubscriptionSource: AnyObject {
    /// 目前有效的訂閱（含寬限期、不含退款）
    func activeSubscription() async -> EntitlementSnapshot?
    /// 最近一筆訂閱的續訂細節（已取消、寬限期結束日、已到期、已退款）；可能很慢
    func renewalDetail() async -> SubscriptionLookup
    /// 讀不到時為空
    func plans() async -> [PaywallPlan]
    func isIntroOfferEligible() async -> Bool
    func purchase(planId: String) async -> PurchaseResponse
    /// 和 App Store 同步；使用者取消登入或連不上時回傳 false
    func sync() async -> Bool
    /// App 開著時的訂閱變動：續訂、退款、別台購買、核准、優惠碼兌換
    func changes() -> AsyncStream<EntitlementSnapshot>
    func showManageSubscriptions() async
    func presentOfferCodeRedeemSheet() async
}
