//
//  EventRepository.swift
//  Tilli
//
//  Created by Peiyun on 2025/7/27.
//

import CoreData
import SwiftUI

/// 場次驗證結果
enum EventValidationResult {
    case success
    case failure(String)  // 失敗時包含錯誤訊息

    var isValid: Bool {
        if case .success = self {
            return true
        }
        return false
    }

    var errorMessage: String? {
        if case .failure(let message) = self {
            return message
        }
        return nil
    }
}

class EventRepository: ObservableObject {
    private let container: NSPersistentContainer
    private let context: NSManagedObjectContext

    @Published var events: [EventModel] = []

    init(container: NSPersistentContainer = PersistenceController.shared.container) {
        self.container = container
        self.context = container.viewContext
        fetchEvents()

    }


    // MARK: - Event CRUD Operations
    
    /// 取得所有 Event，包含完整的 Category、Product、Transaction
    func fetchEvents() {
        let request: NSFetchRequest<CDEventEntity> = CDEventEntity.fetchRequest()
        request.predicate = SoftDelete.notDeleted
        request.sortDescriptors = [NSSortDescriptor(key: "createdAt", ascending: false)]
        
        // 預先載入相關資料，避免多次查詢
        request.relationshipKeyPathsForPrefetching = ["categories", "categories.products", "transactions"]

        do {
            let result = try context.fetch(request)
            let newEvents = result.map { $0.toModel() }
            self.events = newEvents
        } catch {
            print("Fetch events failed:", error)
        }
    }

    /// 根據 ID 取得特定 Event
    func fetchEvent(by id: UUID) -> EventModel? {
        let request: NSFetchRequest<CDEventEntity> = CDEventEntity.fetchRequest()
        request.predicate = SoftDelete.and(NSPredicate(format: "id == %@", id as CVarArg))
        request.relationshipKeyPathsForPrefetching = ["categories", "categories.products", "transactions"]

        do {
            if let entity = try context.fetch(request).first {
                return entity.toModel()
            }
        } catch {
            print("Fetch event by ID failed:", error)
        }
        return nil
    }

    /// 新增 Event（僅處理 Event 層級）
    func addEvent(_ model: EventModel) {
        // 驗證場次資料
        let validationResult = validateEvent(model)
        guard validationResult.isValid else {
            print("❌ 場次驗證失敗: \(validationResult.errorMessage ?? "未知錯誤")")
            return
        }

        let entity = CDEventEntity(context: context)
        entity.update(from: model, context: context)
        entity.ownership = .thisDevice(since: Date(), deviceName: DeviceName.current())

        // 創建 Categories 和 Products
        for categoryModel in model.categories {
            let categoryEntity = CDCategoryEntity(context: context)
            categoryEntity.update(from: categoryModel, context: context)
            categoryEntity.event = entity

            for productModel in categoryModel.products {
                let productEntity = CDProductEntity(context: context)
                productEntity.update(from: productModel, context: context)
                productEntity.category = categoryEntity
            }
        }

        if saveContext() {
            fetchEvents()
        }
    }

    /// 儲存場次的組合與套餐。`updateEvent` 不從 model 寫 `bundlesData`（避免設定頁的舊快照覆蓋），
    /// 只在移除類別時依資料庫現值連帶處理；其餘套餐寫入一律走這裡。找不到場次回傳 false。
    @discardableResult
    func saveBundles(_ active: [BundleModel], forEventId eventId: UUID, now: Date = Date()) -> Bool {
        let request: NSFetchRequest<CDEventEntity> = CDEventEntity.fetchRequest()
        request.predicate = SoftDelete.and(NSPredicate(format: "id == %@", eventId as CVarArg))
        guard let entity = try? context.fetch(request).first else {
            print("saveBundles: event not found")
            return false
        }
        // 不是擁有者時只能改排序（spec §9.7），內容有變就拒絕；只改排序時記為這台排過
        let ownedHere = entity.ownership.isOwnedByThisDevice
        if !ownedHere {
            func ignoringOrder(_ list: [BundleModel]) -> [UUID: BundleModel] {
                Dictionary(list.map { bundle -> (UUID, BundleModel) in
                    var copy = bundle
                    copy.sortOrder = 0
                    return (bundle.id, copy)
                }, uniquingKeysWith: { a, _ in a })
            }
            guard ignoringOrder(active) == ignoringOrder(entity.activeBundles) else {
                print("saveBundles: 不是擁有者，不能改套餐內容")
                return false
            }
        }
        // 編碼失敗就不寫：寫入 nil 等於清空所有套餐，還會回報成功
        guard let data = try? JSONEncoder().encode(active) else {
            print("saveBundles: encode failed")
            return false
        }
        entity.bundlesData = data
        guard saveContext() else { return false }
        if !ownedHere { OwnershipLocalState.markLocallyOrdered(eventId) }
        fetchEvents()
        return true
    }

