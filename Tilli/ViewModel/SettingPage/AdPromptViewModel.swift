//
//  AdPromptViewModel.swift
//  Tilli
//
//  看廣告的流程：檢查網路、問追蹤、載入、倒數、播放、發給通行。提示頁與鎖定頁共用：
//  一次型（作廢、補記帳、匯出）有提示頁，載好後倒數 5 秒自動播；計時型（商品績效、銷售分析）在鎖定頁按了就播，沒有提示頁。
//  看不了廣告時開付費牆並說明原因。離開、逾時或成為會員之後，晚到的廣告不會播，留給下一次。
//

import Foundation

@MainActor
final class AdPromptViewModel: ObservableObject {

    enum Phase: Equatable {
        case idle
        /// 檢查網路、問追蹤
        case preparing
        case loading
        /// 還剩幾秒
        case countdown(Int)
        case playing
        /// 付費牆疊在提示頁上，不倒數也不播
        case joining
        /// `showsAdHint`：說明開網路可以看廣告
        case paywall(showsAdHint: Bool)
    }

    private static let countdownSeconds = 5
    private static let loadLimitSeconds = 10

    @Published private(set) var phase: Phase = .idle {
        didSet {
            switch phase {
            case .preparing: secondsLeft = nil
            case .countdown(let seconds): secondsLeft = seconds
            default: break
            }
        }
    }
    /// 提示頁顯示的秒數；還在載入時為 nil。暫停、播放、視窗關閉的動畫中維持最後的數字
    private(set) var secondsLeft: Int?
    @Published private(set) var feature: MembershipFeature?
    /// 提示頁或付費牆的視窗開著；計時型只有付費牆會開視窗
    @Published private(set) var isPresented = false

    /// 視窗已經先被滑掉、廣告也看完：沒有視窗關閉可等，畫面要馬上接著做
    @Published private(set) var continuesWithoutWindow = false

    private let sleep: (Duration) async -> Void
    private var player: RewardedAdPlayer?
    private var passes: AdPassStore?
    private var status: () -> MembershipStatus = { .unknown }

    /// App 在前景；不在前景時不倒數、不播，等載入的時間也不算
    private var isActive = true
    /// 每次開始、離開、換階段加一；等待回來時編號不同就不再繼續
    private var attempt = 0
    /// 視窗關閉後要接著做的功能
    private var unlocked: MembershipFeature?
    /// 廣告開始播之後視窗被滑掉
    private var wasDismissedWhilePlaying = false

    init(sleep: @escaping (Duration) async -> Void = { try? await Task.sleep(for: $0) }) {
        self.sleep = sleep
    }

    /// 由 View 的 onAppear 注入廣告播放器、通行與會員狀態
    func updateDataManagers(player: RewardedAdPlayer, passes: AdPassStore, status: @escaping () -> MembershipStatus) {
        self.player = player
        self.passes = passes
        self.status = status
    }

    // MARK: - 畫面讀的狀態

    private var isRunning: Bool {
        switch phase {
        case .preparing, .loading, .countdown, .playing, .joining: return true
        case .idle, .paywall: return false
        }
    }

    /// 這個功能正在等廣告或播放中（鎖定頁的按鈕顯示轉圈）
    func isBusy(_ feature: MembershipFeature) -> Bool {
        isRunning && self.feature == feature
    }

    /// 提示頁上疊著付費牆
    var isJoining: Bool { phase == .joining }

    // MARK: - 開始

    /// 按下被擋住的功能。會員狀態還沒確認時不能看廣告，改開付費牆
    /// - Parameter isUsable: 看完馬上用得到；例如場次沒有東西可匯出時為 false，不播廣告
    func start(_ feature: MembershipFeature, isUsable: Bool = true) {
        guard !isRunning else { return }
        guard let player, isUsable, FeatureGate.canWatchAd(status: status()) else { return showPaywall(feature) }
        takeOverPlayer()
        self.feature = feature
        begin(feature, player: player)
    }

    private func begin(_ feature: MembershipFeature, player: RewardedAdPlayer) {
        unlocked = nil
        phase = .preparing
        let attempt = nextAttempt()
        Task { await run(feature, player: player, attempt: attempt) }
    }

    /// 付費牆，不提廣告：「成為會員」，或看了廣告也沒有用的時候
    func showPaywall(_ feature: MembershipFeature) {
        guard phase != .playing else { return }
        takeOverPlayer()
        self.feature = feature
        openPaywall(showsAdHint: false)
    }

    private func takeOverPlayer() {
        player?.takeOver(by: self) { [weak self] in self?.cancelWaiting() }
    }

    private func openPaywall(showsAdHint: Bool) {
        _ = nextAttempt()
        unlocked = nil
        phase = .paywall(showsAdHint: showsAdHint)
        isPresented = true
    }

