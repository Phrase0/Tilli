//
//  InventoryProductDetailViewModel.swift
//  Tilli
//
//  Created by Peiyun on 2026/12/7.
//
//  商品詳細頁：現有庫存、依日分組的異動紀錄（`InventoryChangeHistory`），⋯ 選單的下架／上架／刪除，
//  編輯商品後的改價提醒。資料從場次工作區的 `EventDataSource` 取，寫入經 `ProductRepository`。
//  導覽單向：這一頁不連到套餐。
//

import Foundation
import Combine

/// 商品詳細頁的提醒視窗；`InventoryProductDetailView` 依它產生 `Alert`
enum InventoryProductDetailAlertKind: Identifiable {
    /// 確認重新上架
    case confirmRestore
    /// 確認下架
    case confirmDisable
    /// 確認刪除；`title` 為 nil 時用預設的「確認刪除」
    case confirmDelete(title: String?, message: String)
    /// 一般提醒（按鈕動作的結果，例如儲存失敗）
    case reminder(String)

    var id: String {
        switch self {
        case .confirmRestore: return "restore"
        case .confirmDisable: return "disable"
        case .confirmDelete: return "delete"
        case .reminder(let message): return "reminder-\(message)"
        }
    }

    /// 確認視窗（一般提醒為 false）
    var isConfirmation: Bool {
        if case .reminder = self { return false }
        return true
    }

    /// 刪除確認的自訂標題
    var title: String? {
        if case .confirmDelete(let title, _) = self { return title }
        return nil
    }

    /// 刪除確認或一般提醒的內文
    var message: String? {
        switch self {
        case .confirmDelete(_, let message), .reminder(let message): return message
        case .confirmRestore, .confirmDisable: return nil
        }
    }
}

@MainActor
final class InventoryProductDetailViewModel: ObservableObject {
    /// 目前的商品；nil = 已刪除（View 返回上一頁）
    @Published private(set) var product: ProductModel?
    /// 異動紀錄的時間範圍（預設同管理頁原本：無限期場次最近 30 天、其他全部）
    @Published var selectedTimeRange: ReportTimeRange {
        didSet { rebuildDays() }
    }
    /// 時間範圍內的異動，依日分組
    @Published private(set) var days: [InventoryChangeDay] = []
    /// 展開單筆銷售的日子
    @Published private(set) var expandedSalesDays: Set<Date> = []
    /// 目前顯示的提醒視窗；關閉時 View 設回 nil
    @Published var alert: InventoryProductDetailAlertKind?
    /// 確認視窗按鈕動作產生的結果訊息，等確認視窗關閉（`alertDidDismiss`）後才顯示。
    /// SwiftUI 關閉 alert 時會把 `alert` 設回 nil，在按鈕動作裡直接設定會被蓋掉。
    private(set) var pendingResultMessage: String?
    // MARK: 共用中場次的改價提醒（規則見 `RepriceReminder`，商品表單判斷後回報）
    @Published var showsRepriceReminder = false
    private var repriceReminderPending = false

    /// 場次有兩台以上裝置記過異動時，異動列才顯示裝置名稱（載入時算一次）
    private(set) var showsDeviceNames = false
    /// 「今天」（時間範圍用），測試時注入
    var today: () -> Date = { Date() }

    let dataSource: EventDataSource
    let productId: UUID
    /// 從套餐詳細頁點成員進來：只能看庫存、調整庫存（編輯、下架、刪除只從清單進去做）
    let isOpenedFromBundle: Bool
    /// 最近一次刪除連帶刪掉了套餐／組合（清單據此判斷要不要提醒改價）
    private(set) var didDeleteBundles = false
    private var productRepository: ProductRepository?
    private var changes: [InventoryChangeModel] = []
    private var importObserver: AnyCancellable?

    init(dataSource: EventDataSource, productId: UUID, isOpenedFromBundle: Bool) {
        self.dataSource = dataSource
        self.productId = productId
        self.isOpenedFromBundle = isOpenedFromBundle
        selectedTimeRange = ReportTimeRange(event: dataSource.event, now: Date())
        applySnapshot()
        // 匯入後資料源重新載入時，停在這一頁也更新（跟著這個物件釋放而取消）
        importObserver = dataSource.didReloadAfterImport.sink { [weak self] in
            self?.applySnapshot()
        }
    }

    var event: EventModel { dataSource.event }

    /// 調整庫存：這台的場次才可以（不是這台的場次只能收銀、作廢）
    var canAdjustStock: Bool { event.isOwnedByThisDevice }

    /// ⋯ 選單（編輯、下架／上架、刪除）：這台的場次、而且是從清單進來
    var showsActionMenu: Bool { event.isOwnedByThisDevice && !isOpenedFromBundle }

    // MARK: - 載入

    /// 注入寫入用的 Repository（讀取一律走 dataSource）並載入
    func updateRepositories(productRepository: ProductRepository) {
        self.productRepository = productRepository
        loadData()
    }