    /// 更新 Event（包含 Category 的變更處理）
    func updateEvent(_ model: EventModel, now: Date = Date()) {
        // 驗證場次資料
        let validationResult = validateEvent(model)
        guard validationResult.isValid else {
            print("❌ 場次驗證失敗: \(validationResult.errorMessage ?? "未知錯誤")")
            return
        }

        let request: NSFetchRequest<CDEventEntity> = CDEventEntity.fetchRequest()
        request.predicate = SoftDelete.and(NSPredicate(format: "id == %@", model.id as CVarArg))
        request.relationshipKeyPathsForPrefetching = ["categories", "categories.products"]

        do {
            guard let entity = try context.fetch(request).first else {
                print("Event not found for update")
                return
            }
            // 不是擁有者不能改場次設定（spec §9.7）：只拒絕
            guard entity.ownership.isOwnedByThisDevice else {
                print("updateEvent: 不是擁有者，不能改場次設定")
                return
            }

            // 更新 Event 基本屬性
            entity.title = model.title
            entity.startDate = model.startDate
            entity.endDate = model.endDate
            entity.dateType = model.dateType.rawValue
            entity.currency = model.currency
            entity.discountsData = try? JSONEncoder().encode(model.discounts)

            // 處理 Categories 的變更（移除類別會連帶處理套餐／組合）
            let deletedBundleIds = updateCategoriesForEvent(entity: entity, newCategories: model.categories, now: now)

            if saveContext() {
                deletedBundleIds.forEach { BundleImageStore.delete(for: $0) }
                fetchEvents()
            }
        } catch {
            print("Update event failed:", error)
        }
    }
    
