//
//  InventoryViewModel.swift
//  Tilli
//
//  Created by Peiyun on 2025/1/12.
//

import SwiftUI
import Combine

/// 庫存商品與它的異動紀錄（匯出庫存報表用；清單列用 `InventoryProductRowItem`）
struct InventoryProductItem: Identifiable {
    let id: UUID
    var product: ProductModel
    var changes: [InventoryChangeModel]

    /// 現有庫存
    var currentStock: Int {
        product.stock
    }

    /// 是否低庫存（低於 `InventoryRules.lowStockThreshold`，含超賣）
    var isLowStock: Bool {
        currentStock < InventoryRules.lowStockThreshold
    }

    /// 是否超賣（庫存為負）
    var isOversold: Bool {
        currentStock < 0
    }

    /// 超賣件數（未超賣為 0）
    var oversoldCount: Int {
        max(-currentStock, 0)
    }
}

/// 管理商品頁的一個區塊（chip 列與清單共用）
enum InventorySectionID: Hashable {
    case comboBundles
    case fixedBundles
    case category(UUID)
}

/// 管理商品清單：組合｜套餐｜各類別區塊（載入、搜尋時算好存在 `sections`，捲動時不重算）、搜尋、匯出（整個場次）、
/// 新增商品／套餐與刪除套餐後的改價提醒。點列進詳細頁；編輯、下架、刪除、調整庫存都在詳細頁。
@MainActor
class InventoryViewModel: ObservableObject {
    // MARK: - Published Properties
    /// 搜尋文字（商品名稱；套餐依 `InventoryBundleSummary.listed`）；改變時重算區塊
    @Published var searchText: String = "" {
        didSet {
            guard searchText != oldValue else { return }
            rebuildSections()
        }
    }
    /// 畫面上的區塊與每列的顯示資料（套用搜尋）
    @Published private(set) var sections: [InventoryListSection] = []
    /// 場次內有沒有任何商品（含已下架）
    @Published private(set) var hasAnyProduct = false
    /// 匯入後資料源重新載入時，停在管理商品頁也更新（跟著這個物件釋放而取消）
    private var importObserver: AnyCancellable?
    /// 列上的縮圖：同一個商品／套餐、同一份照片只解碼一次
    private let thumbnails = InventoryThumbnailCache()

    // MARK: - Export Properties
    @Published var showingExportFailed = false
    /// 正在產生 Excel（按鈕顯示轉圈、不能重複按）
    @Published private(set) var isExporting = false
    @Published var showingExportAlert = false
    @Published var currentShareItems: [Any] = []

    // MARK: - 共用中場次的改價提醒（規則見 `RepriceReminder`）
    /// 工作區的「要重新傳給對方嗎」提醒是否顯示
    @Published var showsRepriceReminder = false
    /// 有改價但提醒還沒顯示：表單／詳細頁關閉之後才顯示，避免被 SwiftUI 吞掉
    private(set) var repriceReminderPending = false
    /// 「共用中」紀錄所在的 UserDefaults 與「今天」，測試時注入
    var sharedDefaults: UserDefaults = .standard
    var today: () -> Date = { Date() }

    // MARK: - Dependencies
    /// 場次工作區的共用資料源
    let dataSource: EventDataSource

    /// ⭐ 一律從 dataSource 取，商品與類別是同一份快照
    var event: EventModel { dataSource.event }

    // MARK: - 區塊

    /// 畫面上的區塊與順序（套用搜尋）：組合、套餐，接著是有商品的類別
    var sectionIDs: [InventorySectionID] { sections.map(\.id) }

    /// 輸入搜尋文字中：隱藏 chip 列
    var isSearching: Bool { !searchText.isEmpty }

    /// 檢查搜尋是否無結果
    var isSearchEmpty: Bool { isSearching && sections.isEmpty }

    // MARK: - Init

    init(dataSource: EventDataSource) {
        self.dataSource = dataSource
        rebuildSections()
        importObserver = dataSource.didReloadAfterImport.sink { [weak self] in
            self?.rebuildSections()
        }
    }

    // MARK: - Public Methods

    /// 有存檔才重讀資料源，再重算區塊
    ///
    /// 管理頁要看得到下架商品（POS 才用 `isAvailableForSale` 隱藏）：
    /// 已下架的商品留在原類別、原位置，列灰掉並標「已下架」，與套餐／組合一致。
    func loadData() {
        dataSource.reloadIfNeeded()
        rebuildSections()
    }

