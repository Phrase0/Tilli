//
//  SharedEventRegistry.swift
//  Tilli
//
//  「共用中的場次」紀錄：這台匯出或匯入過某個場次，記下場次 id → 最後一次的時間。
//  只存 UserDefaults，不寫進場次資料、不進備份。
//

import Foundation

enum SharedEventRegistry {

    private static func key(_ eventId: UUID) -> String {
        "sharedEvent.lastSharedAt.\(eventId.uuidString)"
    }

    /// 記下這個場次在 `at` 匯出或匯入過
    static func markShared(_ eventId: UUID, at date: Date, defaults: UserDefaults = .standard) {
        defaults.set(date, forKey: key(eventId))
    }

    /// 場次永久刪除後清掉紀錄
    static func clear(_ eventId: UUID, defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key(eventId))
    }

    /// 最後一次匯出或匯入這個場次的時間；沒有紀錄為 nil
    static func lastSharedAt(_ eventId: UUID, defaults: UserDefaults = .standard) -> Date? {
        defaults.object(forKey: key(eventId)) as? Date
    }

    /// 共用中 = 有紀錄，且場次還沒結束（沒有結束日期，或今天 ≤ 結束日期那天）
    static func isShared(_ event: EventModel, today: Date, defaults: UserDefaults = .standard) -> Bool {
        guard lastSharedAt(event.id, defaults: defaults) != nil else { return false }
        guard let endDate = event.endDate else { return true }
        let calendar = Calendar.current
        return calendar.startOfDay(for: today) <= calendar.startOfDay(for: endDate)
    }
}