    /// 更新 Event 的 Categories（不存檔）。回傳連帶刪除的套餐／組合 id，存檔成功後才刪照片檔。
    private func updateCategoriesForEvent(entity: CDEventEntity, newCategories: [CategoryModel], now: Date) -> [UUID] {
        let existingCategories = Set(SoftDeleteOps.activeCategories(of: entity))
        let existingCategoryIds = Set(existingCategories.map { $0.id })
        // 已刪除的類別 id 也算「存在」：過期的 EventModel 帶著它時不可再建一個同 id 的類別
        let allCategoryIds = Set((entity.categories as? Set<CDCategoryEntity> ?? []).map { $0.id })
        let newCategoryIds = Set(newCategories.map { $0.id })

        // 找出需要刪除的 categories
        let categoriesToDelete = existingCategories.filter { !newCategoryIds.contains($0.id) }

        // 找出需要新增的 categories
        let categoriesToAdd = newCategories.filter { !allCategoryIds.contains($0.id) }

        // 找出需要更新的 categories
        let categoriesToUpdate = newCategories.filter { existingCategoryIds.contains($0.id) }

        // 刪除不再需要的 categories（但要檢查是否有交易記錄）
        //
        // 守衛（repository 是最後一道防線）**只拒絕、不偷偷做別的事**：
        // 有交易的類別原封不動留著，UI 重載後會看到它還在。
        //
        // ⭐ 判斷一律用 `SummaryItem.categoryId` 快照（`TransactionIndex`），
        // 與 `AddEventViewModel.getSwipeAction` 用同一份答案；商品之後搬到別的類別，答案也不變。
        //
        // 刪除類別會一併刪除（軟刪除）底下商品；這些商品被套餐／組合使用時，同一次存檔連帶處理
        // （規則見 `BundleDeletionImpact`，設定頁的確認視窗已先列出同一份影響）。
        let index = transactionIndex(forEventId: entity.id)
        let removable = categoriesToDelete.filter { categoryEntity in
            guard let index, !index.hasTransaction(categoryId: categoryEntity.id) else {
                print("🔴 類別「\(categoryEntity.name)」已有交易紀錄（或索引建立失敗），不予刪除")
                return false
            }
            return true
        }
        var deletedBundleIds: [UUID] = []
        if !removable.isEmpty {
            let productIds = Set(removable.flatMap { SoftDeleteOps.activeProducts(of: $0) }.map(\.id))
            let impact = BundleDeletionImpact.impact(
                ofDeleting: productIds,
                bundles: entity.activeBundles,
                activeProductIds: SoftDeleteOps.activeProductIds(of: entity)
            )
            if let ids = SoftDeleteOps.applyBundleImpact(impact, to: entity, now: now) {
                deletedBundleIds = ids
                for categoryEntity in removable {
                    SoftDeleteOps.deleteCategory(categoryEntity, now: now)
                }
            } else {
                print("🔴 套餐資料編碼失敗，類別不予刪除")
            }
        }

        // 新增新的 categories
        for categoryModel in categoriesToAdd {
            let categoryEntity = CDCategoryEntity(context: context)
            categoryEntity.update(from: categoryModel, context: context)
            categoryEntity.event = entity
            entity.addToCategories(categoryEntity)

            // 新增該 category 下的 products
            for productModel in categoryModel.products {
                let productEntity = CDProductEntity(context: context)
                productEntity.update(from: productModel, context: context)
                productEntity.category = categoryEntity
                categoryEntity.addToProducts(productEntity)
            }
        }

        // 更新現有的 categories
        for categoryModel in categoriesToUpdate {
            if let categoryEntity = existingCategories.first(where: { $0.id == categoryModel.id }) {
                // 檢查是否有實際變更
                let nameChanged = categoryEntity.name != categoryModel.name
                let disabledChanged = categoryEntity.isDisabled != categoryModel.isDisabled
                let sortOrderChanged = categoryEntity.sortOrder != Int16(categoryModel.sortOrder)

                // 更新基本屬性
                categoryEntity.name = categoryModel.name
                categoryEntity.isDisabled = categoryModel.isDisabled
                categoryEntity.sortOrder = Int16(categoryModel.sortOrder)

                if nameChanged || disabledChanged || sortOrderChanged {
                }
            }
        }
        return deletedBundleIds
    }

    /// 刪除 Event（軟刪除）
    ///
    /// 場次、底下尚未刪除的類別與商品標上 `deletedAt`（類別、商品另標 `deletedWithEvent`）。
    /// 交易、作廢紀錄、庫存異動、商品圖片與套餐照片檔都保留（照片檔由啟動時的清理依 30 天規則處理）。
    /// 改由這台管理（spec §9.6）：場次與可接手的收款碼擁有者換成這台、`ownerSince` = 現在，從可接手清單拿掉。
    /// 存檔失敗回傳 false 並撤回。
    @discardableResult
    func claimOwnership(eventIds: Set<UUID>, qrCodeIds: Set<UUID> = [], now: Date = Date(),
                        defaults: UserDefaults = .standard) -> Bool {
        let mine = Ownership.thisDevice(since: now, deviceName: DeviceName.current(defaults: defaults))
        let eventRequest: NSFetchRequest<CDEventEntity> = CDEventEntity.fetchRequest()
        eventRequest.predicate = NSPredicate(format: "id IN %@", Array(eventIds))
        for event in (try? context.fetch(eventRequest)) ?? [] { event.ownership = mine }
        if !qrCodeIds.isEmpty {
            let qrRequest: NSFetchRequest<CDQRCodeEntity> = CDQRCodeEntity.fetchRequest()
            qrRequest.predicate = NSPredicate(format: "id IN %@", Array(qrCodeIds))
            for qrCode in (try? context.fetch(qrRequest)) ?? [] { qrCode.ownership = mine }
        }
        guard saveContext() else { return false }
        OwnershipLocalState.removeClaimable(eventIds: eventIds, qrCodeIds: qrCodeIds, defaults: defaults)
        fetchEvents()
        NotificationCenter.default.post(name: .localDataDidChange, object: nil)
        return true
    }

