//
//  ReportTimeRangeSelector.swift
//  Tilli
//
//  Created by Peiyun on 2025/11/18.
//

import SwiftUI

/// 報表時間範圍選擇器
struct ReportTimeRangeSelector: View {
    let event: EventModel
    /// 「今天」的基準（由報表頁的 VM 提供）
    let now: Date
    @Binding var selectedRange: ReportTimeRange

    var body: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.xxs) {
            // 時間範圍選擇
            rangeSelector

            // 自訂日期選擇器
            if selectedRange.type == .custom {
                customDatePicker
            }

            // 顯示實際報表範圍
            HStack {
                Image(systemName: "chart.bar.doc.horizontal")
                    .foregroundColor(DesignSystem.ColorToken.ink)
                    .font(DesignSystem.Typography.caption)

                // 統計範圍：
                Text("timeRangeStatsLabel \(selectedRange.displayText(now: now))")
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.ColorToken.muted)

                Spacer()

                // 共 N 天
                Text("timeRangeDayCount \(selectedRange.dayCount(now: now))")
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.ColorToken.muted)
            }
        }
        .padding(DesignSystem.Spacing.md)
        .background(DesignSystem.ColorToken.paper)
        .cornerRadius(DesignSystem.Radius.sm)
    }

    // MARK: - 範圍選擇器

    @ViewBuilder
    private var rangeSelector: some View {
        switch event.dateType {
        // 單日場次：不顯示選擇器
        case .single:
            EmptyView()

        // 多日場次：提供全部、今日、（超過7天時）最近7天、自訂選項
        case .multi:
            if let days = event.dayCount {
                Menu {
                    // 全部
                    Button("timeRangeAll") {
                        selectedRange.type = .all
                    }
                    // 今日
                    Button("timeRangeToday") {
                        selectedRange.type = .today
                    }
                    // 超過 7 天才顯示「最近7天」
                    if days > 7 {
                        // 最近7天
                        Button("timeRangeRecent7") {
                            selectedRange.type = .recent7
                        }
                    }
                    // 自訂
                    Button("timeRangeCustom") {
                        selectedRange.type = .custom
                    }
                } label: {
                    rangeSelectorLabel
                }
            }

        // 無限期場次：提供全部、今日、最近7天、最近30天、自訂選項（自訂最多90天）
        case .permanent:
            Menu {
                // 全部
                Button("timeRangeAll") {
                    selectedRange.type = .all
                }
                // 今日
                Button("timeRangeToday") {
                    selectedRange.type = .today
                }
                // 最近7天
                Button("timeRangeRecent7") {
                    selectedRange.type = .recent7
                }
                // 最近30天
                Button("timeRangeRecent30") {
                    selectedRange.type = .recent30
                }
                // 自訂
                Button("timeRangeCustom") {
                    selectedRange.type = .custom
                }
            } label: {
                rangeSelectorLabel
            }
        }
    }

    private var rangeSelectorLabel: some View {
        HStack {
            Text(selectedRange.type.displayName)
                .foregroundColor(DesignSystem.ColorToken.ink)
            Spacer()
            Image(systemName: "chevron.down")
                .foregroundColor(DesignSystem.ColorToken.muted)
                .font(DesignSystem.Typography.caption)
        }
        .padding(.horizontal, DesignSystem.Spacing.sm)
        .padding(.vertical, DesignSystem.Spacing.xs)
        .background(DesignSystem.ColorToken.paper)
        .cornerRadius(DesignSystem.Radius.sm)
    }

    // MARK: - 自訂日期選擇器

    /// 開始、結束兩欄放得下就並排；放不下（中文長日期在 iPhone 寬度約需 415pt）就上下排，
    /// 否則整頁會被撐寬、下方清單左右溢出
    private var customDatePicker: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DesignSystem.Spacing.md) {
                    startDateField
                    Text("～")
                        .foregroundColor(DesignSystem.ColorToken.muted)
                    endDateField
                }

                VStack(alignment: .leading, spacing: DesignSystem.Spacing.xs) {
                    startDateField
                    endDateField
                }
            }

            // 驗證提示
            validationWarning
        }
    }

    private var startDateField: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.xxs) {
            // 開始
            Text("timeRangeStart")
                .font(DesignSystem.Typography.caption)
                .foregroundColor(DesignSystem.ColorToken.muted)

            DatePicker(
                "",
                selection: $selectedRange.customStart,
                in: selectedRange.allowedStartRange(event: event),
                displayedComponents: .date
            )
            .labelsHidden()
            .datePickerStyle(.compact)
        }
    }

    private var endDateField: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.xxs) {
            // 結束
            Text("timeRangeEnd")
                .font(DesignSystem.Typography.caption)
                .foregroundColor(DesignSystem.ColorToken.muted)

            DatePicker(
                "",
                selection: $selectedRange.customEnd,
                in: selectedRange.allowedEndRange(event: event, now: now),
                displayedComponents: .date
            )
            .labelsHidden()
            .datePickerStyle(.compact)
        }
    }

    // MARK: - 驗證提示

    @ViewBuilder
    private var validationWarning: some View {
        let validation = selectedRange.validateCustomRange()

        if !validation.isValid, let errorMessage = validation.errorMessage {
            HStack(spacing: DesignSystem.Spacing.xxs) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundColor(.orange)
                    .font(DesignSystem.Typography.caption)

                Text(errorMessage)
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(.orange)
            }
        }
    }
}
