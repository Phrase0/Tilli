//
//  InventoryView.swift
//  Tilli
//
//  Created by Peiyun on 2025/1/12.
//

import SwiftUI

/// 商品／套餐／組合表單要顯示哪個內容，由容器（EventWorkspaceView）持有並決定何時 push。
enum InventoryFormTarget: Identifiable, Hashable {
    case new
    case edit(ProductModel)
    case newBundle(BundleKind)
    case editBundle(BundleModel)

    var id: String {
        switch self {
        case .new:
            return "new"
        case .edit(let product):
            return product.id.uuidString
        case .newBundle(let kind):
            return "newBundle-\(kind.rawValue)"
        case .editBundle(let bundle):
            return "bundle-\(bundle.id.uuidString)"
        }
    }
}

struct InventoryView: View {
    @ObservedObject var viewModel: InventoryViewModel
    @Binding var showShareSheet: Bool
    @Binding var formTarget: InventoryFormTarget?

    @EnvironmentObject var productRepository: ProductRepository
    @EnvironmentObject var bundleRepository: BundleRepository

    @State private var bundlePendingDeletion: BundleModel?

    init(
        viewModel: InventoryViewModel,
        showShareSheet: Binding<Bool>,
        formTarget: Binding<InventoryFormTarget?>
    ) {
        self.viewModel = viewModel
        self._showShareSheet = showShareSheet
        self._formTarget = formTarget
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            VStack(spacing: 0) {
                // 時間範圍選擇器
                ReportTimeRangeSelector(event: viewModel.event, now: viewModel.today(), selectedRange: $viewModel.selectedTimeRange)
                    .padding(.horizontal, DesignSystem.Spacing.md)
                    .padding(.top, DesignSystem.Spacing.xs)
                if !viewModel.event.isOwnedByThisDevice {
                    // 這是 %@ 的場次，只能收銀、作廢。要修改請在那台改完再傳過來。
                    Text("ownershipReadOnlyHint \(viewModel.event.ownership.deviceName ?? String.localized("ownershipNewPhone"))")
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.ColorToken.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, DesignSystem.Spacing.md)
                        .padding(.top, DesignSystem.Spacing.xs)
                }
                // 商品列表（按類別分組）
                productList
            }

