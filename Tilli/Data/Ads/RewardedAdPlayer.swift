//
//  RewardedAdPlayer.swift
//  Tilli
//
//  App 唯一一份廣告播放器：包住廣告來源、追蹤詢問與網路檢查，預先載入的廣告各頁共用。
//  順序固定：有網路 → 問過追蹤 → 才載入。什麼時候播由 `AdPromptViewModel` 決定。
//

import Foundation

@MainActor
final class RewardedAdPlayer: ObservableObject {

    private let source: RewardedAdSource
    private let tracking: TrackingPermission
    private let isOnline: () async -> Bool
    /// 正在用播放器的入口，以及叫它停止等待的方法
    private var current: (owner: ObjectIdentifier, stopWaiting: () -> Void)?

    init(source: RewardedAdSource? = nil, tracking: TrackingPermission? = nil,
         isOnline: @escaping () async -> Bool = NetworkStatus.isOnline) {
        self.source = source ?? GoogleRewardedAdSource()
        self.tracking = tracking ?? AppTrackingPermission()
        self.isOnline = isOnline
    }

    /// 同時只服務一個入口：後按的開始時，前一個停止等待，免得兩支廣告互撞或蓋在別的視窗上
    func takeOver(by owner: AnyObject, stopWaiting: @escaping () -> Void) {
        let id = ObjectIdentifier(owner)
        if let current, current.owner != id { current.stopWaiting() }
        current = (id, stopWaiting)
    }

    /// 要看廣告之前呼叫；還沒問過追蹤就先問。沒有網路時回傳 false，也不問
    func prepare() async -> Bool {
        guard await isOnline() else { return false }
        if !tracking.isDecided { await tracking.request() }
        return true
    }

    func load(_ format: AdFormat) async -> Bool {
        await source.load(format)
    }

    func play(_ format: AdFormat) async -> AdPlayResult {
        await source.play(format)
    }

    /// 進場次工作區時先載好。只給確定不是會員、而且問過追蹤的人；其他人完全不碰廣告平台
    func preload(status: MembershipStatus) async {
        guard FeatureGate.canWatchAd(status: status), tracking.isDecided else { return }
        for format in AdFormat.allCases { _ = await source.load(format) }
    }
}
