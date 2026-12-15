//
//  MetricSwitch.swift
//  Tilli
//
//  膠囊切換（`PillSwitch`）與金額／數量切換（`MetricSwitch`）。
//

import SwiftUI

/// 兩個以上選項的靜謐膠囊切換：選中的是墨黑底白字。付款方式、營收（每日／每月）等共用。
struct PillSwitch<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(value: Value, title: LocalizedStringKey)]

    var body: some View {
        HStack(spacing: DesignSystem.Spacing.xxs) {
            ForEach(options.indices, id: \.self) { index in
                pill(options[index].value, options[index].title)
            }
        }
    }

    private func pill(_ value: Value, _ title: LocalizedStringKey) -> some View {
        let isSelected = selection == value
        return Button {
            selection = value
        } label: {
            Text(title)
                .font(DesignSystem.Typography.caption)
                .foregroundColor(isSelected ? DesignSystem.ColorToken.onButtonFilled : DesignSystem.ColorToken.ink)
                .padding(.horizontal, DesignSystem.Spacing.sm)
                .padding(.vertical, DesignSystem.Spacing.xxs)
                .background(Capsule().fill(isSelected ? DesignSystem.ColorToken.buttonFilled : DesignSystem.ColorToken.quietFill))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// 金額／數量（或筆數）切換
struct MetricSwitch: View {
    @Binding var selection: ReportMetric
    /// `.amount` 的標題
    let amountTitle: LocalizedStringKey
    /// `.count` 的標題（數量或筆數）
    let countTitle: LocalizedStringKey

    var body: some View {
        PillSwitch(selection: $selection, options: [(.amount, amountTitle), (.count, countTitle)])
    }
}
