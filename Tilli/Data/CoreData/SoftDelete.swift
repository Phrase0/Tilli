//
//  SoftDelete.swift
//  Tilli
//
//  軟刪除的共用 predicate 與寫入操作。場次、類別、商品、套餐都只標 `deletedAt`，不從資料庫移除；
//  交易、作廢紀錄、庫存異動不刪。永久刪除（硬刪除場次與底下所有資料）見 `EventPurge`。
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

    /// 場次、同 `eventId` 尚未刪除的類別、商品與套餐都標上 `deletedAt = now`（另標 `deletedWithEvent = true`）。
    /// 先前已單獨刪除的類別、商品、套餐原樣不動。圖片、套餐照片、交易、異動、作廢紀錄都不動。
    /// 找不到場次回傳 false。
    @discardableResult
    static func deleteEvent(_ eventId: UUID, now: Date, in context: NSManagedObjectContext) -> Bool {
        let request: NSFetchRequest<CDEventEntity> = CDEventEntity.fetchRequest()
        request.predicate = NSPredicate(format: "id == %@", eventId as CVarArg)
        request.fetchLimit = 1
        guard let event = (try? context.fetch(request))?.first else { return false }
        // 已刪除的場次不重標，否則會重新起算 30 天
        guard event.deletedAt == nil else { return true }

        // 查詢失敗就整個不刪（不當成「沒有類別、商品、套餐」只標場次）
        guard let products = try? context.fetchProductEntities(forEventId: eventId),
              let categories = try? context.fetchCategories(forEventId: eventId),
              let bundles = try? context.fetchBundleEntities(forEventId: eventId) else { return false }
        for bundle in bundles {
            bundle.deletedAt = now
            bundle.deletedWithEvent = true
        }
        for product in products {
            product.deletedAt = now
            product.deletedWithEvent = true
        }
        for category in categories {
            category.deletedAt = now
            category.deletedWithEvent = true
        }
        event.deletedAt = now
        return true
    }

    /// 復原已刪除的場次（不存檔）。只救回跟場次同一次被刪（`deletedWithEvent`）的類別、商品、套餐；
    /// 刪場次之前就單獨刪掉的，不論有沒有交易都維持刪除（刪除一律是擁有者自己的決定）。
    /// 被救回的項目 `deletedWithEvent = false`；`isDisabled` 不動；最後重算這些商品的庫存。
    /// 折扣不在此處理（存在場次上，從未被刪場次標記）。找不到場次、或場次沒被刪除回傳 false。
    @discardableResult
    static func restoreEvent(_ eventId: UUID, in context: NSManagedObjectContext) -> Bool {
        let request: NSFetchRequest<CDEventEntity> = CDEventEntity.fetchRequest()
        request.predicate = NSPredicate(format: "id == %@", eventId as CVarArg)
        request.fetchLimit = 1
        // 永久刪除的場次已不在資料庫（`EventPurge`），找不到就不能復原
        guard let event = (try? context.fetch(request))?.first, event.deletedAt != nil else { return false }

        // 查詢失敗就不復原（不當成「沒有類別、商品、套餐」只救回場次）
        guard let categories = try? context.fetchCategories(forEventId: eventId, includeDeleted: true),
              let products = try? context.fetchProductEntities(forEventId: eventId, includeDeleted: true),
              let bundles = try? context.fetchBundleEntities(forEventId: eventId, includeDeleted: true) else { return false }
        var restoredProductIds = Set<UUID>()
        for category in categories
        where category.deletedAt != nil && category.deletedWithEvent {
            category.deletedAt = nil
            category.deletedWithEvent = false
        }
        for product in products
        where product.deletedAt != nil && product.deletedWithEvent {
            product.deletedAt = nil
            product.deletedWithEvent = false
            restoredProductIds.insert(product.id)
        }
        for bundle in bundles
        where bundle.deletedAt != nil && bundle.deletedWithEvent {
            bundle.deletedAt = nil
            bundle.deletedWithEvent = false
        }

        event.deletedAt = nil
        StockRecalculator.recompute(productIds: restoredProductIds, in: context)
        return true
    }

    /// 類別與底下尚未刪除的商品標上 `deletedAt = now`（單獨刪除，`deletedWithEvent` 維持 false）。
    /// 商品圖片立刻清掉；庫存異動保留。商品查詢失敗時 throw，什麼都不改。
    static func deleteCategory(_ entity: CDCategoryEntity, now: Date, in context: NSManagedObjectContext) throws {
        for product in try context.fetchProductEntities(forCategoryId: entity.id) {
            deleteProduct(product, now: now)
        }
        entity.deletedAt = now
    }

    /// 商品標上 `deletedAt = now`、清掉圖片；庫存異動保留。
    static func deleteProduct(_ entity: CDProductEntity, now: Date) {
        entity.deletedAt = now
        entity.imageData = nil
    }

    /// 刪商品／類別時連帶處理套餐與組合（規則見 `BundleDeletionImpact`）：
    /// 一併刪除的套餐／組合標 `deletedAt = now`、清掉照片（單獨刪除，`deletedWithEvent` 維持 false）；
    /// 修剪的組合寫新 `productIds`。查詢或編碼失敗回傳 false，且不改動任何資料。
    static func applyBundleImpact(_ impact: BundleDeletionImpact, now: Date, in context: NSManagedObjectContext) -> Bool {
        guard !impact.isEmpty else { return true }
        let ids = impact.deletedRecordIds + impact.trimmedCombos.map(\.id)
        let request: NSFetchRequest<CDBundleEntity> = CDBundleEntity.fetchRequest()
        request.predicate = SoftDelete.and(NSPredicate(format: "id IN %@", ids))
        guard let entities = try? context.fetch(request) else { return false }
        let byId = Dictionary(entities.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

        var trimmedData: [UUID: Data] = [:]
        for combo in impact.trimmedCombos {
            guard let data = JSONFieldCodec.encode(combo.productIds, field: "bundle.productIdsData") else { return false }
            trimmedData[combo.id] = data
        }
        for (id, data) in trimmedData {
            byId[id]?.productIdsData = data
        }
        for id in impact.deletedRecordIds {
            guard let entity = byId[id] else { continue }
            entity.deletedAt = now
            entity.imageData = nil
        }
        return true
    }

    /// 場次內未刪除的商品 id（含已下架），`BundleDeletionImpact` 判斷組合剩下的候選用
    static func activeProductIds(forEventId eventId: UUID, in context: NSManagedObjectContext) throws -> Set<UUID> {
        Set(try context.fetchProductEntities(forEventId: eventId).map(\.id))
    }
}
