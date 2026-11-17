//
//  RecentlyDeletedView.swift
//  Tilli
//
//  最近刪除的場次清單，按「復原」先確認再復原。會員功能，權限檢查於第 4 批加入。
//

import SwiftUI

struct RecentlyDeletedView: View {

    @EnvironmentObject private var eventRepository: EventRepository
    @StateObject private var viewModel = RecentlyDeletedViewModel()

    var body: some View {
        ScrollView {
            if viewModel.rows.isEmpty {
                // 沒有最近刪除的場次
                EmptyStateView(
                    systemImage: "trash",
                    title: String.localized("recentlyDeletedEmpty"),
                    message: String.localized("recentlyDeletedEmptyMessage")
                )
            } else {
                LazyVStack(spacing: DesignSystem.Spacing.sm) {
                    ForEach(viewModel.rows) { row in
                        rowView(row)
                    }
                }
                .padding(DesignSystem.Spacing.md)
            }
        }
        .background(DesignSystem.ColorToken.paper.ignoresSafeArea())
        // 最近刪除
        .navigationTitle(String.localized("recentlyDeletedTitle"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { viewModel.load(using: eventRepository) }
        // 復原「%@」？
        .alert(
            String.localized("recentlyDeletedRestoreConfirmTitle \(viewModel.pendingRestore?.title ?? "")"),
            isPresented: Binding(
                get: { viewModel.pendingRestore != nil },
                set: { if !$0 { viewModel.pendingRestore = nil } }
            )
        ) {
            // 取消
            Button("commonCancel", role: .cancel) { viewModel.pendingRestore = nil }
            // 復原
            Button("recentlyDeletedRestore") {
                viewModel.confirmRestore(using: eventRepository)
            }
        } message: {
            // 場次和裡面的類別、商品會回到場次列表。
            Text("recentlyDeletedRestoreConfirmMessage")
        }
    }

    private func rowView(_ row: RecentlyDeletedViewModel.Row) -> some View {
        HStack(spacing: DesignSystem.Spacing.md) {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.xxs) {
                Text(verbatim: row.title)
                    .font(DesignSystem.Typography.body)
                    .fontWeight(.semibold)
                    .foregroundColor(DesignSystem.ColorToken.ink)
                Text(verbatim: row.dateText)
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.ColorToken.muted)
                // 刪除於 %@・%lld 天後永久移除
                Text(verbatim: "\(String.localized("recentlyDeletedDeletedAt \(row.deletedAtText)"))・\(String.localized("recentlyDeletedDaysLeft \(row.daysLeft)"))")
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.ColorToken.muted)
            }

            Spacer(minLength: DesignSystem.Spacing.xs)

            // 次要按鈕：靜謐填色底＋墨黑字
            Button {
                viewModel.requestRestore(row)
            } label: {
                // 復原
                Text("recentlyDeletedRestore")
                    .font(DesignSystem.Typography.body)
                    .foregroundColor(DesignSystem.ColorToken.ink)
                    .padding(.horizontal, DesignSystem.Spacing.md)
                    .padding(.vertical, DesignSystem.Spacing.xs)
                    .background(DesignSystem.ColorToken.quietFill)
                    .clipShape(RoundedRectangle(cornerRadius: DesignSystem.Radius.sm))
            }
            .buttonStyle(.plain)
        }
        .padding(DesignSystem.Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DesignSystem.ColorToken.cardSurface)
        .cornerRadius(DesignSystem.Radius.md)
        .shadow(
            color: DesignSystem.Shadow.cardColor,
            radius: DesignSystem.Shadow.cardRadius,
            x: DesignSystem.Shadow.cardX,
            y: DesignSystem.Shadow.cardY
        )
    }
}