    func deleteEvent(_ eventId: UUID, now: Date = Date()) {
        guard SoftDeleteOps.deleteEvent(eventId, now: now, in: context) else { return }
        if saveContext() {
            fetchEvents()
        }
    }

    // MARK: - 最近刪除（會員功能，權限檢查於第 4 批加入）

    /// 刪除未滿 30 天的場次，刪除時間新到舊
    func fetchRecentlyDeletedEvents(now: Date = Date()) -> [EventModel] {
        let request: NSFetchRequest<CDEventEntity> = CDEventEntity.fetchRequest()
        request.predicate = NSPredicate(format: "deletedAt != nil AND purgedAt == nil")
        let entities = (try? context.fetch(request)) ?? []
        return entities
            .filter { RecentlyDeleted.isListed(deletedAt: $0.deletedAt ?? now, now: now) }
            .sorted { ($0.deletedAt ?? .distantPast) > ($1.deletedAt ?? .distantPast) }
            .map { EventModel(entity: $0) }
    }

    /// 復原已刪除的場次（規則見 `SoftDeleteOps.restoreEvent`）。存檔失敗回傳 false 並撤回。
    func restoreEvent(_ eventId: UUID, now: Date = Date()) -> Bool {
        guard SoftDeleteOps.restoreEvent(eventId, now: now, in: context) else { return false }
        guard saveContext() else { return false }
        fetchEvents()
        return true
    }

    /// 一次復原多個場次（「最近刪除」的全部復原／復原勾選的），同一次存檔。
    /// 任何一個不能復原（找不到、未刪除、已永久刪除）就全部撤回並回傳 false。
    func restoreEvents(_ eventIds: [UUID], now: Date = Date()) -> Bool {
        for id in eventIds {
            guard SoftDeleteOps.restoreEvent(id, now: now, in: context) else {
                context.rollback()
                return false
            }
        }
        guard saveContext() else { return false }
        fetchEvents()
        return true
    }

    /// 在「最近刪除」永久刪除場次：設 `purgedAt`，
    /// 同一次存檔清掉商品圖片；存檔成功後刪套餐照片檔。tombstone 照常保留。
    /// 只處理已刪除、尚未永久刪除的場次；其他 id 略過。存檔失敗回傳 false 並撤回。
    func permanentlyDeleteEvents(_ eventIds: [UUID], now: Date = Date()) -> Bool {
        guard !eventIds.isEmpty else { return true }
        let request: NSFetchRequest<CDEventEntity> = CDEventEntity.fetchRequest()
        request.predicate = NSPredicate(format: "id IN %@ AND deletedAt != nil AND purgedAt == nil", eventIds)
        let events = (try? context.fetch(request)) ?? []
        guard !events.isEmpty else { return true }
        for event in events {
            event.purgedAt = now
        }
        let bundleIds = clearImages(of: events)
        guard saveContext() else { return false }
        bundleIds.forEach { BundleImageStore.delete(for: $0) }
        return true
    }

    /// 刪除滿 30 天的場次：清掉底下商品圖片與所有套餐的照片檔。可重複執行。
    func purgeExpiredDeletedImages(now: Date = Date()) {
        let request: NSFetchRequest<CDEventEntity> = CDEventEntity.fetchRequest()
        request.predicate = NSPredicate(format: "deletedAt != nil")
        let expired = ((try? context.fetch(request)) ?? []).filter {
            RecentlyDeleted.isImageExpired(deletedAt: $0.deletedAt ?? now, now: now)
        }
        guard !expired.isEmpty else { return }

        let bundleIds = clearImages(of: expired)
        if context.hasChanges { saveContext() }
        bundleIds.forEach { BundleImageStore.delete(for: $0) }
    }