    /// 用資料源目前的資料與搜尋文字重算區塊（不重新查 DB）
    private func rebuildSections() {
        let currency = event.currency
        let products = dataSource.products
        hasAnyProduct = !products.isEmpty
        let summary = InventoryBundleSummary(
            bundles: dataSource.bundles,
            products: products,
            categories: dataSource.categories,
            searchText: searchText
        )
        var result: [InventoryListSection] = []

        let bundleSections: [(InventorySectionID, [BundleModel], String)] = [
            // 組合
            (.comboBundles, summary.comboBundles, String.localized("bundleChipCombo")),
            // 套餐
            (.fixedBundles, summary.fixedBundles, String.localized("bundleChipFixed")),
        ]
        for (id, bundles, title) in bundleSections where !bundles.isEmpty {
            let rows = bundles.map { bundle in
                InventoryBundleRowItem(
                    bundle: bundle, summary: summary, currency: currency,
                    // 只有套餐有照片
                    thumbnail: bundle.kind == .fixed ? thumbnails.image(for: bundle.id, data: bundle.imageData) : nil
                )
            }
            result.append(InventoryListSection(id: id, title: title, products: [], bundles: rows))
        }

        let matching = searchText.isEmpty
            ? products
            : products.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
        let byCategory = Dictionary(grouping: matching, by: \.categoryId)
        for category in dataSource.categories.active {
            guard let items = byCategory[category.id], !items.isEmpty else { continue }
            // 有庫存在前、無庫存在後，組內依 sortOrder 排序（跟收銀頁一致）
            let inStock = items.filter { $0.stock > 0 }.sorted { $0.sortOrder < $1.sortOrder }
            let outOfStock = items.filter { $0.stock <= 0 }.sorted { $0.sortOrder < $1.sortOrder }
            let rows = (inStock + outOfStock).map {
                InventoryProductRowItem(product: $0, currency: currency,
                                        thumbnail: thumbnails.image(for: $0.id, data: $0.imageData))
            }
            result.append(InventoryListSection(id: .category(category.id), title: category.name, products: rows, bundles: []))
        }

        if result != sections {
            sections = result
        }
    }

    // MARK: - Export Management

    /// 產生庫存 Excel（整個場次，不看時間範圍），檔案網址放進 `currentShareItems`。
    /// 排版與寫檔在背景執行，期間 `isExporting` 為 true、不能重複觸發。
    /// 失敗時不分享、顯示失敗提示，回傳 false。
    @discardableResult
    func prepareExport() async -> Bool {
        guard exportBlockingFeature() == nil, !isExporting else { return false }
        isExporting = true
        defer { isExporting = false }

        // 異動依商品分組一次（清單不需要異動，匯出時才算）
        let changesByProduct = Dictionary(grouping: dataSource.inventoryChanges, by: \.productId)
        let items = dataSource.products.map {
            InventoryProductItem(id: $0.id, product: $0, changes: changesByProduct[$0.id] ?? [])
        }
        let categories = dataSource.categories
        let voidIndex = dataSource.voidIndex
        let context = WorkbookContext(event: event, range: ReportTimeRange(event: event, type: .all, now: today()),
                                      exportedAt: today())
        let url = try? await Task.detached(priority: .userInitiated) { () -> URL in
            let exported = ReportWorkbooks.inventory(items: items, categories: categories, voidIndex: voidIndex, context: context)
            return try ExportFileStore.writeTemporary(XLSXWriter.data(for: exported.workbook), fileName: exported.fileName)
        }.value

        guard let url else {
            currentShareItems = []
            showingExportFailed = true
            return false
        }
        currentShareItems = [url]
        return true
    }

    /// 分享完成：顯示提示；看廣告得到的那一次到這裡才用掉，取消分享不算
    func handleExportSuccess() {
        access.consume(.exportReport)
        showingExportAlert = true
    }

    /// 檢查是否可以匯出
    var isExportDisabled: Bool {
        exportBlockingFeature() == nil && !hasDataToExport
    }

    /// 有沒有東西可匯出；被擋的時候也能判斷，沒有東西就不播廣告
    var hasDataToExport: Bool { hasAnyProduct }

    // MARK: - 會員功能

    /// 由工作區注入；注入前一律不能匯出
    private var access = FeatureAccess.denied

    func updateAccess(_ access: FeatureAccess) {
        self.access = access
    }

    /// Excel 匯出被哪個會員功能擋住；能匯出時為 nil
    func exportBlockingFeature() -> MembershipFeature? {
        access.isAllowed(.exportReport) ? nil : .exportReport
    }

    // MARK: - 改價提醒

    /// 新增商品／套餐表單存檔後回報需要改價提醒（表單關閉後由 `presentPendingRepriceReminder` 顯示）
    func noteRepriceSaved() {
        repriceReminderPending = true
    }

    /// 場次共用中時，套餐／組合被刪除或少了品項也會改變收款金額
    /// （套餐詳細頁刪除套餐、商品詳細頁刪除商品影響到套餐／組合時回報，返回清單後顯示）
    func noteBundlesChanged() {
        if RepriceReminder.isNeededAfterDeletingBundle(
            eventIsShared: SharedEventRegistry.isShared(event, today: today(), defaults: sharedDefaults)
        ) {
            repriceReminderPending = true
        }
    }

    /// 有待顯示的改價提醒就在下一輪 run loop 顯示（呼叫端保證沒有別的 alert／表單正在關閉）
    func presentPendingRepriceReminder() {
        guard repriceReminderPending else { return }
        repriceReminderPending = false
        DispatchQueue.main.async { [weak self] in
            self?.showsRepriceReminder = true
        }
    }
}
