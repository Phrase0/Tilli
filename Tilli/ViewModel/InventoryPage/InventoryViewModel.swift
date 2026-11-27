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

/// 庫存匯出類型
enum InventoryExportType {
    case all       // 全部匯出
    case summary   // 庫存總覽
    case detail    // 庫存異動明細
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
    @Published var selectedExportType: InventoryExportType = .all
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
    private var eventRepository: EventRepository?

    /// ⭐ 一律從 dataSource 取，商品與類別是同一份快照
    var event: EventModel { dataSource.event }

    /// 這個場次的異動來自兩台以上裝置時，異動紀錄才顯示裝置名稱
    var showsDeviceNames: Bool {
        DeviceName.showsDeviceNames(dataSource.inventoryChanges.map(\.deviceName))
    }

    /// 交易索引（唯一的「有沒有賣過」答案來源）
    var transactionIndex: TransactionIndex { dataSource.transactionIndex }

    // MARK: - Computed Properties

    /// 從 event 取得類別列表（只顯示啟用的，按 sortOrder 排序）
    var sortedCategories: [CategoryModel] {
        event.categories.active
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
        self.selectedTimeRange = ReportTimeRange(event: dataSource.event)
        importObserver = dataSource.didReloadAfterImport.sink { [weak self] in
            self?.applySnapshot()
        }
    }

    // MARK: - Public Methods

    /// 注入寫入用的 Repository（讀取一律走 dataSource）
    func updateRepositories(productRepository: ProductRepository, eventRepository: EventRepository) {
        self.productRepository = productRepository
        self.eventRepository = eventRepository
        loadData()
    }