    /// 清掉場次底下商品的圖片（不存檔），回傳要刪照片檔的套餐 id
    private func clearImages(of events: [CDEventEntity]) -> [UUID] {
        var bundleIds: [UUID] = []
        for event in events {
            bundleIds += event.activeBundles.map(\.id)
            let productRequest: NSFetchRequest<CDProductEntity> = CDProductEntity.fetchRequest()
            productRequest.predicate = NSPredicate(format: "eventId == %@ AND imageData != nil", event.id as CVarArg)
            for product in (try? context.fetch(productRequest)) ?? [] {
                product.imageData = nil
            }
        }
        return bundleIds
    }

    // MARK: - Transaction Operations (僅允許新增)

    /// 結帳寫入：交易、銷售扣庫存異動、商品庫存在**同一次存檔**完成。
    /// 找不到場次或存檔失敗回傳 false，失敗時全部撤回（交易、異動、庫存都不留）。
    /// `stockUpdates` 是各商品結帳後的庫存（`CheckoutRecorder.stockUpdates`），可以是負數（超賣）。
    func recordCheckout(
        _ record: CheckoutRecorder.Record,
        stockUpdates: [UUID: Int],
        deviceName: String = DeviceName.current()
    ) -> Bool {
        guard let eventEntity = fetchEventEntity(by: record.transaction.eventId) else {
            print("找不到對應 event，無法寫入結帳")
            return false
        }
        let now = Date()

        let transaction = CDTransactionEntity(context: context)
        transaction.update(from: record.transaction, context: context)
        transaction.deviceName = deviceName
        eventEntity.addToTransactions(transaction)

        insertLedgerChanges(record.inventoryChanges, stockUpdates: stockUpdates,
                            event: eventEntity, deviceName: deviceName, at: now)

        guard saveContext() else { return false }
        TransactionRepository.shared.notifyTransactionsChanged()
        return true
    }

    /// 作廢寫入：作廢紀錄、（回流時）作廢回流異動、商品庫存在**同一次存檔**完成。
    /// 同一筆交易已有作廢紀錄、有回流異動卻找不到場次、或存檔失敗時回傳 false，什麼都不留。
    /// `stockUpdates` 是各商品回流後的庫存（`VoidRecorder.stockUpdates`）。
    func recordVoid(
        _ record: VoidRecorder.Record,
        stockUpdates: [UUID: Int],
        deviceName: String = DeviceName.current()
    ) -> Bool {
        let existing: NSFetchRequest<CDTransactionVoidEntity> = CDTransactionVoidEntity.fetchRequest()
        existing.predicate = NSPredicate(format: "transactionId == %@", record.void.transactionId as CVarArg)
        existing.fetchLimit = 1
        guard (try? context.count(for: existing)) == 0 else {
            print("交易已作廢或無法確認，不重複寫入")
            return false
        }
        let now = Date()

        if !record.inventoryChanges.isEmpty {
            guard let eventEntity = fetchEventEntity(by: record.void.eventId) else {
                print("找不到對應 event，無法寫入作廢回流")
                return false
            }
            insertLedgerChanges(record.inventoryChanges, stockUpdates: stockUpdates,
                                event: eventEntity, deviceName: deviceName, at: now)
        }

        let void = CDTransactionVoidEntity(context: context)
        void.update(from: record.void, context: context)
        void.deviceName = deviceName

        guard saveContext() else { return false }
        TransactionRepository.shared.notifyTransactionsChanged()
        return true
    }

    /// 建立異動 entity 並套用庫存，不存檔（給 recordCheckout／recordVoid 共用）
    private func insertLedgerChanges(
        _ changes: [InventoryChangeModel],
        stockUpdates: [UUID: Int],
        event: CDEventEntity,
        deviceName: String,
        at date: Date
    ) {
        let productIds = Set(changes.map(\.productId)).union(stockUpdates.keys)
        let products = fetchProductEntities(by: productIds)

        for change in changes {
            InventoryChangeRepository.insertChange(
                change, event: event, product: products[change.productId],
                deviceName: deviceName, at: date, in: context
            )
        }
        for (productId, newStock) in stockUpdates {
            guard let product = products[productId] else { continue }
            product.stock = Int32(clamping: newStock)
        }
    }

