//
//  MembershipLockedView.swift
//  Tilli
//
//  需要會員才能看的分頁，非會員看到的說明與「成為會員」按鈕。
//

import SwiftUI

struct MembershipLockedView: View {
    let feature: MembershipFeature
    /// 開付費牆
    let onJoin: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: DesignSystem.Spacing.lg) {
                EmptyStateView(
                    systemImage: feature.icon,
                    // <功能名>是會員功能
                    title: String.localized("paywallReasonTitle \(feature.title)"),
                    // 你的資料都還在，成為會員就能使用。
                    message: String.localized("paywallReasonHint"),
                    topPadding: 64
                )
                // 成為會員
                Button(action: onJoin) { BackupButtonLabel(title: "membershipJoin") }
                    .buttonStyle(.plain)
            }
            .padding(DesignSystem.Spacing.md)
        }
    }
}
