//
//  MembershipStore.swift
//  Tilli
//
//  會員狀態的唯一持有者。狀態分兩段讀：先用目前有效的訂閱決定能不能用會員功能，
//  續訂細節（已取消、寬限期、曾經訂閱）在背景補，查很慢或查不到都不影響放行。
//  另外記住會員有效到哪天、有沒有取消續訂：讀不到訂閱時，到期前仍可使用（手機用民國曆等非西曆時，舊版 iOS 可能讀不到）。
//

import Foundation

@MainActor
final class MembershipStore: ObservableObject {

    @Published private(set) var status: MembershipStatus
    /// 讀不到時為空（付費牆顯示暫時無法取得價格）
    @Published private(set) var plans: [PaywallPlan] = []
    /// 還能不能用免費試用（一個 Apple ID 一次）
    @Published private(set) var isIntroOfferEligible = false

    private let source: SubscriptionSource
    private let defaults: UserDefaults
    private let now: () -> Date
    /// 從訂閱推導出的狀態；Debug 覆蓋不會動到它
    private var realStatus: MembershipStatus
    private var listener: Task<Void, Never>?
    private var expiryTask: Task<Void, Never>?
    private var detailTask: Task<Void, Never>?

    /// - Parameter status: 測試與預覽可直接指定；`.unknown` 時先看記住的到期日
    init(status: MembershipStatus = .unknown, source: SubscriptionSource? = nil,
         defaults: UserDefaults = .standard, now: @escaping () -> Date = { Date() }) {
        self.source = source ?? StoreKitSubscriptionSource()
        self.defaults = defaults
        self.now = now
        self.status = status
        realStatus = status
        if status == .unknown, let remembered = rememberedStatus {
            realStatus = remembered
            scheduleRefreshAtExpiry()
        }
        publishStatus()
    }

    deinit {
        listener?.cancel()
        expiryTask?.cancel()
        detailTask?.cancel()
    }

    /// 給 ViewModel 的權限查詢，每次都讀當下狀態
    var access: FeatureAccess {
        FeatureAccess.live(status: { [weak self] in
            MainActor.assumeIsolated { self?.status ?? .unknown }
        })
    }

    // MARK: - 讀狀態

    /// App 啟動時呼叫一次。狀態與方案各讀各的，其中一個慢不會卡住另一個
    func start() async {
        listenForChanges()
        async let status: Void = refreshStatus()
        await loadPlans()
        await status
    }

    /// 重新讀訂閱。啟動、回到前景、恢復購買、關閉訂閱管理、到期當下都會呼叫。
    /// 回來時「能不能用」已經更新；續訂細節在背景補
    func refreshStatus() async {
        use(active: await source.activeSubscription())
    }

    private func use(active: EntitlementSnapshot?) {
        if let active {
            let derived = MembershipStatus.derive(from: active, now: now())
            // 有效訂閱本身不知道有沒有取消續訂：同一期已經知道取消了就保留，等細節更新
            let isKnownCancelled = realStatus == .cancelledActive(until: active.expiration)
            apply(isKnownCancelled && derived.isEntitled ? realStatus : derived)
        } else if let remembered = rememberedStatus {
            if !realStatus.isEntitled { apply(remembered) }
        } else if validUntil != nil || realStatus.isEntitled || realStatus == .expired {
            apply(.expired)
        } else {
            apply(.none)
        }
        detailTask?.cancel()
        detailTask = Task { [weak self, source] in
            let detail = await source.renewalDetail()
            guard !Task.isCancelled else { return }
            self?.use(detail: detail, hasActive: active != nil)
            await self?.refreshIntroOffer()
        }
    }

    /// 細節只補充：已確認有效的訂閱、或還沒到記住的到期日時，不會因為細節而停止放行；例外是明確的退款
    private func use(detail: SubscriptionLookup, hasActive: Bool) {
        guard case .found(let snapshot) = detail else { return }
        if snapshot.phase == .revoked, !hasActive { forgetIfRefunded(snapshot) }
        let derived = MembershipStatus.derive(from: snapshot, now: now())
        let isStillValid = hasActive || (validUntil.map { $0 > now() } ?? false)
        if derived.isEntitled || !isStillValid { apply(derived) }
    }

    private func listenForChanges() {
        guard listener == nil else { return }
        listener = Task { [weak self, source] in
            for await change in source.changes() {
                await self?.handle(change)
            }
        }
    }

    private func handle(_ change: EntitlementSnapshot) async {
        if change.phase == .revoked { forgetIfRefunded(change) }
        if MembershipStatus.derive(from: change, now: now()).isEntitled {
            use(active: change)
        } else {
            await refreshStatus()
        }
    }

