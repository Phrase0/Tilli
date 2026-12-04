//
//  EventScopedFetch.swift
//  Tilli
//
//  依 id 欄位查場次底下的類別與商品（唯一一份）。CoreData 沒有關聯：
//  類別記 `eventId`，商品記 `eventId`、`categoryId`，庫存異動記 `eventId`、`productId`，交易與作廢記 `eventId`。
//

import CoreData

extension NSManagedObjectContext {

    /// 場次的類別，依 `sortOrder` 排序；`includeDeleted` 為 false 時排除已軟刪除的。查詢失敗回傳空陣列。
    func fetchCategories(forEventId eventId: UUID, includeDeleted: Bool = false) -> [CDCategoryEntity] {
        let request: NSFetchRequest<CDCategoryEntity> = CDCategoryEntity.fetchRequest()
        let byEvent = NSPredicate(format: "eventId == %@", eventId as CVarArg)
        request.predicate = includeDeleted ? byEvent : SoftDelete.and(byEvent)
        request.sortDescriptors = [NSSortDescriptor(key: "sortOrder", ascending: true)]
        return fetchOrLog(request, "categories for event")
    }

    /// 場次的商品；`includeDeleted` 為 false 時排除已軟刪除的。查詢失敗回傳空陣列。
    func fetchProductEntities(forEventId eventId: UUID, includeDeleted: Bool = false) -> [CDProductEntity] {
        let request: NSFetchRequest<CDProductEntity> = CDProductEntity.fetchRequest()
        let byEvent = NSPredicate(format: "eventId == %@", eventId as CVarArg)
        request.predicate = includeDeleted ? byEvent : SoftDelete.and(byEvent)
        return fetchOrLog(request, "products for event")
    }

    /// 類別的商品；`includeDeleted` 為 false 時排除已軟刪除的。查詢失敗回傳空陣列。
    func fetchProductEntities(forCategoryId categoryId: UUID, includeDeleted: Bool = false) -> [CDProductEntity] {
        let request: NSFetchRequest<CDProductEntity> = CDProductEntity.fetchRequest()
        let byCategory = NSPredicate(format: "categoryId == %@", categoryId as CVarArg)
        request.predicate = includeDeleted ? byCategory : SoftDelete.and(byCategory)
        return fetchOrLog(request, "products for category")
    }

    private func fetchOrLog<T>(_ request: NSFetchRequest<T>, _ label: String) -> [T] {
        do {
            return try fetch(request)
        } catch {
            print("Fetch \(label) failed:", error)
            return []
        }
    }
}
