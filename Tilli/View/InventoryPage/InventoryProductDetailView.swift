//
//  InventoryProductDetailView.swift
//  Tilli
//
//  Created by Peiyun on 2026/12/7.
//
//  商品詳細頁（管理商品清單或套餐詳細頁點商品進來）：現有庫存、調整庫存、依日分組的異動紀錄；
//  右上 ⋯：編輯、下架／上架、刪除（沒賣過才有），只有從清單進來才有。不是這台的場次只能看。
//  導覽單向：這一頁不連到套餐。
//

import SwiftUI

struct InventoryProductDetailView: View {
    @StateObject private var viewModel: InventoryProductDetailViewModel
    @EnvironmentObject private var productRepository: ProductRepository
    @Environment(\.dismiss) private var dismiss

    /// 調整庫存面板
    @State private var isAdjusting = false
    /// 編輯商品表單
    @State private var isEditing = false

    /// 這一頁寫入後通知上一頁重新載入
    private let onChanged: () -> Void
    /// 刪除商品影響到套餐／組合（一併刪除或組合少了品項）時通知清單（共用中的場次要提醒改價）
    private let onBundlesAffected: () -> Void

    /// 從清單進來：可以編輯、下架、刪除
    init(dataSource: EventDataSource, productId: UUID,
         onChanged: @escaping () -> Void, onBundlesAffected: @escaping () -> Void) {
        _viewModel = StateObject(wrappedValue: InventoryProductDetailViewModel(
            dataSource: dataSource, productId: productId, isOpenedFromBundle: false))
        self.onChanged = onChanged
        self.onBundlesAffected = onBundlesAffected
    }

    /// 從套餐詳細頁點成員進來：只能看庫存、調整庫存（沒有 ⋯，不會刪到商品）
    init(memberOf dataSource: EventDataSource, productId: UUID, onChanged: @escaping () -> Void) {
        _viewModel = StateObject(wrappedValue: InventoryProductDetailViewModel(
            dataSource: dataSource, productId: productId, isOpenedFromBundle: true))
        self.onChanged = onChanged
        self.onBundlesAffected = {}
    }

