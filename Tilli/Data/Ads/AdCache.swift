//
//  AdCache.swift
//  Tilli
//
//  載好、還沒播的一支廣告。廣告平台規定一小時過期，過期的不能播。
//

import Foundation

struct AdCache<Ad> {
    private static var lifetime: Duration { .seconds(3600) }

    private var ad: Ad?
    private var loadedAt: ContinuousClock.Instant?

    mutating func store(_ ad: Ad, at now: ContinuousClock.Instant) {
        self.ad = ad
        loadedAt = now
    }

    func hasFresh(at now: ContinuousClock.Instant) -> Bool {
        guard ad != nil, let loadedAt else { return false }
        return loadedAt.duration(to: now) < Self.lifetime
    }

    /// 拿出來播；一支只能播一次，過期時為 nil
    mutating func take(at now: ContinuousClock.Instant) -> Ad? {
        defer { ad = nil; loadedAt = nil }
        return hasFresh(at: now) ? ad : nil
    }
}
