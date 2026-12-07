//
//  DuplicateEventViewModel.swift
//  Tilli
//
//  Created by Peiyun on 2026/12/5.
//

import SwiftUI

/// 複製場次視窗（`DuplicateEventSheet`）的 ViewModel：名稱、日期類型與日期，送出時經 `EventDuplicator` 複製。
///
/// 由場次頁持有；複製完成後場次頁自己重新載入列表。
final class DuplicateEventViewModel: ObservableObject {
    @Published var isPresented = false
    @Published private(set) var eventToDuplicate: EventModel?
    @Published var name = ""
    /// 開始日期。多日場次改到結束日當天或之後時，結束日改成預設值（`EventDateRules.defaultEndDate`）；
    /// 改到讓天數超過上限時，結束日改成上限那天（`EventDateRules.maxEndDate`）
    @Published var startDate = Date() {
        didSet {
            guard dateType == .multi else { return }
            if endDate <= startDate {
                endDate = EventDateRules.defaultEndDate(for: .multi, start: startDate) ?? startDate
            } else {
                endDate = min(endDate, EventDateRules.maxEndDate(start: startDate))
            }
        }
    }
    @Published var endDate = Date()
    /// 日期類型。切到多日時結束日改成預設值（開始日隔天）
    @Published var dateType: EventDateType = .single {
        didSet {
            if dateType == .multi, oldValue != .multi {
                endDate = EventDateRules.defaultEndDate(for: .multi, start: startDate) ?? startDate
            }
        }
    }
    /// 使用者改過名稱後，名稱空白才擋確認鈕
    @Published private(set) var hasEditedName = false
    /// `EventDuplicator` 拒絕複製（日期不合規則、存檔失敗）時顯示「無法複製場次」提醒
    @Published var showRejectedAlert = false

    private var duplicator: EventDuplicator?

    func updateDuplicator(_ duplicator: EventDuplicator) {
        self.duplicator = duplicator
    }

    /// 結束日期的可選範圍（開始日期的隔天到 `EventDateRules.maxEndDate`）
    var endDateRange: ClosedRange<Date> {
        let minDate = EventDateRules.defaultEndDate(for: .multi, start: startDate) ?? startDate
        return minDate...EventDateRules.maxEndDate(start: startDate)
    }

    var isConfirmDisabled: Bool {
        if !hasEditedName {
            return false
        }
        return name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 打開視窗：名稱帶原場次名稱，開始日期是今天，類型沿用原場次
    func start(_ event: EventModel) {
        eventToDuplicate = event
        name = event.title
        startDate = Date()
        dateType = event.dateType
        if event.dateType == .multi, let originalEnd = event.endDate {
            let calendar = Calendar.current
            let daysDifference = calendar.dateComponents([.day], from: event.startDate, to: originalEnd).day ?? 1
            let sameLength = calendar.date(byAdding: .day, value: daysDifference, to: startDate) ?? startDate
            // 沿用原場次的天數，但不超過多日場次上限
            endDate = min(sameLength, EventDateRules.maxEndDate(start: startDate))
        } else {
            endDate = EventDateRules.defaultEndDate(for: .multi, start: startDate) ?? startDate
        }
        hasEditedName = false
        isPresented = true
    }

    func nameChanged() {
        hasEditedName = true
    }

    /// 送出複製。成功時關閉視窗、回傳 true，呼叫端重新載入列表；
    /// 名稱空白、沒有要複製的場次時什麼都不做、回傳 false；
    /// `EventDuplicator` 拒絕（日期不合規則、存檔失敗）時視窗保持開著、顯示提醒、回傳 false。
    @discardableResult
    func confirm() -> Bool {
        guard let eventToDuplicate,
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }

        let newEndDate: Date? = {
            switch dateType {
            case .single:
                return startDate
            case .multi:
                return endDate
            case .permanent:
                return nil
            }
        }()

        guard duplicator?.duplicate(
            originalEventId: eventToDuplicate.id,
            newTitle: name.trimmingCharacters(in: .whitespacesAndNewlines),
            newStartDate: startDate,
            newEndDate: newEndDate,
            newDateType: dateType
        ) != nil else {
            showRejectedAlert = true
            return false
        }

        close()
        return true
    }

    func cancel() {
        close()
    }

    private func close() {
        isPresented = false
        eventToDuplicate = nil
        name = ""
        dateType = .single
        endDate = Date()
        hasEditedName = false
        showRejectedAlert = false
    }
}
