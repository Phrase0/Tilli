//
//  EventDataSource.swift
//  Tilli
//
//  Created by Peiyun on 2026/9/12.
//
//  一個場次的完整資料快照，由場次工作區建立一次，三個分頁（POS／庫存／報表）共用。
//

import Foundation
import Combine

/// 場次工作區的唯一資料源。
///
/// - `event` 只有一個來源，三個分頁看到的是同一份
/// - 商品與類別**一起**重載，不會出現「商品是新鮮的、類別是舊快照」
/// - `allTransactions` 含已作廢交易（交易紀錄列表用）；`transactions` 是有效交易
///   （= `voidIndex.effective(allTransactions)`），報表共用這一份，所以報表自動排除作廢
/// - 切換 timeRange 只在記憶體篩選，不查 DB
/// - `transactionIndex` 由 `allTransactions` 建立一次，全場次共用（作廢不解鎖商品／類別）
@MainActor
final class EventDataSource: ObservableObject {

    @Published private(set) var event: EventModel
    @Published private(set) var products: [ProductModel] = []
    @Published private(set) var categories: [CategoryModel] = []
    /// 場次未刪除的套餐與組合（依顯示順序）
    @Published private(set) var bundles: [BundleModel] = []
    /// 含已作廢交易
    @Published private(set) var allTransactions: [TransactionModel] = []
    /// 有效交易（排除已作廢）
    @Published private(set) var transactions: [TransactionModel] = []
    @Published private(set) var voidIndex: TransactionVoidIndex = .empty
    @Published private(set) var inventoryChanges: [InventoryChangeModel] = []
    @Published private(set) var transactionIndex: TransactionIndex = .empty
    /// 全部收款碼（含已軟刪除的）。只用來把交易記下的收款碼 id 對回目前名稱。
    @Published private(set) var qrCodes: [QRCodeModel] = []

    /// 場次已被刪除（由工作區容器監看並 pop 回上一頁）。
    /// 「場次還在不在」是容器層的事，不由其中一個分頁負責。
    @Published private(set) var isEventDeleted = false

    private var eventRepository: EventRepository?
    private var productRepository: ProductRepository?
    private var transactionRepository: TransactionRepository?
    private var inventoryChangeRepository: InventoryChangeRepository?
    private var qrCodeRepository: QRCodeRepository?
    private var bundleRepository: BundleRepository?

    /// 匯入寫入後重新載入（存著才會持續收到；跟著這個物件釋放而取消）
    private var localDataObserver: AnyCancellable?

    /// 匯入寫入後重新載入完成時發送：各分頁收到後從這份資料重新整理自己的畫面資料
    /// （各分頁平常只在出現時取一次，停在頁面上時靠這個更新）
    let didReloadAfterImport = PassthroughSubject<Void, Never>()

    /// 載入過幾次。畫面用它判斷資料有沒有變（沒變就沿用上次的計算結果）
    private(set) var dataVersion = 0

