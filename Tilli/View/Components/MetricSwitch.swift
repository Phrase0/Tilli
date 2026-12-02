//
//  MetricSwitch.swift
//  Tilli
//
//  金額／數量（或筆數）切換：兩個靜謐膠囊，選中的是墨黑底白字。
//

import SwiftUI

struct MetricSwitch: View {
    @Binding var selection: ReportMetric
    /// `.amount` 的標題
    let amountTitle: LocalizedStringKey
    /// `.count` 的標題（數量或筆數）
    let countTitle: LocalizedStringKey

    var body: some View {
        HStack(spacing: DesignSystem.Spacing.xxs) {
            pill(.amount, amountTitle)
            pill(.count, countTitle)
        }
    }

    private func pill(_ metric: ReportMetric, _ title: LocalizedStringKey) -> some View {
        let isSelected = selection == metric
        return Button {
            selection = metric
        } label: {
            Text(title)
                .font(DesignSystem.Typography.caption)
                .foregroundColor(isSelected ? DesignSystem.ColorToken.onButtonFilled : DesignSystem.ColorToken.ink)
                .padding(.horizontal, DesignSystem.Spacing.sm)
                .padding(.vertical, DesignSystem.Spacing.xxs)
                .background(Capsule().fill(isSelected ? DesignSystem.ColorToken.buttonFilled : DesignSystem.ColorToken.quietFill))
        }
        .buttonStyle(.plain)
    }
}
