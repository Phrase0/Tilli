//
//  EventDateRules.swift
//  Tilli
//
//  場次日期規則的唯一實作：場次設定頁（`AddEventViewModel`）、Repository 寫入守衛（`EventRepository`）、
//  收銀的交易日期檢查（結帳與兩個付款 VM）都問這裡。日期一律以「天」比較（`startOfDay`）。
//

import Foundation

/// 場次日期不合規則的原因。只帶 case 與顯示文字需要的值，文字一律由 `message(for:)` 從 xcstrings 取。
enum EventDateViolation: Equatable {
    /// 傳給過別台的場次縮短了日期（開始日期往後、結束日期往前，或改成範圍更小的類型）
    case sharedDatesOnlyExtend
    /// 多日場次沒有結束日期
    case missingEndDate
    /// 多日場次的結束日期沒有晚於開始日期
    case endNotAfterStart
    /// 多日場次超過 31 天
    case tooManyDays
    /// 永久場次帶了結束日期
    case permanentHasEndDate
    /// 單日／多日場次沒有包含所有交易日期（最早、最晚交易時間）
    case transactionsOutside(earliest: Date, latest: Date)
    /// 永久場次的開始日期晚於最早的交易（最早交易時間）
    case startAfterFirstTransaction(Date)
    /// 收銀：交易日期不在場次期間內
    case transactionDateOutsideEvent
}

enum EventDateRules {

    /// 多日場次最多幾天（含開始與結束日）
    static let maxMultiDayCount = 31

    /// 檢查場次的日期設定，合規則回傳 nil。
    /// - Parameters:
    ///   - draft: 要存的場次（單日 `endDate` = 開始日、永久 `endDate` = nil）
    ///   - transactionRange: 場次已有交易的最早～最晚時間（`displayDate`）；沒有交易或不檢查時傳 nil
    ///   - original: 傳給過別台的場次存檔前的樣子：日期只能延長、不能縮短，最先檢查；其他情況傳 nil
    static func validate(
        _ draft: EventModel,
        transactionRange: ClosedRange<Date>?,
        onlyExtending original: EventModel? = nil
    ) -> EventDateViolation? {
        let calendar = Calendar.current
        if let original, shortens(original, to: draft, calendar: calendar) { return .sharedDatesOnlyExtend }

        let startDay = calendar.startOfDay(for: draft.startDate)
        let firstDay = transactionRange.map { calendar.startOfDay(for: $0.lowerBound) }
        let lastDay = transactionRange.map { calendar.startOfDay(for: $0.upperBound) }

        switch draft.dateType {
        case .single:
            // 所有交易必須在同一天
            if let transactionRange, let firstDay, let lastDay, firstDay != startDay || lastDay != startDay {
                return .transactionsOutside(earliest: transactionRange.lowerBound, latest: transactionRange.upperBound)
            }
            return nil

        case .multi:
            guard let endDate = draft.endDate else { return .missingEndDate }
            let endDay = calendar.startOfDay(for: endDate)
            guard endDay > startDay else { return .endNotAfterStart }
            let days = (calendar.dateComponents([.day], from: startDay, to: endDay).day ?? 0) + 1
            guard days <= maxMultiDayCount else { return .tooManyDays }
            if let transactionRange, let firstDay, let lastDay, startDay > firstDay || endDay < lastDay {
                return .transactionsOutside(earliest: transactionRange.lowerBound, latest: transactionRange.upperBound)
            }
            return nil

        case .permanent:
            guard draft.endDate == nil else { return .permanentHasEndDate }
            if let transactionRange, let firstDay, startDay > firstDay {
                return .startAfterFirstTransaction(transactionRange.lowerBound)
            }
            return nil
        }
    }

    /// 收銀：交易日期是否落在場次期間內（單日 = 當天；多日 = 開始～結束日；永久 = 開始日起），合規則回傳 nil
    static func validateTransactionDate(_ date: Date, in event: EventModel) -> EventDateViolation? {
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: date)
        let startDay = calendar.startOfDay(for: event.startDate)

