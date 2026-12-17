//
//  EventWorkspaceView.swift
//  Tilli
//
//  Created by Peiyun on 2026/9/5.
//

import SwiftUI

/// 場次工作區的三個分頁。
enum WorkspaceTab: Hashable {
    case inventory
    case pos
    case reports
}

/// 場次工作區：管理商品 / 開始收銀 / 查看分析 三個分頁並存
///
/// 三個子頁的 ViewModel 由這裡統一持有，以建構子參數傳給子頁，子頁用 @ObservedObject 接收。
/// nav bar 的 title / toolbar 也統一由容器層宣告，依 selectedTab 切換右上角內容，
/// 避免三個子頁各自宣告 toolbar 在切換分頁時互相殘留。
///
/// 子頁與表單一律拿 `dataSource.event`（匯入覆蓋後的最新場次），不留進場時的快照。
struct EventWorkspaceView: View {
    // 三個分頁共用的單一資料源
    @StateObject private var dataSource: EventDataSource

    @EnvironmentObject private var eventRepository: EventRepository
    @EnvironmentObject private var productRepository: ProductRepository
    @EnvironmentObject private var transactionRepository: TransactionRepository
    @EnvironmentObject private var inventoryChangeRepository: InventoryChangeRepository
    @EnvironmentObject private var qrCodeRepository: QRCodeRepository
    @EnvironmentObject private var bundleRepository: BundleRepository
    @EnvironmentObject private var membershipStore: MembershipStore
    @EnvironmentObject private var adPasses: AdPassStore
    @EnvironmentObject private var adPlayer: RewardedAdPlayer
    @Environment(\.dismiss) private var dismiss

    @State private var selectedTab: WorkspaceTab
    @StateObject private var inventoryVM: InventoryViewModel
    @StateObject private var posVM: POSViewModel
    @StateObject private var reportsVM: ReportsViewModel

    // 匯出用的 share sheet 呈現狀態：匯出動作(Menu)在容器的 toolbar，
    // 所以呈現狀態也由容器持有，透過 Binding 傳給子頁。
    @State private var inventoryShowShareSheet = false
    @State private var reportsShowingShareSheet = false

    // 新增商品／套餐表單與商品／套餐詳細頁的導航目標，由容器持有並在這裡宣告 navigationDestination，
    // 子頁只透過 Binding 決定要不要開。
    @State private var inventoryFormTarget: InventoryFormTarget?
    @State private var inventoryDetailTarget: InventoryDetailTarget?
    // 交易明細頁的導航目標，理由同上（查看分析 → 交易紀錄卡片）
    @State private var selectedTransaction: TransactionModel?
    // 管理商品的排序畫面：「排序」按鈕在容器的 toolbar，呈現狀態也由容器持有
    @State private var isReordering = false
    // 按匯出但不是會員時先看廣告
    @StateObject private var adPrompt = AdPromptViewModel()