    var body: some View {
        Group {
            if let product = viewModel.product {
                content(product)
            } else {
                Color.clear
            }
        }
        .background(DesignSystem.ColorToken.paper)
        .navigationTitle(Text(verbatim: viewModel.product?.name ?? ""))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if viewModel.showsActionMenu, let product = viewModel.product {
                ToolbarItem(placement: .navigationBarTrailing) {
                    actionMenu(product)
                }
            }
        }
        .sheet(isPresented: $isAdjusting) {
            if let product = viewModel.product {
                StockAdjustmentView(product: product) {
                    viewModel.loadData()
                    onChanged()
                }
            }
        }
        .navigationDestination(isPresented: $isEditing) {
            if let product = viewModel.product {
                let dataSource = viewModel.dataSource
                AddNewProductView(event: dataSource.event, categories: dataSource.categories,
                                  products: dataSource.products, transactionIndex: dataSource.transactionIndex,
                                  productToEdit: product, onSave: {
                    viewModel.loadData()
                    onChanged()
                }, onRepriceReminder: { viewModel.noteRepriceSaved() })
            }
        }
        // 從商品表單返回：表單已關閉，顯示待處理的改價提醒
        .onChange(of: isEditing) { _, isOpen in
            if !isOpen { viewModel.presentPendingRepriceReminder() }
        }
        .alert(item: $viewModel.alert) { alert(for: $0) }
        // 確認視窗關閉後才顯示按鈕動作的結果（例如刪除失敗）
        .onChange(of: viewModel.alert == nil) { _, isClosed in
            if isClosed { viewModel.alertDidDismiss() }
        }
        // 商品被刪除 → 返回上一頁
        .onChange(of: viewModel.product == nil) { _, isGone in
            if isGone { dismiss() }
        }
        .repriceReminderAlert(isPresented: $viewModel.showsRepriceReminder, dataSource: viewModel.dataSource)
        .onAppear {
            viewModel.updateRepositories(productRepository: productRepository)
        }
    }

    // MARK: - ⋯ 選單

    private func actionMenu(_ product: ProductModel) -> some View {
        Menu {
            Button { isEditing = true } label: {
                // 編輯
                Label("inventoryMenuEdit", systemImage: "pencil")
            }
            if product.isDisabled {
                Button { viewModel.handleRestoreAction() } label: {
                    // 上架
                    Label("bundleMenuEnable", systemImage: "arrow.uturn.backward")
                }
            } else {
                Button { viewModel.handleDisableAction() } label: {
                    // 下架
                    Label("inventoryMenuDisable", systemImage: "minus.circle")
                }
            }
            if viewModel.canDelete {
                Button(role: .destructive) { viewModel.handleDeleteAction() } label: {
                    // 刪除
                    Label("inventoryMenuDelete", systemImage: "trash")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        // 更多動作
        .accessibilityLabel(Text("inventoryDetailMoreActions"))
    }

    private func alert(for kind: InventoryProductDetailAlertKind) -> Alert {
        let confirm = {
            viewModel.confirmAlert(kind)
            onChanged()
            if viewModel.didAffectBundles { onBundlesAffected() }
        }
        switch kind {
        case .confirmRestore:
            // 確認上架 / 確定要重新上架此商品嗎？ / 確認 / 取消
            return Alert(
                title: Text("productDetailConfirmRestoreTitle"),
                message: Text("productDetailConfirmRestoreMessage"),
                primaryButton: .default(Text("commonConfirm"), action: confirm),
                secondaryButton: .cancel(Text("commonCancel"))
            )
        case .confirmDisable:
            // 確認下架 / 確認 / 取消
            return Alert(
                title: Text("productDetailConfirmDisableTitle"),
                message: nil,
                primaryButton: .default(Text("commonConfirm"), action: confirm),
                secondaryButton: .cancel(Text("commonCancel"))
            )
        case .confirmDelete(let title, let message):
            // 確認刪除 / 刪除 / 取消
            return Alert(
                title: title.map { Text($0) } ?? Text("productDetailConfirmDeleteTitle"),
                message: Text(message),
                primaryButton: .destructive(Text("commonDelete"), action: confirm),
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

    private func content(_ product: ProductModel) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                stockCard(product)

                if viewModel.canAdjustStock {
                    Button { isAdjusting = true } label: {
                        // 調整庫存
                        BackupButtonLabel(title: "stockAdjustTitle")
                    }
                    .buttonStyle(.plain)
                }

                ReportTimeRangeSelector(event: viewModel.event, now: viewModel.today(),
                                        selectedRange: $viewModel.selectedTimeRange)

                // 異動紀錄
                Text("inventoryChangeRecords")
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.ColorToken.muted)

                if viewModel.days.isEmpty {
                    // 此時間範圍內無異動紀錄
                    Text("inventoryChangeNoRecord")
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.ColorToken.muted)
                } else {
                    ForEach(viewModel.days) { day in
                        daySection(day)
                    }
                }
            }
            .padding(DesignSystem.Spacing.md)
        }
    }

    private func stockCard(_ product: ProductModel) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.xxs) {
                // 現有庫存
                Text("inventoryChangeCurrentStock")
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.ColorToken.muted)
                HStack(alignment: .firstTextBaseline, spacing: DesignSystem.Spacing.xxs) {
                    Text(verbatim: "\(product.stock)")
                        .font(DesignSystem.Typography.display)
                        .foregroundColor(product.isDisabled ? DesignSystem.ColorToken.muted : DesignSystem.ColorToken.ink)
                    // 件
                    Text("inventoryChangeUnit")
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.ColorToken.muted)
                }
            }
            Spacer()
            if product.isDisabled {
                // 已下架
                TagLabel("bundleMemberDisabledTag")
            } else if let warning = viewModel.stockWarning {
                HStack(spacing: DesignSystem.Spacing.xxs) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text(verbatim: warning)
                }
                .font(DesignSystem.Typography.caption)
                .foregroundColor(DesignSystem.ColorToken.alertRed)
                .padding(.horizontal, DesignSystem.Spacing.sm)
                .padding(.vertical, DesignSystem.Spacing.xxs)
                .background(Capsule().fill(DesignSystem.ColorToken.alertRed.opacity(0.1)))
            }
        }
        .padding(DesignSystem.Spacing.md)
        .background(DesignSystem.ColorToken.cardSurface)
        .clipShape(RoundedRectangle(cornerRadius: DesignSystem.Radius.md))
    }

    // MARK: - 異動紀錄

    private func daySection(_ day: InventoryChangeDay) -> some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.xs) {
            Text(verbatim: viewModel.dayTitle(day))
                .font(DesignSystem.Typography.caption)
                .foregroundColor(DesignSystem.ColorToken.muted)
            VStack(spacing: 0) {
                ForEach(day.entries) { entry in
                    switch entry {
                    case .sales(let summary):
                        salesRow(summary)
                    case .change(let change):
                        changeRow(reason: change.displayReasonName, change: change)
                    }
                }
            }
            .padding(.horizontal, DesignSystem.Spacing.sm)
            .background(DesignSystem.ColorToken.cardSurface)
            .clipShape(RoundedRectangle(cornerRadius: DesignSystem.Radius.md))
        }
    }

    /// 一天的銷售出庫合成一列；點一下展開單筆
    private func salesRow(_ summary: InventorySalesSummary) -> some View {
        let isExpanded = viewModel.isSalesExpanded(summary)
        return VStack(spacing: 0) {
            Button { viewModel.toggleSales(summary) } label: {
                HStack(spacing: DesignSystem.Spacing.xs) {
                    reasonPill(InventoryChangeReason.salesOut.displayName)
                    Text(verbatim: viewModel.changeText(summary.total))
                        .fontWeight(.semibold)
                    Text(verbatim: viewModel.salesCountText(summary))
                        .foregroundColor(DesignSystem.ColorToken.muted)
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .foregroundColor(DesignSystem.ColorToken.muted)
                    Spacer()
                    Text(verbatim: viewModel.timeRangeText(summary))
                        .foregroundColor(DesignSystem.ColorToken.muted)
                }
                .font(DesignSystem.Typography.caption)
                .padding(.vertical, DesignSystem.Spacing.xs)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                ForEach(summary.changes) { change in
                    changeRow(reason: nil, change: change)
                        .padding(.leading, DesignSystem.Spacing.md)
                }
            }
        }
    }

    /// 一筆異動：原因（銷售明細不重複顯示）、變化量、來自〈套餐〉、裝置名稱、時間
    private func changeRow(reason: String?, change: InventoryChangeModel) -> some View {
        HStack(spacing: DesignSystem.Spacing.xs) {
            if let reason {
                reasonPill(reason)
            }
            Text(verbatim: viewModel.changeText(change.change))
                .fontWeight(.semibold)
            if let bundleName = change.bundleName {
                // 來自〈%@〉
                Text("inventoryChangeFromBundle \(bundleName)")
                    .foregroundColor(DesignSystem.ColorToken.muted)
                    .lineLimit(1)
            }
            Spacer()
            if viewModel.showsDeviceNames, !change.deviceName.isEmpty {
                Text(verbatim: change.deviceName)
                    .foregroundColor(DesignSystem.ColorToken.muted)
                    .lineLimit(1)
            }
            Text(verbatim: viewModel.timeText(change.timestamp))
                .foregroundColor(DesignSystem.ColorToken.muted)
        }
        .font(DesignSystem.Typography.caption)
        .padding(.vertical, DesignSystem.Spacing.xs)
    }

    private func reasonPill(_ text: String) -> some View {
        Text(verbatim: text)
            .fontWeight(.medium)
            .padding(.horizontal, DesignSystem.Spacing.xs)
            .padding(.vertical, DesignSystem.Spacing.xxs)
            .background(Capsule().fill(DesignSystem.ColorToken.quietFill))
    }
}
