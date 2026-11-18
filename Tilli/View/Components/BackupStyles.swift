//
//  BackupStyles.swift
//  Tilli
//
//  備份、匯出、匯入畫面共用的卡片與按鈕樣式（DESIGN.md：卡片 16 圓角＋耳語陰影；
//  主要按鈕墨黑底白字；次要按鈕靜謐填色底，破壞性動作只把文字變紅）。
//

import SwiftUI

extension View {
    /// 白卡片：16 內距、16 圓角、唯一的卡片陰影
    func backupCard() -> some View {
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
struct BackupButtonLabel: View {
    enum Kind { case primary, secondary, destructive }

    let title: LocalizedStringKey
    var kind: Kind = .primary
    var isEnabled = true

    var body: some View {
        Text(title)
            .font(.system(size: 16, weight: .semibold))
            .frame(maxWidth: .infinity)
            .padding(.vertical, DesignSystem.Spacing.md)
            .foregroundColor(foreground)
            .background(background)
            .clipShape(RoundedRectangle(cornerRadius: DesignSystem.Radius.md))
    }

    private var foreground: Color {
        guard isEnabled else { return DesignSystem.ColorToken.muted }
        switch kind {
        case .primary: return DesignSystem.ColorToken.onButtonFilled
        case .secondary: return DesignSystem.ColorToken.ink
        case .destructive: return DesignSystem.ColorToken.alertRed
        }
    }

    private var background: Color {
        kind == .primary && isEnabled ? DesignSystem.ColorToken.buttonFilled : DesignSystem.ColorToken.quietFill
    }
}

/// 勾選圈（選中用實心墨黑）
struct BackupCheckmark: View {
    let isOn: Bool

    var body: some View {
        Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
            .font(.title2)
            .foregroundColor(isOn ? DesignSystem.ColorToken.ink : DesignSystem.ColorToken.muted)
    }
}

/// 交給分享面板的暫存檔（sheet(item:) 用）
struct ShareFileItem: Identifiable {
    let id = UUID()
    let url: URL
}