    /// 從共用資料源重新取一份快照
    ///
    /// 管理頁要看得到下架商品（POS 才用 `isAvailableForSale` 隱藏）：
    /// 已下架的商品留在原類別、原位置，卡片灰掉並標「已下架」，與套餐／組合一致。
    func loadData() {
        dataSource.reload()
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
        let dateInterval = selectedTimeRange.dateInterval
        return item.changes.filter { change in
            dateInterval.contains(change.timestamp)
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

    // MARK: - CSV 匯出

    /// 生成庫存總覽 CSV
    func generateInventorySummaryCSV() -> String {
        let currencyCode = event.currency
        let currency = Currency(rawValue: currencyCode) ?? .twd
        var csvContent = ""

        // 庫存總覽
        let csvTitle = String.localized("csvInventorySummaryTitle")
        csvContent += "\(csvTitle)_\(event.title), \(selectedTimeRange.csvDateRangeText)\n"
        csvContent += "\n"

        // 商品名稱,類別,單價,現有庫存,庫存狀態,狀態,期間入庫,期間出庫,淨異動
        let h1 = String.localized("csvProductName")
        let h2 = String.localized("csvCategory")
        let h3 = String.localized("csvUnitPrice \(currencyCode)")
        let h4 = String.localized("csvCurrentStock")
        let h5 = String.localized("csvStockStatus")
        let h6 = String.localized("csvStatus")
        let h7 = String.localized("csvPeriodIn")
        let h8 = String.localized("csvPeriodOut")
        let h9 = String.localized("csvNetChange")
        csvContent += "\(h1),\(h2),\(h3),\(h4),\(h5),\(h6),\(h7),\(h8),\(h9)\n"

        let dateInterval = selectedTimeRange.dateInterval

        let allItems = inventoryItems

        for item in allItems {
            let productName = CSVExporter.escape(item.product.name)
            let categoryName = CSVExporter.escape(getCategoryName(for: item.product.categoryId))
            let unitPrice = MoneyHelper.toDisplayString(item.product.price, currency: currency)
            let currentStock = "\(item.currentStock)"
            // 庫存不足 / 庫存正常
            let stockStatus = item.isOversold
                ? String.localized("csvOversold")
                : (item.isLowStock ? String.localized("csvLowStock") : String.localized("csvInStock"))
            // 已下架 / 銷售中
            let productStatus = item.product.isDisabled ? String.localized("csvDisabled") : String.localized("csvActive")

            // 計算期間內的入庫和出庫
            let periodChanges = item.changes.filter { dateInterval.contains($0.timestamp) }
            let periodIn = periodChanges.filter { $0.change > 0 }.reduce(0) { $0 + $1.change }
            let periodOut = periodChanges.filter { $0.change < 0 }.reduce(0) { $0 + abs($1.change) }
            let netChange = periodIn - periodOut

            let periodInText = periodIn > 0 ? "+\(periodIn)" : "0"
            let periodOutText = periodOut > 0 ? "-\(periodOut)" : "0"
            let netChangeText = netChange >= 0 ? "+\(netChange)" : "\(netChange)"

            let row = "\(productName),\(categoryName),\(unitPrice),\(currentStock),\(stockStatus),\(productStatus),\(periodInText),\(periodOutText),\(netChangeText)\n"
            csvContent += row
        }

        return csvContent
    }

    /// 生成庫存異動明細 CSV
    func generateInventoryDetailCSV() -> String {
        var csvContent = ""

        // 庫存異動明細
        let csvTitle = String.localized("csvInventoryDetailTitle")
        csvContent += "\(csvTitle)_\(event.title), \(selectedTimeRange.csvDateRangeText)\n"
        csvContent += "\n"

        // 交易編號,日期時間,商品名稱,類別,狀態,異動原因,異動數量,變動後庫存
        let h1 = String.localized("csvTransactionId")
        let h2 = String.localized("csvDateTime")
        let h3 = String.localized("csvProductName")
        let h4 = String.localized("csvCategory")
        let h5 = String.localized("csvStatus")
        let h6 = String.localized("csvChangeReason")
        let h7 = String.localized("csvChangeQuantity")
        let h8 = String.localized("csvAfterStock")
        csvContent += "\(h1),\(h2),\(h3),\(h4),\(h5),\(h6),\(h7),\(h8)\n"

        let dateInterval = selectedTimeRange.dateInterval

        // 合併啟用和下架商品
        let allItems = inventoryItems

        // 預先計算每個商品每筆異動的「變動後庫存」
        var afterStockMap: [UUID: Int] = [:]  // changeId -> afterStock

        for item in allItems {
            // 取得該商品的所有異動紀錄（按時間升序排列）
            let sortedChanges = item.changes.sorted { $0.timestamp < $1.timestamp }

            // 計算所有異動的淨變化
            let totalChange = sortedChanges.reduce(0) { $0 + $1.change }

            // 推算最早異動前的庫存
            let stockBeforeAll = item.currentStock - totalChange

            // 依序計算每筆異動後的庫存
            var runningStock = stockBeforeAll
            for change in sortedChanges {
                runningStock += change.change
                afterStockMap[change.id] = runningStock
            }
        }

        // 收集所有期間內的異動紀錄
        var allChanges: [(change: InventoryChangeModel, product: ProductModel)] = []

        for item in allItems {
            let periodChanges = item.changes.filter { dateInterval.contains($0.timestamp) }
            for change in periodChanges {
                allChanges.append((change: change, product: item.product))
            }
        }

        // 按時間降序排列（最新的在最上面）
        allChanges.sort { $0.change.timestamp > $1.change.timestamp }

        // 建立 CSV 行
        for entry in allChanges {
            let change = entry.change
            let product = entry.product

            // 交易編號（銷售出庫與作廢回流有值）
            let transactionIdText: String
            if change.reason == .salesOut || change.reason == .voidRestock, let txId = change.transactionId {
                transactionIdText = TransactionModel.displayNumber(for: txId)
            } else {
                transactionIdText = "-"
            }

            let dateTime = DateFormatter.dateTime.string(from: change.timestamp)
            let productName = CSVExporter.escape(product.name)
            let categoryName = CSVExporter.escape(getCategoryName(for: product.categoryId))
            // 已下架 / 銷售中
            let productStatus = product.isDisabled ? String.localized("csvDisabled") : String.localized("csvActive")
            let reasonName = CSVExporter.escape(change.displayReasonName)
            let changeText = change.change >= 0 ? "+\(change.change)" : "\(change.change)"
            let afterStock = afterStockMap[change.id].map { String($0) } ?? "-"

            let row = "\(transactionIdText),\(dateTime),\(productName),\(categoryName),\(productStatus),\(reasonName),\(changeText),\(afterStock)\n"
            csvContent += row
        }

        return csvContent
    }

    /// 建立庫存總覽 CSV 檔案 URL
    func createInventorySummaryCSVFileURL() -> URL {
        // 庫存總覽
        return CSVExporter.write(
            content: generateInventorySummaryCSV(),
            label: String.localized("csvFileInventorySummary"),
            eventTitle: event.title
        )
    }

    /// 建立庫存異動明細 CSV 檔案 URL
    func createInventoryDetailCSVFileURL() -> URL {
        // 庫存異動明細
        return CSVExporter.write(
            content: generateInventoryDetailCSV(),
            label: String.localized("csvFileInventoryDetail"),
            eventTitle: event.title
        )
    }

    /// 取得類別名稱（從共用資料源的 categories 查）
    private func getCategoryName(for categoryId: UUID) -> String {
        dataSource.categoryName(for: categoryId)
    }

    // MARK: - Export Management

    /// 準備匯出（設定類型並生成 share items）
    func prepareExport(type: InventoryExportType) {
        selectedExportType = type
        currentShareItems = getShareItems(for: type)
    }

    /// 根據匯出類型取得 share items
    func getShareItems(for type: InventoryExportType) -> [Any] {
        switch type {
        case .all:
            return [
                createInventorySummaryCSVFileURL(),
                createInventoryDetailCSVFileURL()
            ]
        case .summary:
            return [createInventorySummaryCSVFileURL()]
        case .detail:
            return [createInventoryDetailCSVFileURL()]
        }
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

    /// 檢查產品是否有交易記錄
    func hasTransaction(for productId: UUID) -> Bool {
        transactionIndex.hasTransaction(productId: productId)
    }

    func removeProduct(byId productId: UUID) {
        guard let productRepo = productRepository else { return }
        let result = productRepo.deleteProduct(productId)

        switch result {
        case .deleted(let message):
            print(message)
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
            bundles: event.bundles,
            activeProductIds: Set(dataSource.products.map(\.id))
        )
    }

    func disableProduct(byId productId: UUID) {
        guard let productRepo = productRepository else { return }
        productRepo.disableProduct(productId)
    }

    func restoreProduct(byId productId: UUID) {
        guard let productRepo = productRepository else { return }
        productRepo.enableProduct(productId)
    }

    /// 處理下架操作
    func handleDisableAction(for productId: UUID) {
        // 已有交易記錄不可刪除，只能下架
        alertMessage = String.localized("productDetailCannotDelete")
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

    /// 判斷商品動作類型（有交易記錄只能下架，否則可直接刪除）
    func getActionType(for productId: UUID) -> ProductActionType {
        hasTransaction(for: productId) ? .disable : .delete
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
                // 下架操作的警告
                // 確認下架 / 確認 / 取消
                return Alert(
                    title: Text("productDetailConfirmDisableTitle"),
                    message: Text(alertMessage),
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
        event.bundles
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
        var bundles = event.bundles
        guard let index = bundles.firstIndex(where: { $0.id == id }) else { return }
        bundles[index].isDisabled = disabled
        saveBundles(bundles)
        // 從列上的按鈕觸發，沒有開著的確認視窗，失敗訊息直接顯示
        alertDidDismiss()
    }

    /// 刪除（不論有沒有交易紀錄都能刪；確認由 View 負責），連同本機照片。
    /// 在確認視窗的按鈕動作裡呼叫：失敗訊息留在 `pendingResultMessage`，視窗關閉後由 View 呼叫 `alertDidDismiss` 顯示
    func deleteBundle(_ id: UUID) {
        let bundles = event.bundles.filter { $0.id != id }
        guard bundles.count != event.bundles.count else { return }
        if saveBundles(bundles) {
            BundleImageStore.delete(for: id)
            noteBundleDeleted()
        }
    }

    /// 失敗訊息放進 `pendingResultMessage`，由 `alertDidDismiss` 顯示
    @discardableResult
    private func saveBundles(_ bundles: [BundleModel]) -> Bool {
        guard let eventRepository else { return false }
        guard eventRepository.saveBundles(bundles, forEventId: event.id) else {
            // 儲存失敗，請再試一次
            pendingResultMessage = String.localized("bundleSaveFailed")
            return false
        }
        loadData()
        return true
    }
}

// MARK: - Helper Enums

enum ProductActionType {
    case delete
    case disable
}
