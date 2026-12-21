//
//  FeatureGate.swift
//  Tilli
//
//  「哪個功能要會員、現在能不能用」的唯一判斷。
//  只列要會員的功能；結帳、商品、場次、備份等免費功能不在列舉裡，也就不會被擋。
//  會員全部能用；不是會員時，看過廣告、通行還有效的那個功能能用。
//

import Foundation

enum MembershipFeature: CaseIterable, Identifiable {
    case backfill, voidTransaction, exportReport, productPerformance, salesAnalytics

    var id: Self { self }
}

enum FeatureGate {
    /// - Parameter passes: 看完廣告得到、還有效的通行
    static func isAllowed(_ feature: MembershipFeature, status: MembershipStatus, passes: Set<MembershipFeature>) -> Bool {
        status.isEntitled || passes.contains(feature)
    }

    /// 能不能看廣告換通行：確定不是會員才行；還沒讀到會員狀態時不行，避免會員看到廣告
    static func canWatchAd(status: MembershipStatus) -> Bool {
        !status.isEntitled && status != .unknown
    }
}

/// 傳給 ViewModel 的權限查詢；每次呼叫都讀當下的會員狀態與通行
struct FeatureAccess {
    let isAllowed: (MembershipFeature) -> Bool
    /// 寫入或匯出成功後呼叫：用掉看廣告得到的那一次；會員呼叫沒有作用
    var consume: (MembershipFeature) -> Void = { _ in }

    /// 全部拒絕：會員狀態還沒注入時用
    static let denied = FeatureAccess(isAllowed: { _ in false })

    static func live(status: @escaping () -> MembershipStatus, passes: @escaping () -> Set<MembershipFeature>,
                     consume: @escaping (MembershipFeature) -> Void) -> FeatureAccess {
        FeatureAccess(isAllowed: { FeatureGate.isAllowed($0, status: status(), passes: passes()) },
                      consume: { if !status().isEntitled { consume($0) } })
    }
}
