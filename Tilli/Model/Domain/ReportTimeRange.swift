//
//  ReportTimeRange.swift
//  Tilli
//
//  Created by Peiyun on 2025/11/18.
//

import Foundation

/// 報表時間範圍
struct ReportTimeRange: Equatable {
    var type: RangeType
    var customStart: Date
    var customEnd: Date
    let event: EventModel

    enum RangeType {
        case all            // 全部（場次完整範圍）
        case today          // 今日
        case recent7        // 最近7天
        case recent30       // 最近30天
        case custom         // 自訂

        /// 選單上顯示的名稱
        var displayName: String {
            switch self {
            // 全部
            case .all: return String.localized("timeRangeAll")
            // 今日
            case .today: return String.localized("timeRangeToday")
            // 最近7天
            case .recent7: return String.localized("timeRangeRecent7")
            // 最近30天
            case .recent30: return String.localized("timeRangeRecent30")
            // 自訂
            case .custom: return String.localized("timeRangeCustom")
            }
        }
    }

    /// 初始化時設定合理的預設值；`now` 只用來決定自訂範圍結束日的初始值（無限期場次沒有結束日時）
    init(event: EventModel, type: RangeType? = nil, now: Date) {
        self.event = event

        // 根據場次類型設定預設 type
        if let type = type {
            self.type = type
        } else {
            // 無限期場次預設為最近30天，其他為全部
            self.type = event.dateType == .permanent ? .recent30 : .all
        }

        // 初始化自訂日期範圍
        self.customStart = event.startDate
        self.customEnd = event.endDate ?? now
    }

    // MARK: - 計算屬性

    /// 實際的開始日期
    func actualStart(now: Date) -> Date {
        let calendar = Calendar.current

        switch type {
        case .all:
            return calendar.startOfDay(for: event.startDate)

        case .today:
            return calendar.startOfDay(for: now)

        case .recent7:
            let today = calendar.startOfDay(for: now)
            let sevenDaysAgo = calendar.date(byAdding: .day, value: -6, to: today) ?? today
            // 確保不早於場次開始日期
            let eventStart = calendar.startOfDay(for: event.startDate)
            return max(sevenDaysAgo, eventStart)

        case .recent30:
            let today = calendar.startOfDay(for: now)
            let thirtyDaysAgo = calendar.date(byAdding: .day, value: -29, to: today) ?? today
            // 確保不早於場次開始日期
            let eventStart = calendar.startOfDay(for: event.startDate)
            return max(thirtyDaysAgo, eventStart)

        case .custom:
            return calendar.startOfDay(for: customStart)
        }
    }

    /// 實際的結束日期
    func actualEnd(now: Date) -> Date {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)

