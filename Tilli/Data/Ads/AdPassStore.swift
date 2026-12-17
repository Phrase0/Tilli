//
//  AdPassStore.swift
//  Tilli
//
//  看完廣告得到的通行，唯一持有者。只放在記憶體，關掉 App 就沒了。
//  每個功能分開：一次型用掉就沒了、不累積；計時型用不受手機時鐘影響的計時，離開頁面或切到其他 App 照樣走。
//  只記「有沒有通行」，能不能用由 `FeatureGate` 判斷。
//

import Foundation

@MainActor
final class AdPassStore: ObservableObject {

    /// 有通行的功能；發給、用掉、到期時變動，讓畫面重畫
    @Published private(set) var active: Set<MembershipFeature> = []

    private let now: () -> ContinuousClock.Instant
    /// 計時型的到期時間
    private var deadlines: [MembershipFeature: ContinuousClock.Instant] = [:]
    private var expiryTask: Task<Void, Never>?

    init(now: @escaping () -> ContinuousClock.Instant = { .now }) {
        self.now = now
    }

    deinit { expiryTask?.cancel() }

    /// 當下有效的通行；剛到期、畫面還沒更新時也不算
    var current: Set<MembershipFeature> {
        active.filter { feature in deadlines[feature].map { $0 > now() } ?? true }
    }

    /// 看完廣告時發給；計時型再看一次就重新算
    func grant(_ feature: MembershipFeature) {
        if case .timed(let duration) = feature.adReward { deadlines[feature] = now() + duration }
        active.insert(feature)
        scheduleExpiry()
    }

    /// 用掉一次型的通行；計時型只看時間，不會被用掉
    func consume(_ feature: MembershipFeature) {
        guard feature.adReward == .once, active.contains(feature) else { return }
        active.remove(feature)
    }

    /// 計時型還剩多久；沒有通行、已到期或不是計時型時為 nil
    func remaining(_ feature: MembershipFeature) -> Duration? {
        guard let deadline = deadlines[feature], deadline > now() else { return nil }
        return now().duration(to: deadline)
    }

    private func scheduleExpiry() {
        expiryTask?.cancel()
        expiryTask = nil
        guard let next = deadlines.values.min() else { return }
        expiryTask = Task { [weak self] in
            try? await Task.sleep(until: next, clock: .continuous)
            guard !Task.isCancelled else { return }
            self?.removeExpired()
        }
    }

    private func removeExpired() {
        let expired = deadlines.filter { $0.value <= now() }.map(\.key)
        expired.forEach { deadlines[$0] = nil }
        active.subtract(expired)
        scheduleExpiry()
    }
}
