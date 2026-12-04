//
//  InventoryChangeViewModel.swift
//  Tilli
//
//  Created by Peiyun on 2025/1/12.
//

import SwiftUI
import Combine

/// 庫存商品展示模型（包含商品資訊與異動紀錄）
struct InventoryProductItem: Identifiable {
    let id: UUID
    var product: ProductModel
    var changes: [InventoryChangeModel]
    var isExpanded: Bool = false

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

/// 管理商品頁的提醒視窗；`InventoryView` 依它產生 `Alert`
enum InventoryAlertKind: Identifiable {
    /// 確認重新上架商品
    case confirmRestore(productId: UUID)
    /// 確認下架商品
    case confirmDisable(productId: UUID)
    /// 確認刪除商品；`title` 為 nil 時用預設的「確認刪除」
    case confirmDelete(productId: UUID, title: String?, message: String)
    /// 一般提醒（按鈕動作的結果，例如儲存失敗）
    case reminder(String)

    var id: String {
        switch self {
        case .confirmRestore(let id): return "restore-\(id)"
        case .confirmDisable(let id): return "disable-\(id)"
        case .confirmDelete(let id, _, _): return "delete-\(id)"
        case .reminder(let message): return "reminder-\(message)"
        }
    }

    /// 確認視窗針對的商品；一般提醒為 nil
    var productId: UUID? {
        switch self {
        case .confirmRestore(let id), .confirmDisable(let id), .confirmDelete(let id, _, _): return id
        case .reminder: return nil
        }
    }

    /// 刪除確認的自訂標題
    var title: String? {
        if case .confirmDelete(_, let title, _) = self { return title }
        return nil
    }

    /// 刪除確認或一般提醒的內文
    var message: String? {
        switch self {
        case .confirmDelete(_, _, let message), .reminder(let message): return message
        case .confirmRestore, .confirmDisable: return nil
        }
    }
}

@MainActor
class InventoryViewModel: ObservableObject {
    // MARK: - Published Properties
    @Published var searchText: String = ""
    @Published var selectedTimeRange: ReportTimeRange
    /// 場次內所有商品（含已下架）；已下架的留在原類別、原位置，只在卡片上標「已下架」
    @Published var inventoryItems: [InventoryProductItem] = []
    /// 匯入後資料源重新載入時，停在管理商品頁也更新（跟著這個物件釋放而取消）
    private var importObserver: AnyCancellable?

    // MARK: - Export Properties
    @Published var showingExportFailed = false
    /// 正在產生 Excel（按鈕顯示轉圈、不能重複按）
    @Published private(set) var isExporting = false
    @Published var showingExportAlert = false
    @Published var currentShareItems: [Any] = []

    // MARK: - Product Management Properties
    /// 目前顯示的提醒視窗；關閉時 View 設回 nil
    @Published var alert: InventoryAlertKind?
    /// 確認視窗按鈕動作產生的結果訊息，等確認視窗關閉（`alertDidDismiss`）後才顯示。
    /// SwiftUI 關閉 alert 時會把 `alert` 設回 nil，在按鈕動作裡直接設定會被蓋掉。
    private(set) var pendingResultMessage: String?
    // MARK: - 共用中場次的改價提醒（規則見 `RepriceReminder`）
    /// 工作區的「要重新傳給對方嗎」提醒是否顯示
    @Published var showsRepriceReminder = false
    /// 有改價但提醒還沒顯示：表單關閉、確認視窗關閉之後才顯示，避免被 SwiftUI 吞掉
    private(set) var repriceReminderPending = false
    /// 「共用中」紀錄所在的 UserDefaults 與「今天」，測試時注入
    var sharedDefaults: UserDefaults = .standard
    var today: () -> Date = { Date() }

    // MARK: - Dependencies
    /// 場次工作區的共用資料源
    private let dataSource: EventDataSource
    private var productRepository: ProductRepository?
    private var bundleRepository: BundleRepository?