    init(event: EventModel, initialTab: WorkspaceTab) {
        _selectedTab = State(initialValue: initialTab)

        // 四者共用同一個 EventDataSource 實例
        let source = EventDataSource(event: event)
        _dataSource = StateObject(wrappedValue: source)
        _inventoryVM = StateObject(wrappedValue: InventoryViewModel(dataSource: source))
        _posVM = StateObject(wrappedValue: POSViewModel(dataSource: source))
        _reportsVM = StateObject(wrappedValue: ReportsViewModel(dataSource: source))
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            InventoryView(
                viewModel: inventoryVM,
                showShareSheet: $inventoryShowShareSheet,
                formTarget: $inventoryFormTarget,
                detailTarget: $inventoryDetailTarget
            )
                .tabItem {
                    Image(systemName: "shippingbox")
                    // 管理商品
                    Text(String.localized("workspaceInventoryButton"))
                }
                .tag(WorkspaceTab.inventory)

            POSView(viewModel: posVM)
                .tabItem {
                    Image(systemName: "dollarsign.circle")
                    // 開始收銀
                    Text(String.localized("workspacePosButton"))
                }
                .tag(WorkspaceTab.pos)

            ReportsView(
                viewModel: reportsVM,
                showingShareSheet: $reportsShowingShareSheet,
                selectedTransaction: $selectedTransaction
            )
                .tabItem {
                    Image(systemName: "chart.bar")
                    // 查看分析
                    Text(String.localized("workspaceReportsButton"))
                }
                .tag(WorkspaceTab.reports)
        }
        .onAppear {
            // Repository 走 @EnvironmentObject，在 init 取不到，這裡注入後立即載入
            dataSource.attach(
                eventRepository: eventRepository,
                productRepository: productRepository,
                transactionRepository: transactionRepository,
                inventoryChangeRepository: inventoryChangeRepository,
                bundleRepository: bundleRepository,
                qrCodeRepository: qrCodeRepository
            )
            updateMembershipAccess()
            preloadAds()
            // 從新增表單或套餐詳細頁（刪除套餐）返回：已關閉，顯示待處理的改價提醒
            inventoryVM.presentPendingRepriceReminder()
        }
        .onChange(of: membershipStore.status.isEntitled) { updateMembershipAccess() }
        .onChange(of: FeatureGate.canWatchAd(status: membershipStore.status)) { preloadAds() }
        .onChange(of: adPasses.active) { updateMembershipAccess() }
        .onChange(of: inventoryFormTarget) {
            if inventoryFormTarget == nil { inventoryVM.presentPendingRepriceReminder() }
        }
        .onChange(of: inventoryDetailTarget) {
            if inventoryDetailTarget == nil { inventoryVM.presentPendingRepriceReminder() }
        }
        .repriceReminderAlert(isPresented: $inventoryVM.showsRepriceReminder, dataSource: dataSource)
        .onChange(of: dataSource.isEventDeleted) {
            // 場次被刪除 → 整個工作區退回上一頁
            if dataSource.isEventDeleted { dismiss() }
        }
        .membershipPaywall(adPrompt) { _ in exportCurrentTab() }
        .navigationTitle(dataSource.event.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                trailingToolbarContent
            }
        }
        .navigationDestination(item: $inventoryFormTarget) { target in
            switch target {
            case .new:
                AddNewProductView(event: dataSource.event, categories: dataSource.categories,
                                  products: dataSource.products, transactionIndex: dataSource.transactionIndex, onSave: {
                    inventoryVM.loadData()
                }, onRepriceReminder: { inventoryVM.noteRepriceSaved() })
            // 套餐／組合表單讀 dataSource 的最新快照（現有套餐、商品），不用進場時的 event
            case .newBundle(let kind):
                BundleFormView(kind: kind, event: dataSource.event, bundles: dataSource.bundles,
                               products: dataSource.products,
                               categories: dataSource.categories, onSave: {
                    inventoryVM.loadData()
                }, onRepriceReminder: { inventoryVM.noteRepriceSaved() })
            }
        }
        // 清單列 → 商品／套餐詳細頁（編輯、下架、刪除、調整庫存都在詳細頁；寫入後清單重新載入）
        .navigationDestination(item: $inventoryDetailTarget) { target in
            switch target {
            case .product(let id):
                InventoryProductDetailView(dataSource: dataSource, productId: id, onChanged: {
                    inventoryVM.loadData()
                }, onBundlesAffected: { inventoryVM.noteBundlesChanged() })
            case .bundle(let id):
                InventoryBundleDetailView(dataSource: dataSource, bundleId: id, onChanged: {
                    inventoryVM.loadData()
                }, onDeleted: { inventoryVM.noteBundlesChanged() })
            }
        }
        // 交易紀錄卡片 → 交易明細頁（讀交易快照與 dataSource 的作廢狀態，可作廢）。
        // 與商品表單同樣用 item 形式：工作區本身是 navigationDestination(item:) 推進來的，
        // 混用 NavigationLink(value:) 會讓明細頁排到工作區下方、工作區被重建。
        // 排序畫面：寫入後管理頁重新載入（收銀頁進入分頁時本來就會重新載入）
        .sheet(isPresented: $isReordering) {
            InventoryReorderView(dataSource: dataSource) {
                inventoryVM.loadData()
            }
        }
        .navigationDestination(item: $selectedTransaction) { transaction in
            TransactionDetailView(transaction: transaction, dataSource: dataSource)
        }
    }

    /// 工作區開著時成為會員、看完廣告（或到期），兩個分頁要重畫
    private func updateMembershipAccess() {
        inventoryVM.updateAccess(membershipStore.access(passes: adPasses))
        reportsVM.updateAccess(membershipStore.access(passes: adPasses))
    }

    /// 非會員先載好廣告，按下去不用等
    private func preloadAds() {
        Task { await adPlayer.preload(status: membershipStore.status) }
    }

    // MARK: - 右上角 toolbar（依 selectedTab 切換內容）

    @ViewBuilder
    private var trailingToolbarContent: some View {
        switch selectedTab {
        case .inventory:
            HStack(spacing: DesignSystem.Spacing.sm) {
                inventoryReorderButton
                inventoryExportMenu
            }
        case .pos:
            posLayoutToggle
        case .reports:
            reportsExportMenu
        }
    }

    // MARK: - 開始收銀：list/grid 切換

    private var posLayoutToggle: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                posVM.layoutMode = posVM.layoutMode == .list ? .grid : .list
            }
        } label: {
            Image(systemName: posVM.layoutMode == .list ? "square.grid.2x2" : "list.bullet")
        }
    }

    // MARK: - 管理商品：排序

    /// 獨立的「排序」按鈕（不放在選單裡），打開排序畫面
    private var inventoryReorderButton: some View {
        Button {
            isReordering = true
        } label: {
            Image(systemName: "arrow.up.arrow.down")
        }
        // 排序
        .accessibilityLabel(Text("inventoryReorderButton"))
    }

    // MARK: - 匯出 Excel 的動作：被擋時看廣告，看完直接匯出

    /// 看完廣告時還在同一個工作區分頁（視窗蓋住，不能切換）
    private func exportCurrentTab() {
        switch selectedTab {
        case .inventory: exportInventory()
        case .reports: exportReports()
        case .pos: break
        }
    }

    private func exportInventory() {
        if let blocked = inventoryVM.exportBlockingFeature() {
            return adPrompt.start(blocked, isUsable: inventoryVM.hasDataToExport)
        }
        // 產生期間切到別的工作區分頁就不跳分享面板
        Task { if await inventoryVM.prepareExport(), selectedTab == .inventory { inventoryShowShareSheet = true } }
    }

    private func exportReports() {
        if let blocked = reportsVM.exportBlockingFeature() {
            return adPrompt.start(blocked, isUsable: reportsVM.hasDataToExport)
        }
        // 產生期間切到別的工作區分頁就不跳分享面板
        Task { if await reportsVM.prepareExport(), selectedTab == .reports { reportsShowingShareSheet = true } }
    }

    // MARK: - 管理商品：匯出 Excel

    private var inventoryExportMenu: some View {
        Button(action: exportInventory) {
            if inventoryVM.isExporting {
                ProgressView()
            } else {
                Image(systemName: "square.and.arrow.up")
                    .foregroundColor(inventoryVM.isExportDisabled ? DesignSystem.ColorToken.muted : DesignSystem.ColorToken.ink)
            }
        }
        .disabled(inventoryVM.isExportDisabled || inventoryVM.isExporting)
        // 匯出 Excel
        .accessibilityLabel(Text("exportExcel"))
    }

    // MARK: - 查看分析：匯出 Excel（三個分頁各自匯出對應的檔案）

    private var reportsExportMenu: some View {
        Button(action: exportReports) {
            if reportsVM.isExporting {
                ProgressView()
            } else {
                Image(systemName: "square.and.arrow.up")
                    .foregroundColor(
                        reportsVM.isCurrentTabExportDisabled
                            ? DesignSystem.ColorToken.muted
                            : DesignSystem.ColorToken.ink
                    )
            }
        }
        .disabled(reportsVM.isCurrentTabExportDisabled || reportsVM.isExporting)
        // 匯出 Excel
        .accessibilityLabel(Text("exportExcel"))
    }
}
