//
//  AdReward.swift
//  Tilli
//
//  每個會員功能看完一支廣告得到什麼：用一次，或看一段時間。
//

import Foundation

enum AdReward: Equatable {
    /// 用一次：寫入或匯出成功才用掉
    case once
    /// 從看完開始算，時間到就結束
    case timed(Duration)
}

extension MembershipFeature {
    var adReward: AdReward {
        switch self {
        case .backfill, .voidTransaction, .exportReport: return .once
        case .productPerformance, .salesAnalytics: return .timed(.seconds(300))
        }
    }
}