    /// 上次載入之後有沒有任何 Core Data 存檔。存檔（含匯入合併）發生的執行緒不一定是主執行緒，
    /// 所以同步在原執行緒標記、用鎖保護，不能等到主執行緒排程才標（那樣剛存完立刻問會漏掉）。
    private final class StaleFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = true
        func mark() { lock.lock(); value = true; lock.unlock() }
        func clear() { lock.lock(); value = false; lock.unlock() }
        var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
    }
    private let staleFlag = StaleFlag()
    private var saveObserver: NSObjectProtocol?

    init(event: EventModel) {
        self.event = event
        let flag = staleFlag
        saveObserver = NotificationCenter.default.addObserver(forName: .NSManagedObjectContextDidSave, object: nil, queue: nil) { _ in
            flag.mark()
        }
        localDataObserver = NotificationCenter.default.publisher(for: .localDataDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.reload()
                    self.didReloadAfterImport.send()
                }
            }
    }

    // MARK: - 注入與載入

    /// 由場次工作區在 `onAppear` 注入 Repository 並立即載入
    /// （Repository 走 `@EnvironmentObject`，在 `init` 取不到）
    func attach(
        eventRepository: EventRepository,
        productRepository: ProductRepository,
        transactionRepository: TransactionRepository,
        inventoryChangeRepository: InventoryChangeRepository,
        bundleRepository: BundleRepository,
        qrCodeRepository: QRCodeRepository? = nil
    ) {
        self.eventRepository = eventRepository
        self.productRepository = productRepository
        self.transactionRepository = transactionRepository
        self.inventoryChangeRepository = inventoryChangeRepository
        self.qrCodeRepository = qrCodeRepository
        self.bundleRepository = bundleRepository
        reload()
    }

    deinit {
        if let saveObserver { NotificationCenter.default.removeObserver(saveObserver) }
    }

    /// 上次載入之後有存檔才重新載入；沒有就沿用目前的資料（進頁面、回到頁面時用）
    func reloadIfNeeded() {
        guard staleFlag.isSet else { return }
        reload()
    }

    /// 重新載入全部資料。匯入（`localDataDidChange`）後也會自動呼叫。
    ///
    /// ⭐ `event`、`categories`、`products`、`bundles` 一定一起更新：
    /// 不可以只重載商品而讓類別留在舊的快照上。
    func reload() {
        guard let productRepository, let transactionRepository, let inventoryChangeRepository,
              let bundleRepository else { return }
        staleFlag.clear()   // 先清再讀：讀的途中又有存檔，下次還會重新讀

        if let eventRepository {
            if let fresh = eventRepository.fetchEvent(by: event.id) {
                event = fresh
            } else {
                isEventDeleted = true
                return
            }
        }
        categories = eventRepository?.fetchCategories(forEventId: event.id) ?? categories
        products = productRepository.fetchProducts(forEventId: event.id)
        bundles = bundleRepository.fetchBundles(forEventId: event.id)
        allTransactions = transactionRepository.fetchTransactions(forEventId: event.id)
        voidIndex = TransactionVoidIndex(voids: transactionRepository.fetchVoids(forEventId: event.id))
        transactions = voidIndex.effective(allTransactions)
        inventoryChanges = inventoryChangeRepository.fetchChanges(forEventId: event.id)
        transactionIndex = TransactionIndex(transactions: allTransactions)
        qrCodes = qrCodeRepository?.fetchAllIncludingDeleted() ?? []
        dataVersion += 1
    }

    /// 收款碼目前的名稱（含已刪除的）；找不到回傳 nil，呼叫端改用交易記下的名稱快照
    func qrCodeName(for id: UUID) -> String? {
        qrCodes.first { $0.id == id }?.name
    }

    // MARK: - 查詢

    /// 依時間範圍取含作廢的全部交易（交易紀錄列表用）。範圍是左閉右開，篩選條件同 `transactions(in:)`。
    func allTransactions(in range: DateInterval?) -> [TransactionModel] {
        guard let range else { return allTransactions }
        return allTransactions.filter { range.containsHalfOpen($0.displayDate) }
    }

    /// 依時間範圍取有效交易（報表用，從記憶體篩選，不重複查 DB）。
    ///
    /// 用 `displayDate`（優先 `occurredAt`，否則 `timestamp`）判斷，範圍是左閉右開。
    func transactions(in range: DateInterval?) -> [TransactionModel] {
        guard let range else { return transactions }
        return transactions.filter { range.containsHalfOpen($0.displayDate) }
    }

    /// 啟用中的類別（依 sortOrder）
    var activeCategories: [CategoryModel] {
        categories.active
    }

    /// 可販售的商品（商品未下架 + 所屬類別存在且未停用）
    var activeProducts: [ProductModel] {
        products.filter { $0.isAvailableForSale(in: categories) }
    }

    /// 取得類別名稱（從目前的類別查，商品不另存類別名稱）
    func categoryName(for categoryId: UUID) -> String {
        // 未分類
        categories.first { $0.id == categoryId }?.name ?? String.localized("inventoryUncategorized")
    }

    /// 指定商品的庫存異動紀錄
    func inventoryChanges(forProductId productId: UUID) -> [InventoryChangeModel] {
        inventoryChanges.filter { $0.productId == productId }
    }
}

extension Array where Element == TransactionModel {

    /// 交易摘要（筆數 + 總金額）。
    ///
    /// ⭐ 一律用 `MoneyHelper.add`，不用原生 `+`（捨入行為不同）。場次列表與日曆都用這裡，是唯一的定義。
    var summary: (count: Int, total: Decimal) {
        (count: count, total: total)
    }

    /// 總金額
    var total: Decimal {
        reduce(Decimal(0)) { MoneyHelper.add($0, $1.totalAmount) }
    }
}
