//
//  FeatureGate.swift
//  Tilli
//
//  「哪個功能要會員、現在能不能用」的唯一判斷。
//  只列要會員的功能；結帳、商品、場次、備份等免費功能不在列舉裡，也就不會被擋。
//  第 5 批的廣告暫時放行在 `FeatureGate.isAllowed` 加輸入，不要在別處另外判斷。
//

import Foundation

enum MembershipFeature: CaseIterable, Identifiable {
    case backfill, voidTransaction, exportReport, productPerformance, salesAnalytics

    var id: Self { self }
}

enum FeatureGate {
    static func isAllowed(_ feature: MembershipFeature, status: MembershipStatus) -> Bool {
        status.isEntitled
    }
}

/// 傳給 ViewModel 的權限查詢；每次呼叫都讀當下的會員狀態
struct FeatureAccess {
    let isAllowed: (MembershipFeature) -> Bool

    /// 全部拒絕：會員狀態還沒注入時用
    static let denied = FeatureAccess(isAllowed: { _ in false })

    static func live(status: @escaping () -> MembershipStatus) -> FeatureAccess {
        FeatureAccess(isAllowed: { FeatureGate.isAllowed($0, status: status()) })
    }
}