        switch type {
        case .all:
            // 單日/多日：使用場次結束日期
            // 無限期：使用今天
            if let endDate = event.endDate {
                return calendar.startOfDay(for: endDate)
            } else {
                return today
            }

        case .today:
            return today

        case .recent7:
            return today

        case .recent30:
            return today

        case .custom:
            let customEndDay = calendar.startOfDay(for: customEnd)

            // 無限期場次限制自訂範圍最多90天
            if event.dateType == .permanent {
                let maxEnd = calendar.date(byAdding: .day, value: 89, to: actualStart(now: now)) ?? actualStart(now: now)
                return min(customEndDay, maxEnd, today)
            }

            // 多日場次限制不超過場次結束日期
            if let eventEnd = event.endDate {
                let eventEndDay = calendar.startOfDay(for: eventEnd)
                return min(customEndDay, eventEndDay)
            }

            return min(customEndDay, today)
        }
    }

    /// 天數（包含起始和結束日）
    func dayCount(now: Date) -> Int {
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: actualStart(now: now), to: actualEnd(now: now)).day ?? 0
        return days + 1
    }

    /// 範圍天數超過 60 天（約兩個月）：畫面的每日／每月切換與 Excel 的「每月彙總」分頁都用這個判斷
    func exceedsSixtyDays(now: Date) -> Bool {
        dayCount(now: now) > 60
    }

    /// 日期區間（用於查詢）。左閉右開：結尾是最後一天的下一天 0 點，要用 `containsHalfOpen` 判斷。
    func dateInterval(now: Date) -> DateInterval {
        let calendar = Calendar.current
        let nextDay = calendar.date(byAdding: .day, value: 1, to: actualEnd(now: now)) ?? actualEnd(now: now)
        // 場次開始日在未來時，結尾不早於開始（空區間）
        return DateInterval(start: actualStart(now: now), end: max(nextDay, actualStart(now: now)))
    }

    /// 顯示用的日期範圍文字
    func displayText(now: Date) -> String {
        switch type {
        case .all:
            if event.dateType == .permanent {
                // yyyy/MM/dd 至今
                return String.localized("timeRangeDisplayPermanentAll \(DateFormatter.standardDate.string(from: actualStart(now: now)))")
            } else {
                // yyyy/MM/dd - yyyy/MM/dd
                return String.localized("timeRangeDisplayDateRange \(DateFormatter.standardDate.string(from: actualStart(now: now))) \(DateFormatter.standardDate.string(from: actualEnd(now: now)))")
            }

        case .today:
            // 今日
            return String.localized("timeRangeToday")

        case .recent7:
            // 最近7天
            return String.localized("timeRangeRecent7")

        case .recent30:
            // 最近30天
            return String.localized("timeRangeRecent30")

        case .custom:
            // yyyy/MM/dd - yyyy/MM/dd
            return String.localized("timeRangeDisplayDateRange \(DateFormatter.standardDate.string(from: actualStart(now: now))) \(DateFormatter.standardDate.string(from: actualEnd(now: now)))")
        }
    }

    // MARK: - 自訂範圍的可選日期

    /// 自訂開始日的可選範圍：場次開始日到目前選的結束日
    func allowedStartRange(event: EventModel) -> ClosedRange<Date> {
        let calendar = Calendar.current
        let eventStart = calendar.startOfDay(for: event.startDate)
        let end = calendar.startOfDay(for: customEnd)
        return eventStart...end
    }

    /// 自訂結束日的可選範圍：目前選的開始日到上限。
    /// 上限：無限期場次為開始日起第 90 天與今天取早者；有結束日的場次為場次結束日；其他為今天。
    func allowedEndRange(event: EventModel, now: Date) -> ClosedRange<Date> {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: customStart)
        let today = calendar.startOfDay(for: now)

        let upperLimit: Date
        if event.dateType == .permanent {
            let maxEnd = calendar.date(byAdding: .day, value: 89, to: start) ?? start
            upperLimit = min(maxEnd, today)
        } else if let eventEnd = event.endDate {
            upperLimit = calendar.startOfDay(for: eventEnd)
        } else {
            upperLimit = today
        }
        return start...upperLimit
    }

    // MARK: - 驗證

    /// 驗證自訂日期範圍是否合法
    func validateCustomRange() -> (isValid: Bool, errorMessage: String?) {
        guard type == .custom else {
            return (true, nil)
        }

        let calendar = Calendar.current
        let start = calendar.startOfDay(for: customStart)
        let end = calendar.startOfDay(for: customEnd)

        // 結束日期必須 >= 開始日期
        guard end >= start else {
            // 結束日期必須晚於或等於開始日期
            return (false, String.localized("timeRangeErrorEndBeforeStart"))
        }

        // 無限期場次：自訂範圍最多90天
        if event.dateType == .permanent {
            let days = (calendar.dateComponents([.day], from: start, to: end).day ?? 0) + 1
            if days > 90 {
                // 無限期場次的自訂範圍不可超過 90 天
                return (false, String.localized("timeRangeErrorMaxDays"))
            }
        }

        return (true, nil)
    }
}

extension DateInterval {

    /// 左閉右開：`start <= date < end`。報表的時間範圍一律用這個，不用 `contains`（它包含 end）。
    func containsHalfOpen(_ date: Date) -> Bool {
        date >= start && date < end
    }
}
