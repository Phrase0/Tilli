//
//  GoogleRewardedAdSource.swift
//  Tilli
//
//  唯一碰 GoogleMobileAds 的檔案：載入、播放兩種獎勵廣告。第一次載入時才啟動 SDK，所以會員不會啟動它。
//  改到這裡要在模擬器或實機手動看一次測試廣告。
//

import GoogleMobileAds

@MainActor
final class GoogleRewardedAdSource: RewardedAdSource {

    private enum LoadedAd {
        case rewarded(RewardedAd)
        case rewardedInterstitial(RewardedInterstitialAd)
    }

    private var isStarted = false
    private var caches: [AdFormat: AdCache<LoadedAd>] = [:]
    /// 正在載入的；同一種同時要兩次時共用同一個結果
    private var loading: [AdFormat: Task<Bool, Never>] = [:]
    /// 播放中的廣告；關閉後清掉
    private var presentation: AdPresentation?

    func load(_ format: AdFormat) async -> Bool {
        if caches[format]?.hasFresh(at: .now) == true { return true }
        if let task = loading[format] { return await task.value }
        startIfNeeded()
        let task = Task { await fetch(format) }
        loading[format] = task
        defer { loading[format] = nil }
        return await task.value
    }

    private func startIfNeeded() {
        guard !isStarted else { return }
        isStarted = true
        MobileAds.shared.start()
    }

    private func fetch(_ format: AdFormat) async -> Bool {
        let id = AdUnitID.id(for: format)
        do {
            let ad: LoadedAd
            switch format {
            case .rewarded: ad = .rewarded(try await RewardedAd.load(with: id, request: Request()))
            case .rewardedInterstitial: ad = .rewardedInterstitial(try await RewardedInterstitialAd.load(with: id, request: Request()))
            }
            caches[format, default: AdCache()].store(ad, at: .now)
            return true
        } catch {
            return false
        }
    }

    /// 從目前最上層的畫面蓋上去（付款、提示頁是疊在 sheet 上）
    func play(_ format: AdFormat) async -> AdPlayResult {
        guard presentation == nil, let ad = caches[format]?.take(at: .now) else { return .failed }
        let presentation = AdPresentation()
        self.presentation = presentation
        defer { self.presentation = nil }
        return await presentation.run {
            switch ad {
            case .rewarded(let ad):
                ad.fullScreenContentDelegate = presentation
                ad.present(from: nil) { presentation.hasEarned = true }
            case .rewardedInterstitial(let ad):
                ad.fullScreenContentDelegate = presentation
                ad.present(from: nil) { presentation.hasEarned = true }
            }
        }
    }
}

/// 一次播放：廣告關閉或播不出來時回報結果。廣告平台保證「已獲得獎勵」在關閉之前通知
@MainActor
private final class AdPresentation: NSObject, FullScreenContentDelegate {
    var hasEarned = false
    private var continuation: CheckedContinuation<AdPlayResult, Never>?

    func run(_ present: () -> Void) async -> AdPlayResult {
        await withCheckedContinuation {
            continuation = $0
            present()
        }
    }

    func adDidDismissFullScreenContent(_ ad: FullScreenPresentingAd) {
        finish(hasEarned ? .earned : .notFinished)
    }

    func ad(_ ad: FullScreenPresentingAd, didFailToPresentFullScreenContentWithError error: Error) {
        finish(.failed)
    }

    private func finish(_ result: AdPlayResult) {
        continuation?.resume(returning: result)
        continuation = nil
    }
}
