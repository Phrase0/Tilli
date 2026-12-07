//
//  InventoryBundleDetailViewModel.swift
//  Tilli
//
//  Created by Peiyun on 2026/12/7.
//
//  套餐／組合詳細頁：價格、狀態（已下架／警告／可以賣）、成員或候選商品與各自庫存，
//  ⋯ 選單的下架／上架與刪除，編輯套餐後的改價提醒。資料從 `EventDataSource` 取，寫入經 `BundleRepository`。
//  這一頁不調庫存：點成員進商品詳細頁調整（庫存只有一個入口）。
//

import Foundation
import Combine

/// 套餐詳細頁的提醒視窗；`InventoryBundleDetailView` 依它產生 `Alert`
enum InventoryBundleDetailAlertKind: Identifiable {
    /// 確認刪除（內文帶套餐名稱）
    case confirmDelete(name: String)
    /// 一般提醒（按鈕動作的結果，例如儲存失敗）
    case reminder(String)

    var id: String {
        switch self {
        case .confirmDelete: return "delete"
        case .reminder(let message): return "reminder-\(message)"
        }
    }

    /// 一般提醒的內文
    var message: String? {
        if case .reminder(let message) = self { return message }
        return nil
    }
}

@MainActor
final class InventoryBundleDetailViewModel: ObservableObject {
    /// 目前的套餐；nil = 已刪除（View 返回清單）
    @Published private(set) var bundle: BundleModel?
    /// 成員（套餐）或候選商品（組合），依 `productIds` 順序
    @Published private(set) var members: [InventoryProductRowItem] = []
    /// 目前顯示的提醒視窗；關閉時 View 設回 nil
    @Published var alert: InventoryBundleDetailAlertKind?
    /// 確認視窗按鈕動作產生的結果訊息，等確認視窗關閉後才顯示（理由同 `InventoryProductDetailViewModel`）
    private(set) var pendingResultMessage: String?
    // MARK: 共用中場次的改價提醒（規則見 `RepriceReminder`，套餐表單判斷後回報）
    @Published var showsRepriceReminder = false
    private var repriceReminderPending = false

    let dataSource: EventDataSource
    let bundleId: UUID
    private var bundleRepository: BundleRepository?
    private var warning: String?
    private let thumbnails = InventoryThumbnailCache()
    private var importObserver: AnyCancellable?

    init(dataSource: EventDataSource, bundleId: UUID) {
        self.dataSource = dataSource
        self.bundleId = bundleId
        applySnapshot()
        // 匯入後資料源重新載入時，停在這一頁也更新
        importObserver = dataSource.didReloadAfterImport.sink { [weak self] in
            self?.applySnapshot()
        }
    }

    var event: EventModel { dataSource.event }

    /// 不是這台的場次：沒有 ⋯ 選單
    var isEditable: Bool { event.isOwnedByThisDevice }

    // MARK: - 載入

    func updateRepositories(bundleRepository: BundleRepository) {
        self.bundleRepository = bundleRepository
        loadData()
    }

    func loadData() {
        dataSource.reloadIfNeeded()
        applySnapshot()
    }

    private func applySnapshot() {
        bundle = dataSource.bundles.first { $0.id == bundleId }
        guard let bundle else {
            members = []
            warning = nil
            return
        }
        let productsById = Dictionary(dataSource.products.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        members = bundle.productIds.compactMap { productsById[$0] }.map {
            InventoryProductRowItem(product: $0, currency: event.currency,
                                    thumbnail: thumbnails.image(for: $0.id, data: $0.imageData))
        }
        warning = InventoryBundleSummary(bundles: dataSource.bundles, products: dataSource.products,
                                         categories: dataSource.categories, searchText: "").warning(bundle)
    }

    // MARK: - 顯示

    var priceText: String {
        bundle.map { $0.price.money(currency: event.currency) } ?? ""
    }

    /// 組合：任選 %lld 個；套餐為 nil
    var comboCountText: String? {
        guard let bundle, case .chooseAny(let count) = bundle.mode else { return nil }
        return String.localized("bundleChooseCount \(count)")
    }

    /// 已下架 → 「已下架」；有警告 → 警告文字；其他 → 「可以賣」
    var statusText: String {
        if bundle?.isDisabled == true {
            // 已下架
            return String.localized("bundleMemberDisabledTag")
        }
        // 可以賣
        return warning ?? String.localized("inventoryBundleSellable")
    }

    var statusIsAlert: Bool {
        bundle?.isDisabled != true && warning != nil
    }

    // MARK: - 下架／上架／刪除

    /// 下架／上架（直接執行，沒有確認視窗）；失敗時直接顯示提醒
    func toggleDisabled() {
        guard let bundleRepository, var bundle else { return }
        bundle.isDisabled.toggle()
        if bundleRepository.save([bundle], forEventId: event.id) {
            loadData()
        } else {
            // 儲存失敗，請再試一次
            pendingResultMessage = String.localized("bundleSaveFailed")
        }
        alertDidDismiss()
    }

    func handleDeleteAction() {
        guard let bundle else { return }
        alert = .confirmDelete(name: bundle.name)
    }

    /// 確認刪除（軟刪除，不論有沒有交易紀錄都能刪，照片一併清掉）。
    /// 回傳是否刪除成功；失敗訊息留在 `pendingResultMessage`，視窗關閉後由 `alertDidDismiss` 顯示
    @discardableResult
    func confirmAlert(_ kind: InventoryBundleDetailAlertKind) -> Bool {
        guard case .confirmDelete = kind, let bundleRepository else { return false }
        guard bundleRepository.softDelete(bundleId) else {
            // 儲存失敗，請再試一次
            pendingResultMessage = String.localized("bundleSaveFailed")
            return false
        }
        loadData()
        return true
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

    /// 套餐表單存檔後回報需要改價提醒（表單關閉、回到這一頁後才顯示）
    func noteRepriceSaved() {
        repriceReminderPending = true
    }

    func presentPendingRepriceReminder() {
        guard repriceReminderPending else { return }
        repriceReminderPending = false
        DispatchQueue.main.async { [weak self] in
            self?.showsRepriceReminder = true
        }
    }
}