    private func apply(_ new: MembershipStatus) {
        realStatus = new
        if let end = new.validUntil, end > now() {
            validUntil = end
            defaults.set(new == .cancelledActive(until: end), forKey: Self.cancelledKey)
        }
        if new.isEntitled { isIntroOfferEligible = false }
        publishStatus()
        scheduleRefreshAtExpiry()
    }

    /// App 一直開著時到期不一定有通知：在到期時間重讀一次。
    /// 寬限期只讀到原本的到期日（已過）時，用記住的日期
    private func scheduleRefreshAtExpiry() {
        expiryTask?.cancel()
        expiryTask = nil
        guard realStatus.isEntitled,
              let seconds = [realStatus.validUntil, validUntil].compactMap({ $0?.timeIntervalSince(now()) }).first(where: { $0 > 0 })
        else { return }
        expiryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds + 1))
            guard !Task.isCancelled else { return }
            await self?.refreshStatus()
        }
    }

    // MARK: - 記住會員有效到哪天

    private static let validUntilKey = "membershipValidUntil"
    private static let cancelledKey = "membershipIsCancelled"

    private var validUntil: Date? {
        get { defaults.object(forKey: Self.validUntilKey) as? Date }
        set { defaults.set(newValue, forKey: Self.validUntilKey) }
    }

    /// 記住的那一期還沒過時的狀態；已過或沒記住時為 nil
    private var rememberedStatus: MembershipStatus? {
        guard let end = validUntil, end > now() else { return nil }
        return defaults.bool(forKey: Self.cancelledKey) ? .cancelledActive(until: end) : .member(renewsAt: end)
    }

    /// 退款的是記住的那一期（或更新的）才停止；更早的退款不影響現在的訂閱
    private func forgetIfRefunded(_ refunded: EntitlementSnapshot) {
        if let end = validUntil, refunded.expiration >= end { validUntil = min(end, now()) }
    }

    // MARK: - 方案

    /// 方案還沒讀到時再讀一次（打開付費牆時，例如啟動時沒有網路）
    func loadPlansIfNeeded() async {
        if plans.isEmpty { await loadPlans() }
    }

    private func loadPlans() async {
        plans = await source.plans()
        await refreshIntroOffer()
    }

    private func refreshIntroOffer() async {
        let isEligible = await source.isIntroOfferEligible()
        isIntroOfferEligible = isEligible && !realStatus.isEntitled
    }

    // MARK: - 動作

    func purchase(_ plan: PaywallPlan) async -> PurchaseResult {
        switch await source.purchase(planId: plan.id) {
        case .success(let snapshot):
            use(active: snapshot)
            return .success
        case .cancelled: return .cancelled
        case .pending: return .pending
        case .failed: return .failed
        }
    }

    /// 和 App Store 同步後重讀；使用者取消登入或連不上時回傳 false
    func restore() async -> Bool {
        guard await source.sync() else { return false }
        await refreshStatus()
        return true
    }

    func openManageSubscriptions() async {
        await source.showManageSubscriptions()
        await refreshStatus()
    }

    func presentOfferCodeRedeemSheet() async {
        await source.presentOfferCodeRedeemSheet()
        await refreshStatus()
    }

    // MARK: - 發布狀態

    private func publishStatus() {
        var new = realStatus
        #if DEBUG
        if let debugOverride { new = debugOverride.status(now: now()) }
        #endif
        if new != status { status = new }
    }

    #if DEBUG
    private static let debugKey = "debugMembershipStatus"

    /// 手動測試用：有值時蓋過真正的狀態（設定頁最下方切換），只有 Debug 建置有
    var debugOverride: DebugMembershipStatus? {
        get { defaults.string(forKey: Self.debugKey).flatMap(DebugMembershipStatus.init(rawValue:)) }
        set {
            objectWillChange.send()
            defaults.set(newValue?.rawValue, forKey: Self.debugKey)
            publishStatus()
        }
    }
    #endif
}

#if DEBUG
/// 設定頁測試區可選的會員狀態
enum DebugMembershipStatus: String, CaseIterable, Identifiable {
    case none, trial, member, cancelledActive, gracePeriod, expired

    var id: Self { self }

    func status(now: Date) -> MembershipStatus {
        let end = now.addingTimeInterval(5 * 86_400)
        switch self {
        case .none: return .none
        case .trial: return .trial(until: end)
        case .member: return .member(renewsAt: end)
        case .cancelledActive: return .cancelledActive(until: end)
        case .gracePeriod: return .gracePeriod(until: end)
        case .expired: return .expired
        }
    }
}
#endif
