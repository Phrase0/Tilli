//
//  PaywallView.swift
//  Tilli
//
//  付費牆：會員功能、月／年方案、開始試用或訂閱、恢復購買、兌換優惠碼、續訂說明與條款。
//  三個入口：設定頁（`reason` 為 nil）、被會員功能擋住、想看廣告但看不了（`showsAdHint`）。成為會員後自己關閉。
//

import SwiftUI

/// 使用條款與隱私權政策的網址（付費牆、設定頁「關於」共用）
enum MembershipLinks {
    /// Apple 標準使用條款
    static let terms = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
    /// 佔位網址：上架前換成正式的隱私權政策
    static let privacy = URL(string: "https://example.com/tilli-privacy")!
}

struct PaywallView: View {
    let reason: MembershipFeature?
    /// 因為看不了廣告才打開：說明開網路可以看廣告
    var showsAdHint = false

    @EnvironmentObject private var store: MembershipStore
    @StateObject private var viewModel = PaywallViewModel()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: DesignSystem.Spacing.lg) {
                    header
                    featureList
                    planSection
                    actions
                    legal
                }
                .padding(DesignSystem.Spacing.md)
            }
            .background(DesignSystem.ColorToken.paper)
            // Tilli 會員
            .navigationTitle(String.localized("membershipTitle"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .foregroundColor(DesignSystem.ColorToken.muted)
                    }
                    // 關閉
                    .accessibilityLabel(Text("commonClose"))
                }
            }
        }
        .task {
            MembershipAnalytics.log(.paywallShown(reason: reason))
            await store.loadPlansIfNeeded()
        }
        .onReceive(store.$plans.combineLatest(store.$isIntroOfferEligible)) {
            viewModel.update(plans: $0, isIntroOfferEligible: $1)
        }
        .onChange(of: store.status.isEntitled) { _, isEntitled in
            if isEntitled { dismiss() }
        }
        .overlay { if viewModel.isWorking { ProgressView() } }
        .membershipNotice($viewModel.notice)
    }

    // MARK: - 說明

    private var header: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.xs) {
            // <功能名>是會員功能／會員功能
            Text(verbatim: reason.map { String.localized("paywallReasonTitle \($0.title)") } ?? String.localized("paywallTitle"))
                .font(DesignSystem.Typography.title2)
                .foregroundColor(DesignSystem.ColorToken.ink)
            Text(hintKey)
                .font(DesignSystem.Typography.body)
                .foregroundColor(DesignSystem.ColorToken.muted)
        }
        .cardContainer()
    }

    private var hintKey: LocalizedStringKey {
        guard let reason else { return "paywallSubtitle" } // 事後查帳、更正帳用的功能。
        return showsAdHint
            ? reason.adOfflineHintKey
            : "paywallReasonHint" // 你的資料都還在，成為會員就能使用。
    }

    private var featureList: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
            ForEach(MembershipFeature.paywallOrder) { feature in
                HStack(spacing: DesignSystem.Spacing.sm) {
                    Image(systemName: feature.icon)
                        .foregroundColor(DesignSystem.ColorToken.ink)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: DesignSystem.Spacing.xxs) {
                        Text(verbatim: feature.title)
                            .font(DesignSystem.Typography.body)
                            .foregroundColor(DesignSystem.ColorToken.ink)
                        Text(feature.detailKey)
                            .font(DesignSystem.Typography.caption)
                            .foregroundColor(DesignSystem.ColorToken.muted)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .cardContainer()
    }

    // MARK: - 方案

    private var planSection: some View {
        VStack(spacing: DesignSystem.Spacing.sm) {
            if let plan = viewModel.selectedPlan {
                HStack(spacing: DesignSystem.Spacing.xs) {
                    // 每月／每年
                    PillSwitch(selection: $viewModel.selectedPeriod,
                               options: [(.month, "paywallPeriodMonth"), (.year, "paywallPeriodYear")])
                    if let percent = viewModel.savingsPercent {
                        // 每年省 %lld%%
                        Text(verbatim: String.localized("paywallSavings \(percent)"))
                            .font(DesignSystem.Typography.caption)
                            .foregroundColor(DesignSystem.ColorToken.muted)
                    }
                }
                Text(verbatim: String(format: String.localized(String.LocalizationValue(viewModel.priceFootnoteKey)), plan.displayPrice))
                    .font(DesignSystem.Typography.body)
                    .foregroundColor(DesignSystem.ColorToken.ink)
                    .multilineTextAlignment(.center)
                if let monthly = plan.monthlyEquivalent {
                    // 約每月 %@
                    Text(verbatim: String.localized("paywallMonthlyEquivalent \(monthly)"))
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.ColorToken.muted)
                }
            } else if !store.didFailToLoadPlans {
                ProgressView()
            } else {
                // 暫時無法取得價格，請稍後再試
                Text("paywallUnavailable")
                    .font(DesignSystem.Typography.body)
                    .foregroundColor(DesignSystem.ColorToken.muted)
                // 重試
                Button("paywallRetry") { Task { await store.loadPlansIfNeeded() } }
                    .tint(DesignSystem.ColorToken.ink)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var canPurchase: Bool {
        viewModel.selectedPlan != nil && !viewModel.isWorking && store.status != .unknown
    }

    private var actions: some View {
        VStack(spacing: DesignSystem.Spacing.sm) {
            if store.status == .unknown {
                // 正在確認會員狀態
                Text("membershipChecking")
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.ColorToken.muted)
            }
            Button(action: purchase) {
                ActionButtonLabel(title: LocalizedStringKey(viewModel.primaryButtonTitleKey), isEnabled: canPurchase)
            }
            .disabled(!canPurchase)
            // 恢復購買
            Button(action: restore) { ActionButtonLabel(title: "membershipRestore", kind: .secondary) }
                .disabled(viewModel.isWorking)
            // 兌換優惠碼
            Button(action: redeem) { ActionButtonLabel(title: "membershipRedeemCode", kind: .secondary) }
                .disabled(viewModel.isWorking)
        }
        .buttonStyle(.plain)
    }

    private var legal: some View {
        VStack(spacing: DesignSystem.Spacing.xs) {
            Text(LocalizedStringKey(viewModel.renewalNoteKey))
                .multilineTextAlignment(.center)
            HStack(spacing: DesignSystem.Spacing.md) {
                // 使用條款
                Link(destination: MembershipLinks.terms) { Text("paywallTerms").underline() }
                // 隱私權政策
                Link(destination: MembershipLinks.privacy) { Text("paywallPrivacy").underline() }
            }
        }
        .font(DesignSystem.Typography.caption)
        .foregroundColor(DesignSystem.ColorToken.muted)
    }

    // MARK: - 動作

    private func work(_ action: @escaping () async -> Void) {
        guard !viewModel.isWorking else { return }
        viewModel.isWorking = true
        Task {
            await action()
            viewModel.isWorking = false
        }
    }

    private func purchase() {
        guard let plan = viewModel.selectedPlan else { return }
        work {
            let result = await store.purchase(plan)
            if result == .success {
                MembershipAnalytics.log(.purchaseSuccess(plan: plan))
                dismiss()
            }
            viewModel.finishPurchase(result)
        }
    }

    private func restore() {
        work {
            let succeeded = await store.restore()
            // 已恢復時付費牆自己關閉，不另外提示
            if !store.status.isEntitled {
                viewModel.notice = .afterRestore(succeeded: succeeded, isEntitled: false)
            }
        }
    }

    private func redeem() {
        work { await store.presentOfferCodeRedeemSheet() }
    }
}

extension View {
    /// 購買、恢復後的提示
    func membershipNotice(_ notice: Binding<PaywallNotice?>) -> some View {
        alert(notice.wrappedValue.map { String.localized(String.LocalizationValue($0.messageKey)) } ?? "",
              isPresented: Binding(get: { notice.wrappedValue != nil }, set: { if !$0 { notice.wrappedValue = nil } })) {
            // 確定
            Button("commonOK") {}
        }
    }
}

#if DEBUG
#Preview {
    PaywallView(reason: .productPerformance)
        .environmentObject(MembershipStore(status: .none))
}
#endif
