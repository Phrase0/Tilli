//
//  CardStyles.swift
//  Tilli
//
//  各頁共用的卡片、滿版按鈕與勾選圈樣式（卡片 16 圓角＋耳語陰影；
//  主要按鈕墨黑底白字；次要按鈕靜謐填色底，破壞性動作只把文字變紅）。
//

import SwiftUI

extension View {
    /// 白卡片：16 內距、16 圓角、唯一的卡片陰影
    func cardContainer() -> some View {
        self
            .padding(DesignSystem.Spacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DesignSystem.ColorToken.cardSurface)
            .clipShape(RoundedRectangle(cornerRadius: DesignSystem.Radius.md))
            .shadow(color: DesignSystem.Shadow.cardColor, radius: DesignSystem.Shadow.cardRadius,
                    x: DesignSystem.Shadow.cardX, y: DesignSystem.Shadow.cardY)
    }
}

/// 滿版按鈕的外觀
struct ActionButtonLabel: View {
    /// `plain` 沒有底色，給「返回」這類最不重要的動作
    enum Kind { case primary, secondary, destructive, plain }

    let title: LocalizedStringKey
    var kind: Kind = .primary
    var isEnabled = true
    /// 處理中：文字換成轉圈，大小不變
    var isLoading = false

    var body: some View {
        Text(title)
            .font(.system(size: 16, weight: .semibold))
            .opacity(isLoading ? 0 : 1)
            .overlay { if isLoading { ProgressView().tint(foreground) } }
            .frame(maxWidth: .infinity)
            .padding(.vertical, DesignSystem.Spacing.md)
            .foregroundColor(foreground)
            .background(background)
            .clipShape(RoundedRectangle(cornerRadius: DesignSystem.Radius.md))
            // 轉圈時文字是透明的，VoiceOver 仍要讀得出按鈕名稱
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(title))
    }

    private var foreground: Color {
        guard isEnabled else { return DesignSystem.ColorToken.muted }
        switch kind {
        case .primary: return DesignSystem.ColorToken.onButtonFilled
        case .secondary: return DesignSystem.ColorToken.ink
        case .destructive: return DesignSystem.ColorToken.alertRed
        case .plain: return DesignSystem.ColorToken.muted
        }
    }

    private var background: Color {
        switch kind {
        case .primary: return isEnabled ? DesignSystem.ColorToken.buttonFilled : DesignSystem.ColorToken.quietFill
        case .secondary, .destructive: return DesignSystem.ColorToken.quietFill
        case .plain: return .clear
        }
    }
}

/// 勾選圈（選中用實心墨黑）
struct SelectionCheckmark: View {
    let isOn: Bool

    var body: some View {
        Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
            .font(.title2)
            .foregroundColor(isOn ? DesignSystem.ColorToken.ink : DesignSystem.ColorToken.muted)
    }
}