        switch event.dateType {
        case .single:
            return day == startDay ? nil : .transactionDateOutsideEvent
        case .multi:
            guard let endDate = event.endDate else { return .missingEndDate }
            let endDay = calendar.startOfDay(for: endDate)
            return day < startDay || day > endDay ? .transactionDateOutsideEvent : nil
        case .permanent:
            return day < startDay ? .transactionDateOutsideEvent : nil
        }
    }

    /// 選了某個場次類型時預設的結束日期：單日 = 開始日、多日 = 開始日隔天、永久沒有結束日
    static func defaultEndDate(for type: EventDateType, start: Date) -> Date? {
        switch type {
        case .single: return start
        case .multi: return Calendar.current.date(byAdding: .day, value: 1, to: start) ?? start
        case .permanent: return nil
        }
    }

    /// 多日場次最晚可選的結束日期：開始日起算第 `maxMultiDayCount` 天（保留 `start` 的時刻）
    static func maxEndDate(start: Date) -> Date {
        Calendar.current.date(byAdding: .day, value: maxMultiDayCount - 1, to: start) ?? start
    }

    // MARK: - 傳給過別台的場次

    /// 類型的範圍大小：單日 < 多日 < 永久
    private static func rank(_ type: EventDateType) -> Int {
        switch type {
        case .single: return 0
        case .multi: return 1
        case .permanent: return 2
        }
    }

    /// 最後一天：單日 = 開始日；多日 = 結束日；永久沒有（不會縮短）
    private static func lastDay(of event: EventModel, calendar: Calendar) -> Date? {
        switch event.dateType {
        case .single: return calendar.startOfDay(for: event.startDate)
        case .multi: return event.endDate.map { calendar.startOfDay(for: $0) }
        case .permanent: return nil
        }
    }

    private static func shortens(_ original: EventModel, to draft: EventModel, calendar: Calendar) -> Bool {
        if calendar.startOfDay(for: draft.startDate) > calendar.startOfDay(for: original.startDate) { return true }
        if rank(draft.dateType) < rank(original.dateType) { return true }
        if let oldEnd = lastDay(of: original, calendar: calendar), let newEnd = lastDay(of: draft, calendar: calendar),
           newEnd < oldEnd { return true }
        return false
    }
}

extension EventDateViolation {
    /// 顯示給使用者的文字（xcstrings）；收銀的交易日期訊息依場次類型與期間顯示
    func message(for event: EventModel) -> String {
        switch self {
        case .sharedDatesOnlyExtend:
            // 這個場次傳給過別台，日期只能延長，不能縮短
            return String.localized("addEventSharedDatesOnlyExtend")
        case .missingEndDate:
            // 多日場次數據異常
            return String.localized("dateValidationMultiError")
        case .endNotAfterStart:
            // 結束日期必須晚於開始日期
            return String.localized("addEventEndBeforeStart")
        case .tooManyDays:
            // 多日場次最多 31 天
            return String.localized("addEventMaxDays")
        case .permanentHasEndDate:
            // 日期設定有誤
            return String.localized("addEventDateError")
        case let .transactionsOutside(earliest, latest):
            let minText = DateFormatter.standardDate.string(from: earliest)
            let maxText = DateFormatter.standardDate.string(from: latest)
            // 場次日期必須包含所有交易日期（日期 - 日期）
            return String.localized("addEventDateMustCoverTransactions \(minText) \(maxText)")
        case let .startAfterFirstTransaction(earliest):
            // 場次開始日期必須早於或等於最早的交易日期（日期）
            return String.localized("addEventStartDateTooLate \(DateFormatter.standardDate.string(from: earliest))")
        case .transactionDateOutsideEvent:
            switch event.dateType {
            case .single:
                // 此為單日場次（...），只能在場次日期內新增交易。
                return String.localized("dateValidationSingleDay \(event.displayDateRange)")
            case .multi:
                // 此為多日場次（...），只能在場次日期範圍內新增交易。
                return String.localized("dateValidationMultiDay \(event.displayDateRange)")
            case .permanent:
                // 此為無限期場次（...），只能在場次開始日期之後新增交易。
                return String.localized("dateValidationPermanent \(event.displayDateRange)")
            }
        }
    }
}
