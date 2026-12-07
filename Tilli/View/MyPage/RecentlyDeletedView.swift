//
//  RecentlyDeletedView.swift
//  Tilli
//
//  最近刪除的場次清單。一般模式每列可「復原」；右上「編輯」進入選取模式（比照場次頁），
//  下方按鈕沒選時是「全部復原」「全部刪除」，有選時是「復原」「刪除」。每個動作都先確認。
//  會員功能（目前還沒有權限檢查，所有人都能用）。
//

import SwiftUI

struct RecentlyDeletedView: View {

    @EnvironmentObject private var eventRepository: EventRepository
    @StateObject private var viewModel = RecentlyDeletedViewModel()

    var body: some View {
        ZStack(alignment: .bottom) {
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
                    // 編輯模式下避開下方動作列
                    .padding(.bottom, viewModel.isEditing ? 70 : 0)
                }
            }

            if viewModel.isEditing {
                actionBar
            }
        }
        .background(DesignSystem.ColorToken.paper.ignoresSafeArea())
        // 最近刪除
        .navigationTitle(String.localized("recentlyDeletedTitle"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if !viewModel.rows.isEmpty {
                    Button {
                        viewModel.toggleEditing()
                    } label: {
                        // 編輯／完成
                        Text(viewModel.isEditing ? "commonDone" : "inventoryMenuEdit")
                    }
                }
            }
        }
        .animation(.easeInOut(duration: 0.3), value: viewModel.isEditing)
        .onAppear { viewModel.load(using: eventRepository) }
        .alert(
            pendingTitle,
            isPresented: Binding(
                get: { viewModel.pendingAction != nil },
                set: { if !$0 { viewModel.pendingAction = nil } }
            )
        ) {
            // 取消
            Button("commonCancel", role: .cancel) { viewModel.pendingAction = nil }
            if case .delete = viewModel.pendingAction {
                // 刪除
                Button("commonDelete", role: .destructive) {
                    // 先記下動作：視窗關閉時會清空 pendingAction
                    if let action = viewModel.pendingAction {
                        Task { await viewModel.confirm(action, using: eventRepository) }
                    }
                }
            } else {
                // 復原
                Button("recentlyDeletedRestore") {
                    // 先記下動作：視窗關閉時會清空 pendingAction
                    if let action = viewModel.pendingAction {
                        Task { await viewModel.confirm(action, using: eventRepository) }
                    }
                }
            }
        } message: {
            if case .delete = viewModel.pendingAction {
                // 刪除後無法復原。
                Text("recentlyDeletedDeleteConfirmMessage")
            } else {
                // 場次和裡面的類別、商品會回到場次列表。
                Text("recentlyDeletedRestoreConfirmMessage")
            }
        }
    }

    private var pendingTitle: String {
        switch viewModel.pendingAction {
        case let .restore(_, title), let .delete(_, title): return title
        case nil: return ""
        }
    }

    // MARK: - 列

    private func rowView(_ row: RecentlyDeletedViewModel.Row) -> some View {
        HStack(spacing: DesignSystem.Spacing.sm) {
            if viewModel.isEditing {
                let isSelected = viewModel.selectedIds.contains(row.id)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundColor(isSelected ? DesignSystem.ColorToken.ink : DesignSystem.ColorToken.muted)
            }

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

                if !viewModel.isEditing {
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
        .contentShape(Rectangle())
        .onTapGesture {
            if viewModel.isEditing { viewModel.toggleSelection(row.id) }
        }
    }

    // MARK: - 下方動作列（比照場次頁的選取動作列）

    private var actionBar: some View {
        HStack {
            Button {
                viewModel.requestRestoreTargets()
            } label: {
                // 復原／全部復原
                Text(viewModel.hasSelection ? "recentlyDeletedRestore" : "recentlyDeletedRestoreAll")
                    .padding(.vertical, DesignSystem.Spacing.xs)
                    .padding(.horizontal, DesignSystem.Spacing.sm)
                    .contentShape(Rectangle())
            }

            Spacer()

            Button {
                viewModel.requestDeleteTargets()
            } label: {
                // 刪除／全部刪除
                Text(viewModel.hasSelection ? "commonDelete" : "recentlyDeletedDeleteAll")
                    .foregroundColor(DesignSystem.ColorToken.alertRed)
                    .padding(.vertical, DesignSystem.Spacing.xs)
                    .padding(.horizontal, DesignSystem.Spacing.sm)
                    .contentShape(Rectangle())
            }
        }
        .padding(.horizontal, DesignSystem.Spacing.sm)
        .padding(.vertical, DesignSystem.Spacing.sm)
        .frame(maxWidth: .infinity)
        .background(DesignSystem.ColorToken.cardSurface)
        .contentShape(Rectangle())
    }
}
