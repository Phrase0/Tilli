//
//  AddEventDateSection.swift
//  Tilli
//
//  Created by Peiyun on 2026/12/5.
//

import SwiftUI

/// 場次表單的日期區：日期類型（單日／多日／無限期）與日期；編輯時顯示已有交易筆數、日期違規或「只能延長」的說明
struct AddEventDateSection: View {
    @Binding var dateType: EventDateType
    @Binding var startDate: Date
    @Binding var endDate: Date
    let endDateRange: ClosedRange<Date>
    /// 編輯中、且有交易或日期只能延長時顯示下方說明
    let showsEditNotes: Bool
    let transactionCount: Int
    let dateViolationMessage: String?
    let datesOnlyExtend: Bool

    var body: some View {
        // 場次類型
        Section {
            // 場次類型
            Picker("addEventDateTypeLabel", selection: $dateType) {
                // 單日
                Text("eventsDateTypeSingle").tag(EventDateType.single)
                // 多日
                Text("eventsDateTypeMulti").tag(EventDateType.multi)
                // 無限期
                Text("eventsDateTypePermanent").tag(EventDateType.permanent)
            }
            .pickerStyle(.segmented)
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))

        // 日期
        Section {
            switch dateType {
            case .single:
                // 日期
                DatePicker("eventsDuplicateDate", selection: $startDate, displayedComponents: .date)

            case .multi:
                // 開始日期
                DatePicker("eventsDuplicateStartDate", selection: $startDate, displayedComponents: .date)

                // 結束日期
                DatePicker(
                    "eventsDuplicateEndDate",
                    selection: $endDate,
                    in: endDateRange,
                    displayedComponents: .date
                )

                HStack {
                    Image(systemName: "info.circle")
                        .foregroundColor(DesignSystem.ColorToken.muted)
                        .font(DesignSystem.Typography.caption)
                    // 多日場次最多 31 天
                    Text("eventsDuplicateMultiDayLimit")
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.ColorToken.muted)
                }

            case .permanent:
                // 開始日期
                DatePicker("eventsDuplicateStartDate", selection: $startDate, displayedComponents: .date)

                HStack {
                    Image(systemName: "infinity")
                        .foregroundColor(DesignSystem.ColorToken.muted)
                    // 此場次無結束日期
                    Text("eventsDuplicatePermanentHint")
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.ColorToken.muted)
                }
            }

            if showsEditNotes {
                editNotes
            }
        }
    }

    private var editNotes: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.xs) {
            if transactionCount > 0 {
                HStack {
                    Image(systemName: "info.circle")
                        .foregroundColor(DesignSystem.ColorToken.muted)
                    // 此場次已有 N 筆交易
                    Text("addEventTransactionCount \(transactionCount)")
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.ColorToken.muted)
                }
            }

            if let dateViolationMessage {
                HStack(spacing: DesignSystem.Spacing.xxs) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(DesignSystem.ColorToken.alertRed)
                        .font(DesignSystem.Typography.caption)

                    Text(dateViolationMessage)
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.ColorToken.alertRed)
                }
            } else if datesOnlyExtend {
                HStack {
                    Image(systemName: "info.circle")
                        .foregroundColor(DesignSystem.ColorToken.muted)
                    // 這個場次傳給過別台，日期只能延長，不能縮短
                    Text("addEventSharedDatesOnlyExtend")
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.ColorToken.muted)
                }
            }
        }
        .padding(.vertical, DesignSystem.Spacing.xxs)
    }
}
