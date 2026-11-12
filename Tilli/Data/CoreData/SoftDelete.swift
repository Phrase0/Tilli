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
/// 守衛（有交易、被套餐引用）不在這裡，留在 Repository。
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

    static func activeCategories(of event: CDEventEntity) -> [CDCategoryEntity] {
        (event.categories as? Set<CDCategoryEntity> ?? []).filter { $0.deletedAt == nil }
    }

    static func activeProducts(of category: CDCategoryEntity) -> [CDProductEntity] {
        (category.products as? Set<CDProductEntity> ?? []).filter { $0.deletedAt == nil }
    }
}
