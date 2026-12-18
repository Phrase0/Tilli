//
//  AdPromptView.swift
//  Tilli
//
//  看廣告的提示頁（作廢、補記帳、匯出）：說明看完得到什麼，載好後倒數，時間到自動播。
//  可以馬上看、改成會員，或返回。選成為會員時付費牆疊在上面，關掉就回到這一頁；看不了廣告時，同一個視窗換成付費牆。
//  流程在 `AdPromptViewModel`，由 `membershipPaywall(_:onUnlocked:)` 打開。
//

import SwiftUI

struct AdPromptView: View {
    @ObservedObject var viewModel: AdPromptViewModel

    var body: some View {
        if case .paywall(let showsAdHint) = viewModel.phase {
            PaywallView(reason: viewModel.feature, showsAdHint: showsAdHint)
        } else {
            prompt
                .sheet(isPresented: Binding(get: { viewModel.isJoining }, set: { if !$0 { viewModel.closeMembership() } })) {
                    PaywallView(reason: viewModel.feature)
                }
        }
    }

    private var countdown: Int? {
        if case .countdown(let seconds) = viewModel.phase { return seconds }
        return nil
    }

    private var prompt: some View {
        ScrollView {
            VStack(spacing: DesignSystem.Spacing.lg) {
                VStack(spacing: DesignSystem.Spacing.xs) {
                    if let feature = viewModel.feature {
                        // 觀看廣告免費解鎖一次
                        Text(feature.adOfferKey)
                            .font(DesignSystem.Typography.title2)
                            .foregroundColor(DesignSystem.ColorToken.ink)
                            .accessibilityAddTraits(.isHeader)
                    }
                    // 廣告即將開始／正在載入廣告
                    Text(countdown == nil ? "adLoading" : "adStartingSoon")
                        .font(DesignSystem.Typography.body)
                        .foregroundColor(DesignSystem.ColorToken.muted)
                }
                .multilineTextAlignment(.center)
                countdownRing
            }
            .frame(maxWidth: .infinity)
            .padding(DesignSystem.Spacing.md)
        }
        .defaultScrollAnchor(.center)
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom) { buttons }
        .background(DesignSystem.ColorToken.paper)
    }

    private var countdownRing: some View {
        ZStack {
            Circle()
                .stroke(countdown == nil ? DesignSystem.ColorToken.quietFill : DesignSystem.ColorToken.ink, lineWidth: 4)
            if let countdown {
                Text(verbatim: "\(countdown)")
                    .font(DesignSystem.Typography.title1)
                    .monospacedDigit()
                    .foregroundColor(DesignSystem.ColorToken.ink)
                    // 廣告 %lld 秒後開始
                    .accessibilityLabel(Text("adCountdownAccessibility \(countdown)"))
                    .accessibilityAddTraits(.updatesFrequently)
            } else {
                ProgressView()
            }
        }
        .frame(width: 88, height: 88)
    }

    private var buttons: some View {
        VStack(spacing: DesignSystem.Spacing.sm) {
            // 觀看廣告
            Button(action: viewModel.watchNow) { ActionButtonLabel(title: "adWatch", isEnabled: countdown != nil) }
                .disabled(countdown == nil)
            // 成為會員，跳過廣告
            Button(action: viewModel.joinMembership) { ActionButtonLabel(title: "adSkipWithMembership", kind: .secondary) }
            // 返回
            Button(action: viewModel.close) { ActionButtonLabel(title: "adBack", kind: .plain) }
        }
        .buttonStyle(.plain)
        .padding(DesignSystem.Spacing.md)
        .background(DesignSystem.ColorToken.paper)
    }
}
