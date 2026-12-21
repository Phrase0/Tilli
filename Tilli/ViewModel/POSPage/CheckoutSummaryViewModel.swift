//
//  CheckoutSummaryViewModel.swift
//  Tilli
//
//  Created by Peiyun on 2026/9/3.
//

import Foundation

/// 進付款頁當下的定價快照：付款頁的 VM 只用這一份，之後購物車變動不影響已開的付款頁
struct PaymentSnapshot {
    let items: [SummaryItemModel]
    let bundleDeductions: [RevenueAllocator.BundleDeduction]
    let discounts: [AppliedDiscount]
    let total: Decimal
    /// 補記帳時的實際發生時間；nil 表示現在
    let occurredAt: Date?
}

class CheckoutSummaryViewModel: ObservableObject {

    enum PaymentDestination {
        case cash
        case ePayment
    }

    @Published var navigateToCashPayment = false
    @Published var navigateToEPayment = false
    @Published var showDateWarning = false
    @Published var dateWarningMessage = ""

    @Published var isBackdatedMode = false
    @Published var backdatedDate = Date()
    @Published var backdatedDateRange: ClosedRange<Date>?
    /// 按下付款方式時的定價快照，交給付款頁
    @Published private(set) var paymentSnapshot: PaymentSnapshot?

    /// 「現在」的基準，測試時注入
    var now: () -> Date = Date.init

    var occurredAtValue: Date? {
        isBackdatedMode ? backdatedDate : nil
    }

    private func calculateBackdatedDateRange(for event: EventModel) -> ClosedRange<Date> {
        let calendar = Calendar.current
        let startOfEventDate = calendar.startOfDay(for: event.startDate)
        let now = now()

        let endDate: Date
        if let eventEndDate = event.endDate {
            let endOfEventEndDate = calendar.date(bySettingHour: 23, minute: 59, second: 59, of: eventEndDate) ?? eventEndDate
            endDate = min(endOfEventEndDate, now)
        } else {
            endDate = now
        }

        return startOfEventDate...endDate
    }

    /// 場次開始日當天起才有補記帳；還沒開始的場次沒有過去的日期可選
    func isBackfillAvailable(for event: EventModel) -> Bool {
        Calendar.current.startOfDay(for: event.startDate) <= now()
    }

    /// 開關補記帳。場次還沒開始時不動作。打開需要會員：不能用時不打開，回傳被擋的功能；關掉永遠可以。
    func toggleBackdatedMode(for event: EventModel, access: FeatureAccess) -> MembershipFeature? {
        guard !isBackdatedMode else {
            isBackdatedMode = false
            return nil
        }
        guard isBackfillAvailable(for: event) else { return nil }
        guard access.isAllowed(.backfill) else { return .backfill }
        isBackdatedMode = true

        let range = calculateBackdatedDateRange(for: event)
        backdatedDateRange = range

        let now = now()
        backdatedDate = range.contains(now) ? now : range.upperBound
        return nil
    }

    /// 進付款頁時才把定價拆成寫入用的列（含套餐／組合差額），連同補記帳日期交給付款 VM
    func makePaymentSnapshot(pricing: CartPricing, categoryName: (UUID) -> String) -> PaymentSnapshot {
        let summary = pricing.summaryItems(categoryName: categoryName, timestamp: now())
        return PaymentSnapshot(
            items: summary.items,
            bundleDeductions: summary.bundleDeductions,
            discounts: pricing.discounts,
            total: pricing.total,
            occurredAt: occurredAtValue
        )
    }

    /// 按下付款方式：先存下定價快照，再檢查日期、通過才導頁
    func checkout(pricing: CartPricing, categoryName: (UUID) -> String, event: EventModel, destination: PaymentDestination) {
        paymentSnapshot = makePaymentSnapshot(pricing: pricing, categoryName: categoryName)
        attemptCheckout(for: event, destination: destination)
    }

    /// 驗證交易日期是否落在場次範圍內，通過才設定導頁旗標
    func attemptCheckout(for event: EventModel, destination: PaymentDestination) {
        let dateToValidate = isBackdatedMode ? backdatedDate : now()
        if let violation = EventDateRules.validateTransactionDate(dateToValidate, in: event) {
            dateWarningMessage = violation.message(for: event)
            showDateWarning = true
            return
        }

        switch destination {
        case .cash:
            navigateToCashPayment = true
        case .ePayment:
            navigateToEPayment = true
        }
    }
}