    /// 有存檔才重讀資料源，再複製快照
    func loadData() {
        dataSource.reloadIfNeeded()
        applySnapshot()
    }

    private func applySnapshot() {
        product = dataSource.products.first { $0.id == productId }
        changes = dataSource.inventoryChanges(forProductId: productId)
        showsDeviceNames = DeviceName.showsDeviceNames(dataSource.inventoryChanges.map(\.deviceName))
        rebuildDays()
    }

    private func rebuildDays() {
        days = InventoryChangeHistory.days(
            changes, in: selectedTimeRange.dateInterval(now: today()), calendar: .current
        )
    }

    // MARK: - 庫存卡片

    private var stockItem: InventoryProductItem? {
        product.map { InventoryProductItem(id: $0.id, product: $0, changes: []) }
    }

    /// 庫存警告（超賣／庫存不足）；庫存正常、已下架時不顯示
    var stockWarning: String? {
        guard let item = stockItem, !item.product.isDisabled else { return nil }
        if item.isOversold {
            // 超賣
            return String.localized("inventoryChangeOversold")
        }
        if item.isLowStock {
            // 庫存不足
            return String.localized("inventoryChangeLowStock")
        }
        return nil
    }

    // MARK: - 異動紀錄的顯示文字

    func dayTitle(_ day: InventoryChangeDay) -> String {
        DateFormatter.monthDayWeekday.string(from: day.id)
    }

    func timeText(_ date: Date) -> String {
        DateFormatter.timeOnly.string(from: date)
    }

    /// 銷售合併列的時間：只有一筆時顯示那一筆的時間，否則「最早–最晚」
    func timeRangeText(_ summary: InventorySalesSummary) -> String {
        summary.count == 1 ? timeText(summary.last) : "\(timeText(summary.first))–\(timeText(summary.last))"
    }

    /// 共 %lld 筆
    func salesCountText(_ summary: InventorySalesSummary) -> String {
        String.localized("inventoryHistorySalesCount \(summary.count)")
    }

    func changeText(_ amount: Int) -> String {
        amount >= 0 ? "+\(amount)" : "\(amount)"
    }

    func isSalesExpanded(_ summary: InventorySalesSummary) -> Bool {
        expandedSalesDays.contains(summary.day)
    }

    func toggleSales(_ summary: InventorySalesSummary) {
        if expandedSalesDays.contains(summary.day) {
            expandedSalesDays.remove(summary.day)
        } else {
            expandedSalesDays.insert(summary.day)
        }
    }

    // MARK: - 下架／上架／刪除

    /// 賣過的商品只能下架、不能刪（與 `ProductRepository.deleteProduct` 的守衛同一份判斷）
    var canDelete: Bool {
        !dataSource.transactionIndex.hasTransaction(productId: productId)
    }

    func handleDisableAction() {
        alert = .confirmDisable
    }

    func handleRestoreAction() {
        alert = .confirmRestore
    }

    /// 被套餐／組合使用時，確認視窗先列出影響
    func handleDeleteAction() {
        let impact = deletionImpact()
        if impact.isEmpty {
            // 確定要刪除此產品嗎？
            alert = .confirmDelete(title: nil, message: String.localized("productDetailConfirmDelete"))
        } else {
            alert = .confirmDelete(
                // 刪除「%@」？
                title: String.localized("productDeleteImpactTitle \(product?.name ?? "")"),
                message: impact.confirmationMessage(for: .product)
            )
        }
    }

    /// 刪除這個商品對套餐／組合的影響（與 `ProductRepository.deleteProduct` 同一份規則）
    private func deletionImpact() -> BundleDeletionImpact {
        BundleDeletionImpact.impact(
            ofDeleting: [productId],
            bundles: dataSource.bundles,
            activeProductIds: Set(dataSource.products.map(\.id))
        )
    }

    /// 確認視窗按下確認：下架、刪除或重新上架後重新載入（一般提醒不做事）。
    /// 失敗訊息留在 `pendingResultMessage`，視窗關閉後由 `alertDidDismiss` 顯示
    func confirmAlert(_ kind: InventoryProductDetailAlertKind) {
        guard let productRepository else { return }
        switch kind {
        case .confirmRestore:
            if !productRepository.enableProduct(productId) {
                // 儲存失敗，請再試一次
                pendingResultMessage = String.localized("productSaveFailed")
            }
        case .confirmDisable:
            if !productRepository.disableProduct(productId) {
                // 儲存失敗，請再試一次
                pendingResultMessage = String.localized("productSaveFailed")
            }
        case .confirmDelete:
            let impact = deletionImpact()
            switch productRepository.deleteProduct(productId) {
            case .deleted:
                didDeleteBundles = !impact.deletedRecordIds.isEmpty
            case .failed(let message):
                pendingResultMessage = message
            }
        case .reminder:
            return
        }
        loadData()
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

    // MARK: - 改價提醒

    /// 商品表單存檔後回報需要改價提醒（表單關閉、回到這一頁後才顯示）
    func noteRepriceSaved() {
        repriceReminderPending = true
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
