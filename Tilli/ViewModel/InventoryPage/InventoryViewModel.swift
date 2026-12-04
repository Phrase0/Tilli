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

    /// 是否低庫存（< 3，含超賣）
    var isLowStock: Bool {
        currentStock < 3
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
    @Published var showAlert = false
    @Published var alertMessage = ""
    /// 刪除確認視窗的標題；nil 用預設的「確認刪除」
    @Published var alertTitle: String?
    /// 確認視窗按鈕動作產生的結果訊息，等確認視窗關閉（`alertDidDismiss`）後才顯示。
    /// SwiftUI 關閉 alert 時會把 `showAlert` 設回 false，在按鈕動作裡直接設 true 會被蓋掉。
    private(set) var pendingResultMessage: String?
    // MARK: - 共用中場次的改價提醒（匯出或匯入過、還沒結束的場次改了收款金額相關設定時，提醒重新傳給對方）
    /// 工作區的「要重新傳給對方嗎」提醒是否顯示
    @Published var showsRepriceReminder = false
    /// 有改價但提醒還沒顯示：表單關閉、確認視窗關閉之後才顯示，避免被 SwiftUI 吞掉
    private(set) var repriceReminderPending = false
    /// 「共用中」紀錄所在的 UserDefaults 與「今天」，測試時注入
    var sharedDefaults: UserDefaults = .standard
    var today: () -> Date = { Date() }

    @Published var productPendingDeletion: UUID?
    @Published var productPendingRestore: UUID?
    @Published var isDisableAction = false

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
        if SharedEventRegistry.isShared(event, today: today(), defaults: sharedDefaults) {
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
        alertMessage = message
        DispatchQueue.main.async { [weak self] in
            self?.showAlert = true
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
        alertTitle = nil
        productPendingDeletion = productId
        isDisableAction = true
        showAlert = true
    }

    /// 處理刪除操作：被套餐／組合使用時，確認視窗先列出影響
    func handleDeleteAction(for productId: UUID) {
        let impact = deletionImpact(for: productId)
        if impact.isEmpty {
            alertTitle = nil
            // 確定要刪除此產品嗎？
            alertMessage = String.localized("productDetailConfirmDelete")
        } else {
            let name = dataSource.products.first { $0.id == productId }?.name ?? ""
            // 刪除「%@」？
            alertTitle = String.localized("productDeleteImpactTitle \(name)")
            alertMessage = impact.confirmationMessage(for: .product)
        }
        productPendingDeletion = productId
        isDisableAction = false
        showAlert = true
    }

    /// 處理復原操作
    func handleRestoreAction(for productId: UUID) {
        productPendingRestore = productId
        showAlert = true
    }

    /// 確認刪除/下架操作
    func confirmDeletionAction() {
        guard let productId = productPendingDeletion else { return }

        if isDisableAction {
            disableProduct(byId: productId)
        } else {
            removeProduct(byId: productId)
        }

        loadData()
        resetDeletionState()
    }

    /// 確認復原操作
    func confirmRestoreAction() {
        guard let productId = productPendingRestore else { return }
        restoreProduct(byId: productId)
        loadData()
        productPendingRestore = nil
    }

    /// 取消刪除/下架操作
    func cancelDeletionAction() {
        resetDeletionState()
    }

    /// 取消復原操作
    func cancelRestoreAction() {
        productPendingRestore = nil
    }

    /// 重置刪除狀態
    private func resetDeletionState() {
        productPendingDeletion = nil
        isDisableAction = false
        alertTitle = nil
    }

    /// 建立商品管理相關的 Alert
    func createAlert() -> Alert {
        if productPendingRestore != nil {
            // 復原操作的警告
            // 確認上架 / 確定要重新上架此商品嗎？ / 確認 / 取消
            return Alert(
                title: Text("productDetailConfirmRestoreTitle"),
                message: Text("productDetailConfirmRestoreMessage"),
                primaryButton: .default(Text("commonConfirm")) { [weak self] in
                    self?.confirmRestoreAction()
                },
                secondaryButton: .cancel(Text("commonCancel")) { [weak self] in
                    self?.cancelRestoreAction()
                }
            )
        } else if productPendingDeletion != nil {
            if isDisableAction {
                // 確認下架 / 確認 / 取消
                return Alert(
                    title: Text("productDetailConfirmDisableTitle"),
                    message: nil,
                    primaryButton: .default(Text("commonConfirm")) { [weak self] in
                        self?.confirmDeletionAction()
                    },
                    secondaryButton: .cancel(Text("commonCancel")) { [weak self] in
                        self?.cancelDeletionAction()
                    }
                )
            } else {
                // 刪除操作的警告
                // 確認刪除 / 刪除 / 取消
                return Alert(
                    title: alertTitle.map { Text($0) } ?? Text("productDetailConfirmDeleteTitle"),
                    message: Text(alertMessage),
                    primaryButton: .destructive(Text("commonDelete")) { [weak self] in
                        self?.confirmDeletionAction()
                    },
                    secondaryButton: .cancel(Text("commonCancel")) { [weak self] in
                        self?.cancelDeletionAction()
                    }
                )
            }
        } else {
            // 提醒 / 好
            return Alert(
                title: Text("commonReminder"),
                message: Text(alertMessage),
                dismissButton: .default(Text("commonOK"))
            )
        }
    }
}

// MARK: - 套餐／組合管理

extension InventoryViewModel {

    /// 場次內所有商品（含已下架），表單勾選用
    var allProducts: [ProductModel] { dataSource.products }

    /// 場次內沒有任何商品時，＋ 直接進新增商品
    var hasAnyProduct: Bool { !dataSource.products.isEmpty }

    /// 套餐區（含已下架者），依建立時間排序；套用搜尋
    var fixedBundles: [BundleModel] { bundles(of: .fixed) }

    /// 組合區（含已下架者），依建立時間排序；套用搜尋
    var comboBundles: [BundleModel] { bundles(of: .chooseAny) }

    private func bundles(of kind: BundleKind) -> [BundleModel] {
        dataSource.bundles
            .filter { $0.kind == kind }
            .filter { searchText.isEmpty || $0.name.localizedCaseInsensitiveContains(searchText) }
            .sortedForDisplay()
    }

    /// 列的副標：套餐 = 成員名稱；組合 = 「任選 N 個：候選名稱」
    func bundleSummary(_ bundle: BundleModel) -> String {
        let names = bundle.productIds
            .compactMap { id in dataSource.products.first { $0.id == id }?.name }
            .joinedAsList()
        switch bundle.mode {
        case .fixed:
            return names
        case .chooseAny(let count):
            // 任選 %lld 個：%@
            return String.localized("bundleComboSummary \(count) \(names)")
        }
    }

    /// 警告（⚠️）；已下架的列以灰色與「已下架」標示，不重複顯示原因。
    /// 套餐：任一成員不可賣或缺貨；組合：可賣候選的庫存湊不滿 N 個（下架候選只是不計入）
    func bundleWarning(_ bundle: BundleModel) -> String? {
        guard !bundle.isDisabled else { return nil }
        let products = Dictionary(dataSource.products.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        switch bundle.kind {
        case .fixed:
            if case .failure(let reason) = BundleAvailability.check(
                bundle, products: products, categories: dataSource.categories, cart: Cart()
            ) {
                return reason.displayText
            }
            return nil
        case .chooseAny:
            return BundleAvailability.comboWarning(
                bundle, products: products, categories: dataSource.categories
            )?.displayText
        }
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