            // 場次內還沒有商品 → 直接新增商品；有商品後才能建套餐／組合，選單貼著 ＋ 彈出。
            // 不是這台的場次不能新增商品、套餐
            if !viewModel.event.isOwnedByThisDevice {
                EmptyView()
            } else if viewModel.hasAnyProduct {
                FloatingActionMenu(systemImage: "plus") {
                    Button { formTarget = .new } label: {
                        // 新增商品
                        Label("bundleAddMenuProduct", systemImage: "shippingbox")
                    }
                    Button { formTarget = .newBundle(.fixed) } label: {
                        // 新增套餐
                        Label("bundleAddMenuFixed", systemImage: "takeoutbag.and.cup.and.straw")
                    }
                    Button { formTarget = .newBundle(.chooseAny) } label: {
                        // 新增組合
                        Label("bundleAddMenuCombo", systemImage: "square.stack.3d.up")
                    }
                }
            } else {
                FloatingActionButton(systemImage: "plus") {
                    formTarget = .new
                }
            }
        }
        .background(DesignSystem.ColorToken.paper)
        // 確認刪除 / 確定要刪除「%@」嗎？
        .alert(
            "productDetailConfirmDeleteTitle",
            isPresented: Binding(
                get: { bundlePendingDeletion != nil },
                set: { if !$0 { bundlePendingDeletion = nil } }
            ),
            presenting: bundlePendingDeletion
        ) { bundle in
            Button("commonDelete", role: .destructive) {
                viewModel.deleteBundle(bundle.id)
            }
            Button("commonCancel", role: .cancel) { }
        } message: { bundle in
            Text("bundleDeleteConfirm \(bundle.name)")
        }
        // 套餐刪除確認關閉後才顯示結果（例如存檔失敗）
        .onChange(of: bundlePendingDeletion == nil) { _, isClosed in
            if isClosed { viewModel.alertDidDismiss() }
        }
        .shareSheet(
            isPresented: $showShareSheet,
            activityItems: { viewModel.currentShareItems },
            excludedTypes: UIActivity.ActivityType.defaultExcludedTypes,
            onComplete: { completed in
                if completed {
                    viewModel.handleExportSuccess()
                }
            }
        )
        // 匯出成功
        .alert("inventoryChangeExportSuccess", isPresented: $viewModel.showingExportAlert) {
            // 確定
            Button("commonConfirm") { }
        } message: {
            // 報表已成功匯出
            Text("inventoryChangeExportSuccessMessage")
        }
        .alert("exportFailedTitle", isPresented: $viewModel.showingExportFailed) {
            Button("commonConfirm") { }
        } message: {
            // 無法產生 Excel 檔案，請再試一次
            Text("exportFailedMessage")
        }
        .alert(item: $viewModel.alert) { alert(for: $0) }
        // 確認視窗關閉後才顯示按鈕動作的結果（例如刪除失敗）
        .onChange(of: viewModel.alert == nil) { _, isClosed in
            if isClosed { viewModel.alertDidDismiss() }
        }
        .onAppear {
            viewModel.updateRepositories(productRepository: productRepository, bundleRepository: bundleRepository)
        }
    }

    // MARK: - Alert

    private func alert(for kind: InventoryAlertKind) -> Alert {
        switch kind {
        case .confirmRestore:
            // 確認上架 / 確定要重新上架此商品嗎？ / 確認 / 取消
            return Alert(
                title: Text("productDetailConfirmRestoreTitle"),
                message: Text("productDetailConfirmRestoreMessage"),
                primaryButton: .default(Text("commonConfirm")) { viewModel.confirmAlert(kind) },
                secondaryButton: .cancel(Text("commonCancel"))
            )
        case .confirmDisable:
            // 確認下架 / 確認 / 取消
            return Alert(
                title: Text("productDetailConfirmDisableTitle"),
                message: nil,
                primaryButton: .default(Text("commonConfirm")) { viewModel.confirmAlert(kind) },
                secondaryButton: .cancel(Text("commonCancel"))
            )
        case .confirmDelete(_, let title, let message):
            // 確認刪除 / 刪除 / 取消
            return Alert(
                title: title.map { Text($0) } ?? Text("productDetailConfirmDeleteTitle"),
                message: Text(message),
                primaryButton: .destructive(Text("commonDelete")) { viewModel.confirmAlert(kind) },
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

    // MARK: - 商品列表（chip 列＋組合｜套餐｜類別…區塊；排序在「排序」畫面）

    private var productList: some View {
        Group {
            if viewModel.hasNoProducts {
                emptyState
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else if viewModel.isSearchEmpty {
                searchEmptyState
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else {
                SectionedScrollView(
                    ids: viewModel.sectionIDs,
                    title: sectionTitleText,
                    topPadding: DesignSystem.Spacing.sm,
                    // 底部留白，避免最後一張卡片被右下角 FAB 蓋住
                    bottomPadding: DesignSystem.Spacing.lg * 2
                ) { section in
                    sectionContent(section)
                }
            }
        }
    }

    private func sectionTitleText(_ section: InventorySectionID) -> Text {
        switch section {
        case .comboBundles:
            // 組合
            return Text("bundleChipCombo")
        case .fixedBundles:
            // 套餐
            return Text("bundleChipFixed")
        case .category(let categoryId):
            return Text(verbatim: viewModel.categoryTitle(categoryId))
        }
    }

    /// 一個區塊：標題（與收銀頁相同，跟內容一起捲動）＋卡片；已下架的商品留在原類別原位置
    private func sectionContent(_ section: InventorySectionID) -> some View {
        let bundleList = viewModel.bundleList
        return VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
            sectionTitle(sectionTitleText(section))
            switch section {
            case .comboBundles:
                ForEach(bundleList.comboBundles) { bundleRow($0, in: bundleList) }
            case .fixedBundles:
                ForEach(bundleList.fixedBundles) { bundleRow($0, in: bundleList) }
            case .category(let categoryId):
                ForEach(viewModel.getItemsForCategory(categoryId)) { item in
                    productRow(item)
                }
            }
        }
        .padding(.horizontal, DesignSystem.Spacing.md)
    }

    private func productRow(_ item: InventoryProductItem) -> some View {
        InventoryProductCard(
            item: item,
            filteredChanges: viewModel.filteredChanges(for: item),
            currency: viewModel.event.currency,
            showsDeviceNames: viewModel.showsDeviceNames,
            onToggle: { viewModel.toggleExpanded(for: item.id) },
            onEdit: {
                formTarget = .edit(item.product)
            },
            onDisable: { viewModel.handleDisableAction(for: item.id) },
            onRestore: { viewModel.handleRestoreAction(for: item.id) },
            onDelete: { viewModel.handleDeleteAction(for: item.id) },
            canDelete: viewModel.canDeleteProduct(item.id),
            isEditable: viewModel.event.isOwnedByThisDevice
        )
    }

    // MARK: - 套餐／組合

    /// 區塊標題：字級與收銀頁的類別標題相同（Body 半粗體）
    private func sectionTitle(_ title: Text) -> some View {
        HStack {
            title
                .font(DesignSystem.Typography.body)
                .fontWeight(.semibold)
                .foregroundColor(DesignSystem.ColorToken.ink)
            Spacer()
        }
    }

    private func bundleRow(_ bundle: BundleModel, in bundleList: InventoryBundleSummary) -> some View {
        InventoryBundleCard(
            bundle: bundle,
            summary: bundleList.summary(bundle),
            warning: bundleList.warning(bundle),
            currency: viewModel.event.currency,
            onEdit: { formTarget = .editBundle(bundle) },
            onToggleDisabled: { viewModel.setBundleDisabled(bundle.id, !bundle.isDisabled) },
            onDelete: { bundlePendingDeletion = bundle },
            isEditable: viewModel.event.isOwnedByThisDevice
        )
    }

    // MARK: - 空狀態

    private var emptyState: some View {
        EmptyStateView(
            systemImage: "shippingbox",
            // 尚無商品
            title: String.localized("inventoryChangeEmptyTitle"),
            // 請先在場次中新增商品
            message: String.localized("inventoryChangeEmptyMessage"),
            topPadding: 60
        )
    }

    private var searchEmptyState: some View {
        EmptyStateView(
            systemImage: "magnifyingglass",
            // 查無結果
            title: String.localized("inventoryChangeSearchNoResult"),
            // 找不到符合「%@」的商品
            message: String.localized("inventoryChangeSearchNoResultMessage \(viewModel.searchText)"),
            topPadding: 60
        )
    }
}