    /// 依庫存異動重算指定商品的 `stock` 並存檔（推導規則在 `InventoryLedger`）。存檔失敗回傳 false 並撤回。
    func recomputeStock(productIds: Set<UUID>) -> Bool {
        StockRecalculator.recompute(productIds: productIds, in: context)
        return saveContext()
    }

    private func fetchEventEntity(by eventId: UUID) -> CDEventEntity? {
        let request: NSFetchRequest<CDEventEntity> = CDEventEntity.fetchRequest()
        request.predicate = NSPredicate(format: "id == %@", eventId as CVarArg)
        request.fetchLimit = 1
        return try? context.fetch(request).first
    }

    private func fetchProductEntities(by productIds: Set<UUID>) -> [UUID: CDProductEntity] {
        guard !productIds.isEmpty else { return [:] }
        let request: NSFetchRequest<CDProductEntity> = CDProductEntity.fetchRequest()
        request.predicate = NSPredicate(format: "id IN %@", Array(productIds))
        let entities = (try? context.fetch(request)) ?? []
        return Dictionary(entities.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// 複製場次（包含所有類別和產品，但不包含交易記錄）
    func duplicateEvent(
        originalEventId: UUID,
        newTitle: String,
        newStartDate: Date,
        newEndDate: Date?,
        newDateType: EventDateType
    ) -> EventModel? {
        let request: NSFetchRequest<CDEventEntity> = CDEventEntity.fetchRequest()
        request.predicate = SoftDelete.and(NSPredicate(format: "id == %@", originalEventId as CVarArg))
        request.relationshipKeyPathsForPrefetching = ["categories", "categories.products"]

        do {
            guard let originalEntity = try context.fetch(request).first else {
                print("找不到要複製的場次")
                return nil
            }

            // 創建新的 Event 實體
            let newEventEntity = CDEventEntity(context: context)
            newEventEntity.id = UUID()
            newEventEntity.title = newTitle
            newEventEntity.startDate = newStartDate
            newEventEntity.dateType = newDateType.rawValue
            newEventEntity.endDate = newEndDate
            newEventEntity.createdAt = Date()
            newEventEntity.ownership = .thisDevice(since: Date(), deviceName: DeviceName.current())
            newEventEntity.currency = originalEntity.currency
            newEventEntity.discountsData = try? JSONEncoder().encode(originalEntity.activeDiscounts)

            // 複製所有 Categories 和 Products（按 sortOrder 排序以保持順序）
            var productIdMap: [UUID: UUID] = [:]   // 舊商品 id → 新商品 id（套餐成員重對應用）

            let originalCategories = SoftDeleteOps.activeCategories(of: originalEntity)
            let sortedCategories = originalCategories.sorted { $0.sortOrder < $1.sortOrder }
            for originalCategory in sortedCategories {
                let newCategoryEntity = CDCategoryEntity(context: context)
                newCategoryEntity.id = UUID()
                newCategoryEntity.name = originalCategory.name
                newCategoryEntity.isDisabled = originalCategory.isDisabled
                newCategoryEntity.sortOrder = originalCategory.sortOrder
                newCategoryEntity.event = newEventEntity

                // 複製該 Category 下的所有 Products
                for originalProduct in SoftDeleteOps.activeProducts(of: originalCategory) {
                    let newProductEntity = CDProductEntity(context: context)
                    newProductEntity.id = UUID()
                    productIdMap[originalProduct.id] = newProductEntity.id
                    newProductEntity.eventId = newEventEntity.id
                    newProductEntity.name = originalProduct.name
                    newProductEntity.price = originalProduct.price
                    // 只帶入正庫存（超賣的負數不帶進新場次），與下面建立的進貨異動一致
                    newProductEntity.stock = max(originalProduct.stock, 0)
                    newProductEntity.categoryId = newCategoryEntity.id
                    newProductEntity.imageData = originalProduct.imageData
                    newProductEntity.isDisabled = originalProduct.isDisabled
                    newProductEntity.sortOrder = originalProduct.sortOrder
                    newProductEntity.category = newCategoryEntity

                    // 若有庫存，建立「進貨入庫」記錄
                    if originalProduct.stock > 0 {
                        let now = Date()
                        InventoryChangeRepository.insertChange(
                            InventoryChangeModel(
                                productId: newProductEntity.id,
                                change: Int(originalProduct.stock),
                                reason: .purchase,
                                customReason: nil,
                                timestamp: now,
                                eventId: newEventEntity.id
                            ),
                            event: newEventEntity, product: newProductEntity, at: now, in: context
                        )
                    }
                }
            }

            // 複製套餐與組合：成員換成新商品 id，照片帶到新套餐
            do {
                let originalBundles = originalEntity.activeBundles
                var newBundles: [BundleModel] = []
                for original in originalBundles {
                    guard let copy = original.remapped(productIdMap: productIdMap) else {
                        // duplicateEvent 會複製全部商品，正常不會發生
                        print("複製場次：套餐「\(original.name)」有成員不在商品對照表，已略過")
                        assertionFailure("bundle member missing from product id map")
                        continue
                    }
                    BundleImageStore.copy(from: original.id, to: copy.id)
                    newBundles.append(copy)
                }
                newEventEntity.bundlesData = try? JSONEncoder().encode(newBundles)
            }

            if saveContext() {
                fetchEvents()
                // 返回新建立的 EventModel
                return newEventEntity.toModel()
            } else {
                return nil
            }
        } catch {
            print("複製場次失敗:", error)
            return nil
        }
    }

    // MARK: - Validation Methods

    /// 驗證場次資料的合法性
    /// - Parameter model: 要驗證的場次模型
    /// - Returns: 驗證結果（成功或失敗及錯誤訊息）
    func validateEvent(_ model: EventModel) -> EventValidationResult {
        // 1. 驗證場次名稱
        let trimmedTitle = model.title.trimmingCharacters(in: .whitespaces)
        if trimmedTitle.isEmpty {
            return .failure("場次名稱不可為空")
        }

        // 2. 根據場次類型驗證日期
        switch model.dateType {
        case .single:
            // 單日場次：endDate 應該等於 startDate 或為 nil
            // 不需要特別驗證
            return .success

        case .multi:
            // 多日場次：必須有 endDate 且晚於 startDate
            guard let endDate = model.endDate else {
                return .failure("多日場次必須設定結束日期")
            }

            // 確保結束日期晚於開始日期
            let calendar = Calendar.current
            let startDay = calendar.startOfDay(for: model.startDate)
            let endDay = calendar.startOfDay(for: endDate)

            guard endDay > startDay else {
                return .failure("結束日期必須晚於開始日期")
            }

            // 檢查至少需要 2 天
            let daysDifference = calendar.dateComponents([.day], from: startDay, to: endDay).day ?? 0
            guard daysDifference >= 1 else {
                return .failure("多日場次至少需要 2 天")
            }

            return .success

        case .permanent:
            // 無限期場次：不可有 endDate
            guard model.endDate == nil else {
                return .failure("無限期場次不可設定結束日期")
            }

            return .success
        }
    }

    // MARK: - Helper Methods

    /// 建立該場次的交易索引（刪除守衛用）。查詢失敗回傳 nil，呼叫端保守處理。
    private func transactionIndex(forEventId eventId: UUID) -> TransactionIndex? {
        let request: NSFetchRequest<CDTransactionEntity> = CDTransactionEntity.fetchRequest()
        request.predicate = NSPredicate(format: "eventId == %@", eventId as CVarArg)
        do {
            return TransactionIndex(transactions: try context.fetch(request).map { $0.toModel() })
        } catch {
            print("🔴 建立交易索引失敗:", error)
            return nil
        }
    }

    // MARK: - Save Context
    @discardableResult
    private func saveContext() -> Bool {
        do {
            try context.save()
            print("✅ Event data saved to CoreData")
            return true
        } catch {
            print("Core Data save failed:", error)
            context.rollback()
            return false
        }
    }
}
