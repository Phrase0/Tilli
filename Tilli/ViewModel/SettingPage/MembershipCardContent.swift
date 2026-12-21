//
//  MembershipCardContent.swift
//  Tilli
//
//  會員卡與會員管理頁依會員狀態顯示什麼：標籤、說明、按鈕、到期或續訂日，以及點了進付費牆還是會員管理頁。
//

import Foundation

struct MembershipCardContent {
    let pillKey: String?
    let message: String
    let buttonKey: String
    /// true = 進付費牆（墨黑按鈕）；false = 進會員管理頁（次要按鈕）
    let opensPaywall: Bool
    /// 會員管理頁的日期列；沒有日期可顯示時兩個都是 nil
    let dateTitleKey: String?
    let dateText: String?

    init(status: MembershipStatus, now: Date = Date()) {
        func text(_ date: Date) -> String { DateFormatter.standardDate.string(from: date) }
        opensPaywall = !status.isEntitled
        switch status {
        case .trial(let end):
            dateTitleKey = "membershipDateTrialEnds" // 試用結束
            dateText = text(end)
        case .member(let end):
            dateTitleKey = "membershipDateRenews" // 下次扣款
            dateText = text(end)
        case .cancelledActive(let end), .gracePeriod(let end):
            dateTitleKey = "membershipDateEnds" // 結束日
            dateText = text(end)
        // 確認續訂中的日期是緩衝結束，不是到期或續訂日，不顯示
        case .unknown, .none, .confirmingRenewal, .expired:
            dateTitleKey = nil
            dateText = nil
        }
        switch status {
        case .unknown:
            pillKey = nil
            message = String.localized("membershipChecking") // 正在確認會員狀態
            buttonKey = "membershipLearnMore" // 了解會員
        case .none:
            pillKey = nil
            message = String.localized("membershipJoinHint") // 成為會員，免費試用 7 天
            buttonKey = "membershipLearnMore" // 了解會員
        case .trial(let end):
            pillKey = "membershipPillTrial" // 試用中
            message = String.localized("membershipTrialLeft \(Self.daysLeft(until: end, now: now))") // 還剩 %lld 天
            buttonKey = "membershipManage" // 管理會員
        case .member(let end):
            pillKey = "membershipPillMember" // 會員
            message = String.localized("membershipRenewsOn \(text(end))") // 下次續訂 %@
            buttonKey = "membershipManage" // 管理會員
        case .confirmingRenewal:
            pillKey = "membershipPillMember" // 會員
            message = String.localized("membershipConfirmingRenewal") // 正在確認續訂，連上網路後會更新
            buttonKey = "membershipManage" // 管理會員
        case .cancelledActive(let end):
            pillKey = "membershipPillEnding" // 將結束
            message = String.localized("membershipEndsOn \(text(end))") // %@ 結束，到期前照常使用
            buttonKey = "membershipResubscribe" // 重新訂閱
        case .gracePeriod:
            pillKey = "membershipPillPayment" // 需更新付款
            message = String.localized("membershipPaymentIssue") // 付款失敗，請到 Apple ID 更新付款方式
            buttonKey = "membershipManageSubscription" // 管理訂閱
        case .expired:
            pillKey = "membershipPillExpired" // 已結束
            message = String.localized("membershipExpiredHint") // 你的資料都還在，重新訂閱即可使用
            buttonKey = "membershipResubscribe" // 重新訂閱
        }
    }

    /// 不足一天算一天
    static func daysLeft(until end: Date, now: Date) -> Int {
        max(1, Int((end.timeIntervalSince(now) / 86_400).rounded(.up)))
    }
}
