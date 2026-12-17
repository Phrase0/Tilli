//
//  RewardedAdSource.swift
//  Tilli
//
//  看廣告需要廣告平台提供的動作。正式版是 `GoogleRewardedAdSource`，測試用假來源。
//

import Foundation

enum AdFormat: CaseIterable {
    /// 使用者按按鈕才播
    case rewarded
    /// 提示頁倒數完自動播；只有這種廣告允許自動播
    case rewardedInterstitial
}

extension AdReward {
    /// 一次型有提示頁倒數，計時型在鎖定頁按按鈕
    var adFormat: AdFormat {
        switch self {
        case .once: return .rewardedInterstitial
        case .timed: return .rewarded
        }
    }
}

enum AdPlayResult: Equatable {
    /// 廣告平台通知已獲得獎勵
    case earned
    /// 中途關掉
    case notFinished
    /// 播不出來
    case failed
}

@MainActor
protocol RewardedAdSource: AnyObject {
    /// 載入一支；已經有還沒過期的就直接回傳 true
    func load(_ format: AdFormat) async -> Bool
    /// 播載好的那一支；廣告關閉後才回傳
    func play(_ format: AdFormat) async -> AdPlayResult
}