    /// ⭐ 一律從 dataSource 取，商品與類別是同一份快照
    var event: EventModel { dataSource.event }

    /// 這個場次的異動來自兩台以上裝置時，異動紀錄才顯示裝置名稱
    var showsDeviceNames: Bool {
        DeviceName.showsDeviceNames(dataSource.inventoryChanges.map(\.deviceName))
    }

    // MARK: - Computed Properties

    /// 類別列表（只顯示啟用的，按 sortOrder 排序）
    var sortedCategories: [CategoryModel] {
        dataSource.categories.active
    }

    /// 類別區塊的標題（啟用中類別的名稱）
    func categoryTitle(_ categoryId: UUID) -> String {
        sortedCategories.first { $0.id == categoryId }?.name ?? ""
    }

    // MARK: - 區塊（chip 列與清單區塊的單一定義）

    /// 畫面上的區塊與順序（套用搜尋）：組合、套餐，接著是有商品的類別
    var sectionIDs: [InventorySectionID] {
        var ids: [InventorySectionID] = []
        if !comboBundles.isEmpty { ids.append(.comboBundles) }
        if !fixedBundles.isEmpty { ids.append(.fixedBundles) }
        ids += sortedCategories
            .filter { !getItemsForCategory($0.id).isEmpty }
            .map { .category($0.id) }
        return ids
    }

    /// 檢查是否有任何商品（用於空狀態判斷）
    var hasNoProducts: Bool {
        inventoryItems.isEmpty
    }

    /// 檢查搜尋是否無結果
    var isSearchEmpty: Bool {
        !searchText.isEmpty &&
        sortedCategories.allSatisfy { getItemsForCategory($0.id).isEmpty } &&
        fixedBundles.isEmpty && comboBundles.isEmpty
    }

    // MARK: - Init

    init(dataSource: EventDataSource) {
        self.dataSource = dataSource
        self.selectedTimeRange = ReportTimeRange(event: dataSource.event, now: Date())
        importObserver = dataSource.didReloadAfterImport.sink { [weak self] in
            self?.applySnapshot()
        }
    }

    // MARK: - Public Methods

    /// 注入寫入用的 Repository（讀取一律走 dataSource）
    func updateRepositories(productRepository: ProductRepository, bundleRepository: BundleRepository) {
        self.productRepository = productRepository
        self.bundleRepository = bundleRepository
        loadData()
    }

    /// 從共用資料源重新取一份快照
    ///
    /// 管理頁要看得到下架商品（POS 才用 `isAvailableForSale` 隱藏）：
    /// 已下架的商品留在原類別、原位置，卡片灰掉並標「已下架」，與套餐／組合一致。
    func loadData() {
        dataSource.reloadIfNeeded()
        applySnapshot()
    }

    /// 用資料源目前的資料重建商品卡片（不重新查 DB）；展開中的卡片維持展開
    private func applySnapshot() {
        let allChanges = dataSource.inventoryChanges
        let expanded = Set(inventoryItems.filter(\.isExpanded).map(\.id))

        inventoryItems = dataSource.products.map { product in
            var item = InventoryProductItem(
                id: product.id,
                product: product,
                changes: allChanges.filter { $0.productId == product.id }
            )
            item.isExpanded = expanded.contains(product.id)
            return item
        }
    }

    /// 切換商品展開/收起狀態
    func toggleExpanded(for itemId: UUID) {
        if let index = inventoryItems.firstIndex(where: { $0.id == itemId }) {
            inventoryItems[index].isExpanded.toggle()
        }
    }

    /// 篩選異動紀錄（根據時間範圍）
    func filteredChanges(for item: InventoryProductItem) -> [InventoryChangeModel] {
        let dateInterval = selectedTimeRange.dateInterval(now: today())
        return item.changes.filter { change in
            dateInterval.containsHalfOpen(change.timestamp)
        }.sorted { $0.timestamp > $1.timestamp }
    }

