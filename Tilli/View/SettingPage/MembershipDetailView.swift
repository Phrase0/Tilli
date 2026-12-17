//
//  MembershipDetailView.swift
//  Tilli
//
//  會員管理頁：目前狀態、到期或續訂日、管理訂閱（開 iOS 的訂閱設定，取消也在那裡）、恢復購買、兌換優惠碼。
//

import SwiftUI

struct MembershipDetailView: View {
    @EnvironmentObject private var store: MembershipStore
    @State private var notice: PaywallNotice?
    @State private var isWorking = false

    var body: some View {
        ScrollView {
            VStack(spacing: DesignSystem.Spacing.lg) {
                MembershipCard(status: store.status)
                if let date = shownDate { dateRow(date) }
                VStack(spacing: DesignSystem.Spacing.sm) {
                    // 管理訂閱
                    actionButton("membershipManageSubscription") { await store.openManageSubscriptions() }
                    // 恢復購買
                    actionButton("membershipRestore") {
                        let succeeded = await store.restore()
                        notice = .afterRestore(succeeded: succeeded, isEntitled: store.status.isEntitled)
                    }
                    // 兌換優惠碼
                    actionButton("membershipRedeemCode") { await store.presentOfferCodeRedeemSheet() }
                    // 「管理訂閱」會開啟 iOS 的訂閱設定，取消也在那裡。
                    Text("membershipManageHint")
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.ColorToken.muted)
                }
            }
            .padding(DesignSystem.Spacing.md)
        }
        .background(DesignSystem.ColorToken.paper)
        // 會員
        .navigationTitle(String.localized("membershipDetailTitle"))
        .navigationBarTitleDisplayMode(.inline)
        .overlay { if isWorking { ProgressView() } }
        .membershipNotice($notice)
    }

    /// 確認續訂中的日期是緩衝結束，不是到期或續訂日，不顯示
    private var shownDate: Date? {
        if case .confirmingRenewal = store.status { return nil }
        return store.status.validUntil
    }

    private func dateRow(_ date: Date) -> some View {
        HStack {
            Text(dateTitle)
                .foregroundColor(DesignSystem.ColorToken.ink)
            Spacer()
            Text(verbatim: DateFormatter.standardDate.string(from: date))
                .foregroundColor(DesignSystem.ColorToken.muted)
        }
        .font(DesignSystem.Typography.body)
        .cardContainer()
    }

    private var dateTitle: LocalizedStringKey {
        switch store.status {
        case .trial: return "membershipDateTrialEnds" // 試用結束
        case .member: return "membershipDateRenews" // 下次扣款
        default: return "membershipDateEnds" // 結束日
        }
    }

    private func actionButton(_ title: LocalizedStringKey, action: @escaping () async -> Void) -> some View {
        Button {
            isWorking = true
            Task {
                await action()
                isWorking = false
            }
        } label: {
            ActionButtonLabel(title: title, kind: .secondary)
        }
        .buttonStyle(.plain)
        .disabled(isWorking)
    }
}

#if DEBUG
#Preview {
    NavigationStack { MembershipDetailView() }
        .environmentObject(MembershipStore(status: .member(renewsAt: Date().addingTimeInterval(86_400 * 20))))
}
#endif
