//
//  RecentlyDeleted.swift
//  Tilli
//
//  「最近刪除」的時間規則：刪除未滿 30 天會列出、可復原；滿 30 天不再列出，圖片也在啟動時清掉
//  （文字資料的 tombstone 永遠保留）。
//  場次底下的商品、套餐跟著場次走同一條規則：套餐照片（`imageData`）和商品圖片一起清。
//

import Foundation

enum RecentlyDeleted {

    static let days = 30

    private static let secondsPerDay: TimeInterval = 24 * 60 * 60

    /// 未滿 30 天：列在「最近刪除」、可復原
    static func isRestorable(deletedAt: Date, now: Date) -> Bool {
        !isImageExpired(deletedAt: deletedAt, now: now)
    }

    /// 已滿 30 天：可清掉圖片
    static func isImageExpired(deletedAt: Date, now: Date) -> Bool {
        now.timeIntervalSince(deletedAt) >= TimeInterval(days) * secondsPerDay
    }

    /// 距離永久移除還剩幾天（刪除當天為 30，最少為 0）
    static func daysRemaining(deletedAt: Date, now: Date) -> Int {
        let elapsedDays = Int(max(0, now.timeIntervalSince(deletedAt)) / secondsPerDay)
        return max(0, days - elapsedDays)
    }
}
