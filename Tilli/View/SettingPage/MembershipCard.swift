//
//  MembershipCard.swift
//  Tilli
//
//  會員卡：依會員狀態顯示標籤、說明與按鈕。設定頁最上方與會員管理頁共用。
//

import SwiftUI

struct MembershipCard: View {
    private let content: MembershipCardContent
    /// nil = 不顯示按鈕（已經在會員管理頁）
    private let action: (() -> Void)?

    init(status: MembershipStatus, action: (() -> Void)? = nil) {
        content = MembershipCardContent(status: status)
        self.action = action
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
            HStack(spacing: DesignSystem.Spacing.xs) {
                Image(systemName: "crown")
                // Tilli 會員
                Text("membershipTitle")
                    .font(DesignSystem.Typography.title2)
                Spacer()
                pill
            }
            .foregroundColor(DesignSystem.ColorToken.ink)

            Text(verbatim: content.message)
                .font(DesignSystem.Typography.body)
                .foregroundColor(DesignSystem.ColorToken.muted)
                .fixedSize(horizontal: false, vertical: true)

            if let action {
                Button(action: action) {
                    ActionButtonLabel(title: LocalizedStringKey(content.buttonKey),
                                      kind: content.opensPaywall ? .primary : .secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .cardContainer()
    }

    @ViewBuilder private var pill: some View {
        if let key = content.pillKey {
            if content.opensPaywall {
                TagLabel(LocalizedStringKey(key))
            } else {
                Text(LocalizedStringKey(key))
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.ColorToken.onButtonFilled)
                    .padding(.horizontal, DesignSystem.Spacing.xs)
                    .padding(.vertical, DesignSystem.Spacing.xxs)
                    .background(Capsule().fill(DesignSystem.ColorToken.buttonFilled))
            }
        }
    }
}

#if DEBUG
#Preview {
    ScrollView {
        VStack(spacing: DesignSystem.Spacing.lg) {
            ForEach(DebugMembershipStatus.allCases) { MembershipCard(status: $0.status(now: Date()), action: {}) }
        }
        .padding()
    }
    .background(DesignSystem.ColorToken.paper)
}
#endif
