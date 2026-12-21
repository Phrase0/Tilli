//
//  AdUnitID.swift
//  Tilli
//
//  廣告編號，集中在這裡；App ID 在 Info.plist 的 `GADApplicationIdentifier`。
//  Debug 一律用 Google 公開的測試編號：測試時點到正式廣告，帳號可能被停用。
//

import Foundation

enum AdUnitID {
    private static let testRewarded = "ca-app-pub-3940256099942544/1712485313"
    private static let testRewardedInterstitial = "ca-app-pub-3940256099942544/6978759866"

    #if DEBUG
    private static let rewarded = testRewarded
    private static let rewardedInterstitial = testRewardedInterstitial
    #else
    /// 測試編號：上架前換成 AdMob 的正式編號
    private static let rewarded = testRewarded
    private static let rewardedInterstitial = testRewardedInterstitial
    #endif

    static func id(for format: AdFormat) -> String {
        switch format {
        case .rewarded: return rewarded
        case .rewardedInterstitial: return rewardedInterstitial
        }
    }
}
