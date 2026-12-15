//
//  EventScopedFetch.swift
//  Tilli
//
//  依 id 欄位查場次底下的類別、商品與套餐（唯一一份）。CoreData 沒有關聯：
//  類別記 `eventId`，商品記 `eventId`、`categoryId`，套餐記 `eventId`，庫存異動記 `eventId`、`productId`，交易與作廢記 `eventId`。
//

import CoreData
import os

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Tilli", category: "EventScopedFetch")

extension NSManagedObjectContext {

    /// 場次的類別，依 `sortOrder` 排序；`includeDeleted` 為 false 時排除已軟刪除的。
    /// 查詢失敗記錄後 throw：守衛與刪除不可把失敗當成「沒有資料」繼續做。
    func fetchCategories(forEventId eventId: UUID, includeDeleted: Bool = false) throws -> [CDCategoryEntity] {
        let request: NSFetchRequest<CDCategoryEntity> = CDCategoryEntity.fetchRequest()
        let byEvent = NSPredicate(format: "eventId == %@", eventId as CVarArg)
        request.predicate = includeDeleted ? byEvent : SoftDelete.and(byEvent)
        request.sortDescriptors = [NSSortDescriptor(key: "sortOrder", ascending: true)]
        return try fetchOrLog(request, "categories for event")
    }

    /// 場次的商品；`includeDeleted` 為 false 時排除已軟刪除的。查詢失敗記錄後 throw。
    func fetchProductEntities(forEventId eventId: UUID, includeDeleted: Bool = false) throws -> [CDProductEntity] {
        let request: NSFetchRequest<CDProductEntity> = CDProductEntity.fetchRequest()
        let byEvent = NSPredicate(format: "eventId == %@", eventId as CVarArg)
        request.predicate = includeDeleted ? byEvent : SoftDelete.and(byEvent)
        return try fetchOrLog(request, "products for event")
    }

    /// 類別的商品（依 `categoryId`，即使用者在編輯頁看到的類別）；`includeDeleted` 為 false 時排除已軟刪除的。查詢失敗記錄後 throw。
    func fetchProductEntities(forCategoryId categoryId: UUID, includeDeleted: Bool = false) throws -> [CDProductEntity] {
        let request: NSFetchRequest<CDProductEntity> = CDProductEntity.fetchRequest()
        let byCategory = NSPredicate(format: "categoryId == %@", categoryId as CVarArg)
        request.predicate = includeDeleted ? byCategory : SoftDelete.and(byCategory)
        return try fetchOrLog(request, "products for category")
    }

    /// 場次的套餐／組合（依 `eventId`），依 `sortOrder` 排序；`includeDeleted` 為 false 時排除已軟刪除的。查詢失敗記錄後 throw。
    func fetchBundleEntities(forEventId eventId: UUID, includeDeleted: Bool = false) throws -> [CDBundleEntity] {
        let request: NSFetchRequest<CDBundleEntity> = CDBundleEntity.fetchRequest()
        let byEvent = NSPredicate(format: "eventId == %@", eventId as CVarArg)
        request.predicate = includeDeleted ? byEvent : SoftDelete.and(byEvent)
        request.sortDescriptors = [NSSortDescriptor(key: "sortOrder", ascending: true)]
        return try fetchOrLog(request, "bundles for event")
    }

    private func fetchOrLog<T>(_ request: NSFetchRequest<T>, _ label: String) throws -> [T] {
        do {
            return try fetch(request)
        } catch {
            logger.error("fetch failed: \(label, privacy: .public) error=\(String(describing: error), privacy: .public)")
            throw error
        }
    }
}
