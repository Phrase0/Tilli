//
//  InventoryView.swift
//  Tilli
//
//  Created by Peiyun on 2025/1/12.
//

import SwiftUI

/// 新增商品／套餐／組合表單（清單的 ＋），由容器（EventWorkspaceView）持有並決定何時 push。
/// 編輯在詳細頁的 ⋯ 選單。
enum InventoryFormTarget: Identifiable, Hashable {
    case new
    case newBundle(BundleKind)

    var id: String {
        switch self {
        case .new:
            return "new"
        case .newBundle(let kind):
            return "newBundle-\(kind.rawValue)"
        }
    }
}

/// 點清單列推入的詳細頁，由容器持有並宣告 navigationDestination
enum InventoryDetailTarget: Identifiable, Hashable {
    case product(UUID)
    case bundle(UUID)

    var id: String {
        switch self {
        case .product(let id): return "product-\(id.uuidString)"
        case .bundle(let id): return "bundle-\(id.uuidString)"
        }
    }
}

struct InventoryView: View {
    @ObservedObject var viewModel: InventoryViewModel
    @Binding var showShareSheet: Bool
    @Binding var formTarget: InventoryFormTarget?
    @Binding var detailTarget: InventoryDetailTarget?

    /// 捲動清單時收起鍵盤
    @FocusState private var isSearchFocused: Bool

    init(
        viewModel: InventoryViewModel,
        showShareSheet: Binding<Bool>,
        formTarget: Binding<InventoryFormTarget?>,
        detailTarget: Binding<InventoryDetailTarget?>
    ) {
        self.viewModel = viewModel
        self._showShareSheet = showShareSheet
        self._formTarget = formTarget
        self._detailTarget = detailTarget
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            VStack(spacing: 0) {
                if viewModel.hasAnyProduct {
                    // 搜尋商品、套餐
                    SearchField(prompt: String.localized("inventorySearchPrompt"), text: $viewModel.searchText,
                                isFocused: $isSearchFocused)
                        .padding(.horizontal, DesignSystem.Spacing.md)
                        .padding(.top, DesignSystem.Spacing.xs)
                }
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
        .onAppear {
            viewModel.loadData()
        }
    }

    // MARK: - 商品列表（chip 列＋組合｜套餐｜類別…區塊；排序在「排序」畫面）

    private var productList: some View {
        Group {
            if !viewModel.hasAnyProduct {
                emptyState
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else if viewModel.isSearchEmpty {
                searchEmptyState
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else {
                SectionedScrollView(
                    ids: viewModel.sectionIDs,
                    // 搜尋中隱藏 chip 列
                    showsChipRow: !viewModel.isSearching,
                    title: sectionTitleText,
                    topPadding: DesignSystem.Spacing.sm,
                    // 底部留白，避免最後一張卡片被右下角 FAB 蓋住
                    bottomPadding: DesignSystem.Spacing.lg * 2,
                    onUserScroll: { isSearchFocused = false }
                ) { id in
                    sectionContent(id)
                }
            }
        }
    }

    private func sectionTitleText(_ id: InventorySectionID) -> Text {
        Text(verbatim: viewModel.sections.first { $0.id == id }?.title ?? "")
    }

    /// 一個區塊：標題（與收銀頁相同，跟內容一起捲動）＋一組列；列的資料已由 VM 算好
    private func sectionContent(_ id: InventorySectionID) -> some View {
        let section = viewModel.sections.first { $0.id == id }
        return VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
            sectionTitle(sectionTitleText(id))
            if let section {
                LazyVStack(spacing: 0) {
                    ForEach(Array(section.bundles.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { rowDivider }
                        Button { detailTarget = .bundle(item.id) } label: {
                            InventoryBundleRow(item: item)
                        }
                        .buttonStyle(.plain)
                    }
                    ForEach(Array(section.products.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { rowDivider }
                        Button { detailTarget = .product(item.id) } label: {
                            InventoryProductRow(item: item)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .inventoryRowGroup()
            }
        }
        .padding(.horizontal, DesignSystem.Spacing.md)
    }

    private var rowDivider: some View {
        Divider().padding(.leading, DesignSystem.Spacing.sm)
    }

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
