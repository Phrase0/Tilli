//
//  PaywallViewModel.swift
//  Tilli
//
//  付費牆：選哪個方案、省多少 %、按鈕與價格說明用哪個字串、購買與恢復後的提示。
//  方案與試用資格由 View 從 `MembershipStore` 傳入。
//

import Foundation

/// 購買、恢復後要告訴使用者的事
enum PaywallNotice: Identifiable {
    case purchasePending, purchaseFailed, restored, nothingToRestore, restoreFailed

    var id: Self { self }

    static func afterRestore(succeeded: Bool, isEntitled: Bool) -> PaywallNotice {
        guard succeeded else { return .restoreFailed }
        return isEntitled ? .restored : .nothingToRestore
    }

    var messageKey: String {
        switch self {
        case .purchasePending: return "paywallPurchasePending" // 購買等待核准中，核准後會自動成為會員。
        case .purchaseFailed: return "paywallPurchaseFailed" // 沒有完成訂閱，請稍後再試。
        case .restored: return "paywallRestored" // 已恢復會員。
        case .nothingToRestore: return "paywallNothingToRestore" // 這個 Apple ID 沒有有效的訂閱。
        case .restoreFailed: return "paywallRestoreFailed" // 沒有完成恢復，請確認網路後再試。
        }
    }
}

@MainActor
final class PaywallViewModel: ObservableObject {

    @Published var selectedPeriod: PaywallPlan.Period = .year
    @Published var notice: PaywallNotice?
    /// 購買或恢復進行中：按鈕停用，避免連點
    @Published var isWorking = false

    @Published private var plans: [PaywallPlan] = []
    @Published private var isIntroOfferEligible = false

    init(plans: [PaywallPlan] = [], isIntroOfferEligible: Bool = false) {
        update(plans: plans, isIntroOfferEligible: isIntroOfferEligible)
    }

    func update(plans: [PaywallPlan], isIntroOfferEligible: Bool) {
        self.plans = plans
        self.isIntroOfferEligible = isIntroOfferEligible
        if selectedPlan == nil, let only = plans.first { selectedPeriod = only.period }
    }

    var selectedPlan: PaywallPlan? { plan(selectedPeriod) }

    private func plan(_ period: PaywallPlan.Period) -> PaywallPlan? {
        plans.first { $0.period == period }
    }

    /// 選好方案、確定會員狀態、沒有正在處理的購買才能按
    func canPurchase(status: MembershipStatus) -> Bool {
        selectedPlan != nil && !isWorking && status != .unknown
    }

    /// 年費比 12 個月的月費省多少 %；缺任一方案或沒有比較便宜時為 nil
    var savingsPercent: Int? {
        guard let month = plan(.month), let year = plan(.year), month.price > 0 else { return nil }
        let ratio = MoneyHelper.divide(year.price, MoneyHelper.multiply(month.price, 12))
        let percent = MoneyHelper.roundDown(
            MoneyHelper.add(MoneyHelper.multiply(MoneyHelper.subtract(1, ratio), 100), 0.5), scale: 0)
        let value = NSDecimalNumber(decimal: percent).intValue
        return value > 0 ? value : nil
    }

    var primaryButtonTitleKey: String {
        isIntroOfferEligible
            ? "paywallStartTrial" // 開始 7 天免費試用
            : "paywallSubscribe" // 訂閱
    }

    /// 價格說明（帶一個價格參數）
    var priceFootnoteKey: String {
        switch (selectedPeriod, isIntroOfferEligible) {
        case (.month, true): return "paywallTrialThenMonthly" // 免費試用 7 天，之後每月 %@
        case (.month, false): return "paywallMonthly" // 每月 %@
        case (.year, true): return "paywallTrialThenYearly" // 免費試用 7 天，之後每年 %@
        case (.year, false): return "paywallYearly" // 每年 %@
        }
    }

    /// 自動續訂說明
    var renewalNoteKey: String {
        isIntroOfferEligible
            ? "paywallRenewalNoteTrial" // 在試用結束的 24 小時前取消就不會扣款…
            : "paywallRenewalNote" // 訂閱會自動續訂…
    }

    /// 取消購買不提示；成功時付費牆會自己關閉
    func finishPurchase(_ result: PurchaseResult) {
        switch result {
        case .success, .cancelled: notice = nil
        case .pending: notice = .purchasePending
        case .failed: notice = .purchaseFailed
        }
    }
}