    /// 取得特定類別的商品列表（含已下架；有庫存在前、無庫存在後，組內依 sortOrder 排序，跟收銀頁一致；套用搜尋篩選）
    func getItemsForCategory(_ categoryId: UUID) -> [InventoryProductItem] {
        var items = inventoryItems.filter { $0.product.categoryId == categoryId }

        // 搜尋篩選
        if !searchText.isEmpty {
            items = items.filter {
                $0.product.name.localizedCaseInsensitiveContains(searchText)
            }
        }

        let inStock = items.filter { $0.currentStock > 0 }.sorted { $0.product.sortOrder < $1.product.sortOrder }
        let outOfStock = items.filter { $0.currentStock <= 0 }.sorted { $0.product.sortOrder < $1.product.sortOrder }

        return inStock + outOfStock
    }

    // MARK: - Export Management

    /// 產生庫存 Excel，檔案網址放進 `currentShareItems`；時間範圍用這一頁自己選的。
    /// 排版與寫檔在背景執行，期間 `isExporting` 為 true、不能重複觸發。
    /// 失敗時不分享、顯示失敗提示，回傳 false。
    @discardableResult
    func prepareExport() async -> Bool {
        guard !isExporting else { return false }
        isExporting = true
        defer { isExporting = false }

        let items = inventoryItems
        let categories = dataSource.categories
        let voidIndex = dataSource.voidIndex
        let context = WorkbookContext(event: event, range: selectedTimeRange, exportedAt: today())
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

    /// 匯出成功後顯示提示
    func handleExportSuccess() {
        showingExportAlert = true
    }

    /// 檢查是否可以匯出
    var isExportDisabled: Bool {
        inventoryItems.isEmpty
    }

    // MARK: - 商品管理（編輯／下架／刪除／復原）

    func removeProduct(byId productId: UUID) {
        guard let productRepo = productRepository else { return }
        let result = productRepo.deleteProduct(productId)

        switch result {
        case .deleted:
            loadData()
        case .failed(let message):
            pendingResultMessage = message
        }
    }

    /// 商品／套餐表單存檔後回報需要改價提醒（表單關閉後由 `presentPendingRepriceReminder` 顯示）
    func noteRepriceSaved() {
        repriceReminderPending = true
    }

    /// 場次共用中時，刪除套餐也會改變收款金額
    func noteBundleDeleted() {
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

    /// alert 關閉後由 View 呼叫：有待顯示的結果訊息就在下一輪 run loop 顯示；沒有則顯示待處理的改價提醒
    func alertDidDismiss() {
        guard let message = pendingResultMessage else {
            presentPendingRepriceReminder()
            return
        }
        pendingResultMessage = nil
        DispatchQueue.main.async { [weak self] in
            self?.alert = .reminder(message)
        }
    }

    /// 刪除商品對套餐／組合的影響（與 `ProductRepository.deleteProduct` 同一份規則）
    func deletionImpact(for productId: UUID) -> BundleDeletionImpact {
        BundleDeletionImpact.impact(
            ofDeleting: [productId],
            bundles: dataSource.bundles,
            activeProductIds: Set(dataSource.products.map(\.id))
        )
    }

    /// 下架；失敗時 alert 關閉後顯示「儲存失敗，請再試一次」
    func disableProduct(byId productId: UUID) {
        guard let productRepo = productRepository else { return }
        if !productRepo.disableProduct(productId) {
            pendingResultMessage = String.localized("productSaveFailed")
        }
    }

    /// 重新上架；失敗時 alert 關閉後顯示「儲存失敗，請再試一次」
    func restoreProduct(byId productId: UUID) {
        guard let productRepo = productRepository else { return }
        if !productRepo.enableProduct(productId) {
            pendingResultMessage = String.localized("productSaveFailed")
        }
    }

    /// 賣過的商品只能下架、不能刪（與 `ProductRepository.deleteProduct` 的守衛同一份判斷）
    func canDeleteProduct(_ productId: UUID) -> Bool {
        !dataSource.transactionIndex.hasTransaction(productId: productId)
    }

    /// 處理下架操作
    func handleDisableAction(for productId: UUID) {
        alert = .confirmDisable(productId: productId)
    }

    /// 處理刪除操作：被套餐／組合使用時，確認視窗先列出影響
    func handleDeleteAction(for productId: UUID) {
        let impact = deletionImpact(for: productId)
        if impact.isEmpty {
            // 確定要刪除此產品嗎？
            alert = .confirmDelete(productId: productId, title: nil,
                                   message: String.localized("productDetailConfirmDelete"))
        } else {
            let name = dataSource.products.first { $0.id == productId }?.name ?? ""
            alert = .confirmDelete(
                productId: productId,
                // 刪除「%@」？
                title: String.localized("productDeleteImpactTitle \(name)"),
                message: impact.confirmationMessage(for: .product)
            )
        }
    }

    /// 處理復原操作
    func handleRestoreAction(for productId: UUID) {
        alert = .confirmRestore(productId: productId)
    }

    /// 確認視窗按下確認：下架、刪除或重新上架那個商品後重新載入（一般提醒不做事）。
    /// 失敗訊息留在 `pendingResultMessage`，視窗關閉後由 `alertDidDismiss` 顯示
    func confirmAlert(_ kind: InventoryAlertKind) {
        switch kind {
        case .confirmRestore(let id):
            restoreProduct(byId: id)
        case .confirmDisable(let id):
            disableProduct(byId: id)
        case .confirmDelete(let id, _, _):
            removeProduct(byId: id)
        case .reminder:
            return
        }
        loadData()
    }
}

// MARK: - 套餐／組合管理

extension InventoryViewModel {

    /// 場次內所有商品（含已下架），表單勾選用
    var allProducts: [ProductModel] { dataSource.products }

    /// 場次內沒有任何商品時，＋ 直接進新增商品
    var hasAnyProduct: Bool { !dataSource.products.isEmpty }

    /// 套餐／組合區：資料源目前的快照套用搜尋
    var bundleList: InventoryBundleSummary {
        InventoryBundleSummary(
            bundles: dataSource.bundles,
            products: dataSource.products,
            categories: dataSource.categories,
            searchText: searchText
        )
    }

    /// 套餐區（含已下架者），依顯示順序；套用搜尋
    var fixedBundles: [BundleModel] {
        InventoryBundleSummary.listed(dataSource.bundles, kind: .fixed, searchText: searchText)
    }

    /// 組合區（含已下架者），依顯示順序；套用搜尋
    var comboBundles: [BundleModel] {
        InventoryBundleSummary.listed(dataSource.bundles, kind: .chooseAny, searchText: searchText)
    }

    /// 下架／上架
    func setBundleDisabled(_ id: UUID, _ disabled: Bool) {
        guard let bundleRepository, var bundle = dataSource.bundles.first(where: { $0.id == id }) else { return }
        bundle.isDisabled = disabled
        if bundleRepository.save([bundle], forEventId: event.id) {
            loadData()
        } else {
            // 儲存失敗，請再試一次
            pendingResultMessage = String.localized("bundleSaveFailed")
        }
        // 從列上的按鈕觸發，沒有開著的確認視窗，失敗訊息直接顯示
        alertDidDismiss()
    }

    /// 刪除（軟刪除，不論有沒有交易紀錄都能刪；確認由 View 負責），照片一併清掉。
    /// 在確認視窗的按鈕動作裡呼叫：失敗訊息留在 `pendingResultMessage`，視窗關閉後由 View 呼叫 `alertDidDismiss` 顯示
    func deleteBundle(_ id: UUID) {
        guard let bundleRepository, dataSource.bundles.contains(where: { $0.id == id }) else { return }
        guard bundleRepository.softDelete(id) else {
            // 儲存失敗，請再試一次
            pendingResultMessage = String.localized("bundleSaveFailed")
            return
        }
        loadData()
        noteBundleDeleted()
    }
}
