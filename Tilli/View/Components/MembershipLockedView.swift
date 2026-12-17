//
//  MembershipLockedView.swift
//  Tilli
//
//  需要會員才能看的分頁，非會員看到的說明、「觀看廣告」與「成為會員」按鈕。
//

import SwiftUI

struct MembershipLockedView: View {
    let feature: MembershipFeature
    /// 正在等廣告：按鈕顯示轉圈、不能重複按
    let isLoadingAd: Bool
    let onWatchAd: () -> Void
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
                // 觀看廣告免費解鎖五分鐘
                Text(feature.adOfferKey)
                    .font(DesignSystem.Typography.body)
                    .foregroundColor(DesignSystem.ColorToken.ink)
                    .multilineTextAlignment(.center)
                VStack(spacing: DesignSystem.Spacing.sm) {
                    // 觀看廣告
                    Button(action: onWatchAd) { ActionButtonLabel(title: "adWatch", isLoading: isLoadingAd) }
                        .disabled(isLoadingAd)
                    // 成為會員
                    Button(action: onJoin) { ActionButtonLabel(title: "membershipJoin", kind: .secondary) }
                }
                .buttonStyle(.plain)
            }
            .padding(DesignSystem.Spacing.md)
        }
    }
}
