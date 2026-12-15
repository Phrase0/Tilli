//
//  RecentlyDeleted.swift
//  Tilli
//
//  「最近刪除」的時間規則：刪除未滿 30 天會列出、可復原；滿 30 天在啟動時永久刪除
//  （場次與底下所有資料硬刪除，只留刪除紀錄，見 `EventPurge`）。
//

import Foundation

enum RecentlyDeleted {

    static let days = 30

    private static let secondsPerDay: TimeInterval = 24 * 60 * 60

    /// 未滿 30 天：列在「最近刪除」、可復原
    static func isRestorable(deletedAt: Date, now: Date) -> Bool {
        !isExpired(deletedAt: deletedAt, now: now)
    }

    /// 已滿 30 天：永久刪除
    static func isExpired(deletedAt: Date, now: Date) -> Bool {
        now.timeIntervalSince(deletedAt) >= TimeInterval(days) * secondsPerDay
    }

    /// 距離永久移除還剩幾天（刪除當天為 30，最少為 0）
    static func daysRemaining(deletedAt: Date, now: Date) -> Int {
        let elapsedDays = Int(max(0, now.timeIntervalSince(deletedAt)) / secondsPerDay)
        return max(0, days - elapsedDays)
    }
}
