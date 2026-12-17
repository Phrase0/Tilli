//
//  AdPassRemainingLabel.swift
//  Tilli
//
//  看廣告打開的分頁上方，每秒更新「還可以看 4:59」。會員或沒有通行時不顯示。
//

import SwiftUI

struct AdPassRemainingLabel: View {
    let feature: MembershipFeature

    @EnvironmentObject private var membershipStore: MembershipStore
    @EnvironmentObject private var adPasses: AdPassStore

    var body: some View {
        if !membershipStore.status.isEntitled, adPasses.active.contains(feature) {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                if let remaining = adPasses.remaining(feature) {
                    // 還可以看 %@
                    Text(verbatim: String.localized("adTimeLeft \(Self.text(remaining))"))
                        .font(DesignSystem.Typography.caption)
                        .monospacedDigit()
                        .foregroundColor(DesignSystem.ColorToken.onButtonFilled)
                        .padding(.horizontal, DesignSystem.Spacing.sm)
                        .padding(.vertical, DesignSystem.Spacing.xxs)
                        .background(DesignSystem.ColorToken.buttonFilled)
                        .clipShape(Capsule())
                        .accessibilityAddTraits(.updatesFrequently)
                }
            }
            .padding(.bottom, DesignSystem.Spacing.xs)
        }
    }

    /// 分:秒，不足一秒算一秒，所以歸零時剛好到期
    static func text(_ remaining: Duration) -> String {
        remaining.formatted(.time(pattern: .minuteSecond(padMinuteToLength: 1, roundFractionalSeconds: .up)))
    }
}
