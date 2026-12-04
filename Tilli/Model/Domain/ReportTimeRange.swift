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
    /// 「今天」的基準時間，由建立者傳入；今日、最近 N 天與無限期場次的結尾都以它計算
    let now: Date

    enum RangeType {
        case all            // 全部（場次完整範圍）
        case today          // 今日
        case recent7        // 最近7天
        case recent30       // 最近30天
        case custom         // 自訂
    }

    /// 初始化時設定合理的預設值
    init(event: EventModel, type: RangeType? = nil, now: Date) {
        self.event = event
        self.now = now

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

    /// 比較範圍設定；`now` 只是計算基準，不算範圍本身的差異（重新載入時不會因為時間前進而被當成換了範圍）
    static func == (lhs: ReportTimeRange, rhs: ReportTimeRange) -> Bool {
        lhs.type == rhs.type && lhs.customStart == rhs.customStart
            && lhs.customEnd == rhs.customEnd && lhs.event == rhs.event
    }

    // MARK: - 計算屬性

    /// 實際的開始日期
    var actualStart: Date {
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
    var actualEnd: Date {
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
                let maxEnd = calendar.date(byAdding: .day, value: 89, to: actualStart) ?? actualStart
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
    var dayCount: Int {
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: actualStart, to: actualEnd).day ?? 0
        return days + 1
    }

    /// 範圍天數超過 60 天（約兩個月）：畫面的每日／每月切換與 Excel 的「每月彙總」分頁都用這個判斷
    var exceedsSixtyDays: Bool {
        dayCount > 60
    }

    /// 日期區間（用於查詢）。左閉右開：結尾是最後一天的下一天 0 點，要用 `containsHalfOpen` 判斷。
    var dateInterval: DateInterval {
        let calendar = Calendar.current
        let nextDay = calendar.date(byAdding: .day, value: 1, to: actualEnd) ?? actualEnd
        // 場次開始日在未來時，結尾不早於開始（空區間）
        return DateInterval(start: actualStart, end: max(nextDay, actualStart))
    }

    /// 顯示用的日期範圍文字
    var displayText: String {
        switch type {
        case .all:
            if event.dateType == .permanent {
                // yyyy/MM/dd 至今
                return String.localized("timeRangeDisplayPermanentAll \(DateFormatter.standardDate.string(from: actualStart))")
            } else {
                // yyyy/MM/dd - yyyy/MM/dd
                return String.localized("timeRangeDisplayDateRange \(DateFormatter.standardDate.string(from: actualStart)) \(DateFormatter.standardDate.string(from: actualEnd))")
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
            return String.localized("timeRangeDisplayDateRange \(DateFormatter.standardDate.string(from: actualStart)) \(DateFormatter.standardDate.string(from: actualEnd))")
        }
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