    private func nextAttempt() -> Int {
        attempt += 1
        return attempt
    }

    // MARK: - 載入、倒數、播放

    private func run(_ feature: MembershipFeature, player: RewardedAdPlayer, attempt: Int) async {
        let canWatch = await player.prepare()
        guard attempt == self.attempt else { return }
        guard canWatch else { return openPaywall(showsAdHint: true) }

        phase = .loading
        let hasPrompt = feature.adReward == .once
        if hasPrompt { isPresented = true }
        let timeout = Task { [weak self, sleep] in
            var remaining = Self.loadLimitSeconds
            while remaining > 0 {
                await sleep(.seconds(1))
                guard !Task.isCancelled, let self, attempt == self.attempt else { return }
                if isActive { remaining -= 1 }
            }
            self?.openPaywall(showsAdHint: true)
        }
        let isLoaded = await player.load(feature.adReward.adFormat)
        timeout.cancel()
        guard attempt == self.attempt else { return }
        guard isLoaded else { return openPaywall(showsAdHint: true) }

        var remaining = hasPrompt ? Self.countdownSeconds : 0
        if remaining > 0 { phase = .countdown(remaining) }
        while remaining > 0 || !isActive {
            await sleep(.seconds(1))
            guard attempt == self.attempt else { return }
            guard isActive, remaining > 0 else { continue }
            remaining -= 1
            if remaining > 0 { phase = .countdown(remaining) }
        }
        await play(feature, player: player)
    }

    /// 倒數中按「觀看廣告」：馬上播
    func watchNow() {
        guard case .countdown = phase, let feature, let player else { return }
        _ = nextAttempt()
        Task { await play(feature, player: player) }
        phase = .playing
    }

    private func play(_ feature: MembershipFeature, player: RewardedAdPlayer) async {
        phase = .playing
        let result = await player.play(feature.adReward.adFormat)
        // 看廣告途中變成會員：有沒有看完都能用
        if status().isEntitled { return finish(unlocking: feature) }
        switch result {
        case .earned:
            passes?.grant(feature)
            finish(unlocking: feature)
        case .notFinished: finish(unlocking: nil)
        // 視窗已經被滑掉就不再跳出付費牆
        case .failed: wasDismissedWhilePlaying ? finish(unlocking: nil) : openPaywall(showsAdHint: true)
        }
    }

    // MARK: - 結束

    /// 關掉視窗。有視窗時才記下接著要做的事；計時型的內容自己會出現
    private func finish(unlocking feature: MembershipFeature?) {
        _ = nextAttempt()
        unlocked = isPresented || wasDismissedWhilePlaying ? feature : nil
        continuesWithoutWindow = wasDismissedWhilePlaying && feature != nil
        wasDismissedWhilePlaying = false
        // 付費牆關閉的動畫中維持付費牆的內容
        if case .paywall = phase {} else { phase = .idle }
        isPresented = false
    }

    /// 返回、付費牆關閉。成為會員後關閉的，接著做原本要做的事。播放中不處理，等廣告結果
    func close() {
        guard phase != .playing, isPresented || isRunning else { return }
        finish(unlocking: status().isEntitled ? feature : nil)
    }

    /// 視窗被滑掉。廣告剛好開始播時記下來，等廣告結果；其他時候等於「返回」
    func windowDismissed() {
        guard phase == .playing else { return close() }
        guard isPresented else { return }
        wasDismissedWhilePlaying = true
        isPresented = false
    }

    /// 還沒開視窗就離開頁面：不再等廣告，免得在別的頁面跳出來
    func cancelWaiting() {
        guard isRunning, !isPresented else { return }
        close()
    }

    /// 提示頁按「成為會員，跳過廣告」：付費牆疊在提示頁上
    func joinMembership() {
        guard isPresented, isRunning, phase != .playing else { return }
        _ = nextAttempt()
        phase = .joining
    }

    /// 疊在提示頁上的付費牆關閉：成為會員就整個關掉、接著做原本的動作；沒有就回到提示頁，重新載入、倒數
    func closeMembership() {
        guard isJoining, let feature, let player else { return }
        if status().isEntitled { return finish(unlocking: feature) }
        begin(feature, player: player)
    }

    /// 等廣告途中成為會員：不播了，直接進入功能。付費牆自己會關閉
    func membershipChanged() {
        guard status().isEntitled, isRunning, phase != .playing, let feature else { return }
        finish(unlocking: feature)
    }

    func setActive(_ isActive: Bool) {
        self.isActive = isActive
    }

    /// 視窗關閉後（或 `continuesWithoutWindow` 時）由畫面呼叫一次：能用的話接著做原本按的動作
    func takeUnlocked() -> MembershipFeature? {
        defer {
            unlocked = nil
            continuesWithoutWindow = false
        }
        return unlocked
    }
}
