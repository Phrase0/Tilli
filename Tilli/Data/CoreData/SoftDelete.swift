//
//  SoftDelete.swift
//  Tilli
//
//  軟刪除的共用 predicate 與寫入操作。場次、類別、商品都只標 `deletedAt`，不從資料庫移除；
//  交易、作廢紀錄、庫存異動永遠不刪。
//

import CoreData

enum SoftDelete {

    /// 只取未刪除的資料
    static let notDeleted = NSPredicate(format: "deletedAt == nil")

    /// `predicate AND deletedAt == nil`
    static func and(_ predicate: NSPredicate) -> NSPredicate {
        NSCompoundPredicate(andPredicateWithSubpredicates: [predicate, notDeleted])
    }
}

/// 軟刪除的寫入操作：只改 context、**都不存檔**，由呼叫端（Repository）存檔。
/// 守衛（有交易）不在這裡，留在 Repository。
enum SoftDeleteOps {

    /// 場次、底下尚未刪除的類別與商品都標上 `deletedAt = now`（類別與商品另標 `deletedWithEvent = true`）。
    /// 先前已單獨刪除的類別、商品原樣不動。圖片、套餐照片、交易、異動、作廢紀錄都不動。
    /// 找不到場次回傳 false。
    @discardableResult
    static func deleteEvent(_ eventId: UUID, now: Date, in context: NSManagedObjectContext) -> Bool {
        let request: NSFetchRequest<CDEventEntity> = CDEventEntity.fetchRequest()
        request.predicate = NSPredicate(format: "id == %@", eventId as CVarArg)
        request.fetchLimit = 1
        guard let event = (try? context.fetch(request))?.first else { return false }
        // 已刪除的場次不重標，否則會重新起算 30 天
        guard event.deletedAt == nil else { return true }

        for category in activeCategories(of: event) {
            for product in activeProducts(of: category) {
                product.deletedAt = now
                product.deletedWithEvent = true
                product.touch(at: now)
            }
            category.deletedAt = now
            category.deletedWithEvent = true
            category.touch(at: now)
        }
        event.deletedAt = now
        event.touch(at: now)
        return true
    }

    /// 復原已刪除的場次（不存檔）。救回：
    /// 1. 跟場次同一次被刪（`deletedWithEvent`）的類別、商品
    /// 2. 這個場次裡有交易的已刪除商品、類別（判斷用 `TransactionIndex`），以及這些商品所屬的已刪除類別
    /// 被救回的項目 `deletedWithEvent = false`、`touch(at: now)`；`isDisabled` 不動；最後重算這些商品的庫存。
    /// 套餐、折扣不在此處理（它們從未被刪場次標記）。找不到場次、或場次沒被刪除回傳 false。
    @discardableResult
    static func restoreEvent(_ eventId: UUID, now: Date, in context: NSManagedObjectContext) -> Bool {
        let request: NSFetchRequest<CDEventEntity> = CDEventEntity.fetchRequest()
        request.predicate = NSPredicate(format: "id == %@", eventId as CVarArg)
        request.fetchLimit = 1
        // 永久刪除（`purgedAt`）的場次不能復原
        guard let event = (try? context.fetch(request))?.first, event.deletedAt != nil, event.purgedAt == nil else { return false }

        let transactionRequest: NSFetchRequest<CDTransactionEntity> = CDTransactionEntity.fetchRequest()
        transactionRequest.predicate = NSPredicate(format: "eventId == %@", eventId as CVarArg)
        guard let transactions = try? context.fetch(transactionRequest) else { return false }
        let index = TransactionIndex(transactions: transactions.map { $0.toModel() })

        func revive(_ entity: CDCategoryEntity) {
            guard entity.deletedAt != nil else { return }
            entity.deletedAt = nil
            entity.deletedWithEvent = false
            entity.touch(at: now)
        }

        var restoredProductIds = Set<UUID>()
        for category in event.categories as? Set<CDCategoryEntity> ?? [] {
            if category.deletedAt != nil, category.deletedWithEvent || index.hasTransaction(categoryId: category.id) {
                revive(category)
            }
            for product in category.products as? Set<CDProductEntity> ?? [] {
                guard product.deletedAt != nil,
                      product.deletedWithEvent || index.hasTransaction(productId: product.id) else { continue }
                product.deletedAt = nil
                product.deletedWithEvent = false
                product.touch(at: now)
                restoredProductIds.insert(product.id)
                revive(category)
            }
        }

        event.deletedAt = nil
        event.touch(at: now)
        StockRecalculator.recompute(productIds: restoredProductIds, in: context)
        return true
    }

    /// 類別與底下尚未刪除的商品標上 `deletedAt = now`（單獨刪除，`deletedWithEvent` 維持 false）。
    /// 商品圖片立刻清掉；庫存異動保留。
    static func deleteCategory(_ entity: CDCategoryEntity, now: Date) {
        for product in activeProducts(of: entity) {
            deleteProduct(product, now: now)
        }
        entity.deletedAt = now
        entity.touch(at: now)
    }

    /// 商品標上 `deletedAt = now`、清掉圖片；庫存異動保留。
    static func deleteProduct(_ entity: CDProductEntity, now: Date) {
        entity.deletedAt = now
        entity.imageData = nil
        entity.touch(at: now)
    }

    /// 刪商品／類別時連帶處理套餐與組合（規則見 `BundleDeletionImpact`），寫回 `bundlesData`：
    /// 一併刪除的標 `deletedAt = now`、`updatedAt = now`；修剪的組合寫新 `productIds`、`updatedAt = now`；
    /// 有變動時場次 `touch(at: now)`。回傳一併刪除的套餐／組合 id，呼叫端**存檔成功後**才刪照片檔。
    /// 編碼失敗回傳 nil，且不改動任何資料。
    static func applyBundleImpact(_ impact: BundleDeletionImpact, to event: CDEventEntity, now: Date) -> [UUID]? {
        guard !impact.isEmpty else { return [] }
        let active = impact.applied(to: event.activeBundles)
        let merged = EventJSONRecords.merged(stored: event.storedBundles, active: active, now: now)
        guard let data = try? JSONEncoder().encode(merged) else { return nil }
        event.bundlesData = data
        event.touch(at: now)
        return impact.deletedRecordIds
    }

    /// 場次內未刪除的商品 id（含已下架），`BundleDeletionImpact` 判斷組合剩下的候選用
    static func activeProductIds(of event: CDEventEntity) -> Set<UUID> {
        Set(activeCategories(of: event).flatMap { activeProducts(of: $0) }.map(\.id))
    }

    static func activeCategories(of event: CDEventEntity) -> [CDCategoryEntity] {
        (event.categories as? Set<CDCategoryEntity> ?? []).filter { $0.deletedAt == nil }
    }

    static func activeProducts(of category: CDCategoryEntity) -> [CDProductEntity] {
        (category.products as? Set<CDProductEntity> ?? []).filter { $0.deletedAt == nil }
    }
}
