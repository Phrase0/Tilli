//
//  InventoryBundleDetailView.swift
//  Tilli
//
//  Created by Peiyun on 2026/12/7.
//
//  套餐／組合詳細頁（管理商品清單點套餐進來）：價格、狀態、成員或候選商品與各自庫存；
//  右上 ⋯：編輯、下架／上架、刪除。點成員進商品詳細頁（導覽單向，商品頁不連回套餐）。
//  這一頁不調庫存。不是這台的場次只能看。
//

import SwiftUI

struct InventoryBundleDetailView: View {
    @StateObject private var viewModel: InventoryBundleDetailViewModel
    @EnvironmentObject private var bundleRepository: BundleRepository
    @Environment(\.dismiss) private var dismiss

    /// 編輯套餐表單
    @State private var isEditing = false
    /// 點成員推入的商品詳細頁
    @State private var memberProductId: UUID?

    /// 這一頁（或從這裡進的商品頁）寫入後通知清單重新載入
    private let onChanged: () -> Void
    /// 刪除成功（返回清單後由清單判斷要不要顯示改價提醒）
    private let onDeleted: () -> Void

    init(dataSource: EventDataSource, bundleId: UUID,
         onChanged: @escaping () -> Void, onDeleted: @escaping () -> Void) {
        _viewModel = StateObject(wrappedValue: InventoryBundleDetailViewModel(dataSource: dataSource, bundleId: bundleId))
        self.onChanged = onChanged
        self.onDeleted = onDeleted
    }

    var body: some View {
        Group {
            if let bundle = viewModel.bundle {
                content(bundle)
            } else {
                Color.clear
            }
        }
        .background(DesignSystem.ColorToken.paper)
        .navigationTitle(Text(verbatim: viewModel.bundle?.name ?? ""))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if viewModel.isEditable, let bundle = viewModel.bundle {
                ToolbarItem(placement: .navigationBarTrailing) {
                    actionMenu(bundle)
                }
            }
        }
        .navigationDestination(isPresented: $isEditing) {
            if let bundle = viewModel.bundle {
                let dataSource = viewModel.dataSource
                BundleFormView(kind: bundle.kind, editing: bundle, event: dataSource.event,
                               bundles: dataSource.bundles, products: dataSource.products,
                               categories: dataSource.categories, onSave: {
                    viewModel.loadData()
                    onChanged()
                }, onRepriceReminder: { viewModel.noteRepriceSaved() })
            }
        }
        .navigationDestination(item: $memberProductId) { productId in
            InventoryProductDetailView(dataSource: viewModel.dataSource, productId: productId) {
                viewModel.loadData()
                onChanged()
            }
        }
        // 從套餐表單返回：表單已關閉，顯示待處理的改價提醒
        .onChange(of: isEditing) { _, isOpen in
            if !isOpen { viewModel.presentPendingRepriceReminder() }
        }
        .alert(item: $viewModel.alert) { alert(for: $0) }
        // 確認視窗關閉後才顯示按鈕動作的結果（例如刪除失敗）
        .onChange(of: viewModel.alert == nil) { _, isClosed in
            if isClosed { viewModel.alertDidDismiss() }
        }
        // 套餐被刪除 → 返回清單
        .onChange(of: viewModel.bundle == nil) { _, isGone in
            if isGone { dismiss() }
        }
        .repriceReminderAlert(isPresented: $viewModel.showsRepriceReminder, dataSource: viewModel.dataSource)
        .onAppear {
            viewModel.updateRepositories(bundleRepository: bundleRepository)
        }
    }

    // MARK: - ⋯ 選單

    private func actionMenu(_ bundle: BundleModel) -> some View {
        Menu {
            Button { isEditing = true } label: {
                // 編輯
                Label("inventoryMenuEdit", systemImage: "pencil")
            }
            Button { viewModel.toggleDisabled(); onChanged() } label: {
                if bundle.isDisabled {
                    // 上架
                    Label("bundleMenuEnable", systemImage: "arrow.uturn.backward")
                } else {
                    // 下架
                    Label("inventoryMenuDisable", systemImage: "minus.circle")
                }
            }
            Button(role: .destructive) { viewModel.handleDeleteAction() } label: {
                // 刪除
                Label("inventoryMenuDelete", systemImage: "trash")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        // 更多動作
        .accessibilityLabel(Text("inventoryDetailMoreActions"))
    }

    private func alert(for kind: InventoryBundleDetailAlertKind) -> Alert {
        switch kind {
        case .confirmDelete(let name):
            // 確認刪除 / 確定要刪除「%@」嗎？ / 刪除 / 取消
            return Alert(
                title: Text("productDetailConfirmDeleteTitle"),
                message: Text("bundleDeleteConfirm \(name)"),
                primaryButton: .destructive(Text("commonDelete")) {
                    if viewModel.confirmAlert(kind) {
                        onChanged()
                        onDeleted()
                    }
                },
                secondaryButton: .cancel(Text("commonCancel"))
            )
        case .reminder(let message):
            // 提醒 / 好
            return Alert(
                title: Text("commonReminder"),
                message: Text(message),
                dismissButton: .default(Text("commonOK"))
            )
        }
    }

    // MARK: - 內容

    private func content(_ bundle: BundleModel) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                summaryCard(bundle)

                // 內容／候選商品（點商品進它的庫存頁）
                Text(bundle.kind == .fixed
                     ? LocalizedStringKey("inventoryBundleMembers")
                     : LocalizedStringKey("inventoryComboCandidates"))
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.ColorToken.muted)

                LazyVStack(spacing: 0) {
                    ForEach(Array(viewModel.members.enumerated()), id: \.element.id) { index, member in
                        if index > 0 { Divider().padding(.leading, DesignSystem.Spacing.sm) }
                        Button { memberProductId = member.id } label: {
                            InventoryProductRow(item: member)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .inventoryRowGroup()
            }
            .padding(DesignSystem.Spacing.md)
        }
    }

    private func summaryCard(_ bundle: BundleModel) -> some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.xxs) {
                // 價格
                Text("inventoryBundlePriceLabel")
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.ColorToken.muted)
                Text(verbatim: viewModel.priceText)
                    .font(DesignSystem.Typography.title1)
                    .foregroundColor(bundle.isDisabled ? DesignSystem.ColorToken.muted : DesignSystem.ColorToken.ink)
                if let comboCount = viewModel.comboCountText {
                    Text(verbatim: comboCount)
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.ColorToken.muted)
                }
            }
            Spacer()
            HStack(spacing: DesignSystem.Spacing.xxs) {
                if viewModel.statusIsAlert {
                    Image(systemName: "exclamationmark.triangle.fill")
                }
                Text(verbatim: viewModel.statusText)
                    .lineLimit(2)
            }
            .font(DesignSystem.Typography.caption)
            .foregroundColor(viewModel.statusIsAlert ? DesignSystem.ColorToken.alertRed : DesignSystem.ColorToken.muted)
            .padding(.horizontal, DesignSystem.Spacing.sm)
            .padding(.vertical, DesignSystem.Spacing.xxs)
            .background(Capsule().fill(viewModel.statusIsAlert
                                       ? DesignSystem.ColorToken.alertRed.opacity(0.1)
                                       : DesignSystem.ColorToken.quietFill))
        }
        .padding(DesignSystem.Spacing.md)
        .background(DesignSystem.ColorToken.cardSurface)
        .clipShape(RoundedRectangle(cornerRadius: DesignSystem.Radius.md))
    }
}
