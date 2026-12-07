//
//  EventDuplicator.swift
//  Tilli
//
//  複製場次：場次設定、類別、商品（正庫存與對應的進貨異動）、套餐與組合，一次存檔。不複製交易。
//

import CoreData
import os

final class EventDuplicator: ObservableObject {
    private let context: NSManagedObjectContext
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Tilli", category: "EventDuplicator")

    init(container: NSPersistentContainer = PersistenceController.shared.container) {
        self.context = container.viewContext
    }

    /// 複製場次（包含所有未刪除的類別、商品與套餐，但不包含交易記錄）。
    /// 名稱空白、日期不合 `EventDateRules`（新場次沒有交易）、找不到場次、查詢或存檔失敗回傳 nil，什麼都不留。
    /// 呼叫端自己重新讀場次列表。
    func duplicate(
        originalEventId: UUID,
        newTitle: String,
        newStartDate: Date,
        newEndDate: Date?,
        newDateType: EventDateType
    ) -> EventModel? {
        guard !newTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            logger.error("duplicate rejected: empty title")
            return nil
        }
        let draft = EventModel(
            title: newTitle, startDate: newStartDate, endDate: newEndDate,
            dateType: newDateType, createdAt: Date()
        )
        if let violation = EventDateRules.validate(draft, transactionRange: nil) {
            logger.error("duplicate rejected: \(String(describing: violation), privacy: .public)")
            return nil
        }

        let request: NSFetchRequest<CDEventEntity> = CDEventEntity.fetchRequest()
        request.predicate = SoftDelete.and(NSPredicate(format: "id == %@", originalEventId as CVarArg))

        do {
            guard let originalEntity = try context.fetch(request).first else {
                logger.error("duplicate: event not found")
                return nil
            }

            // 創建新的 Event 實體（套餐在商品建好後另外建立）
            let newEventEntity = CDEventEntity.make(from: EventModel(
                title: newTitle,
                startDate: newStartDate,
                endDate: newEndDate,
                dateType: newDateType,
                createdAt: Date(),
                currency: originalEntity.currency,
                discounts: originalEntity.discounts
            ), in: context)
            newEventEntity.ownership = .thisDevice(since: Date(), deviceName: DeviceName.current())

            // 複製所有 Categories 和 Products（按 sortOrder 排序以保持順序）
            var productIdMap: [UUID: UUID] = [:]   // 舊商品 id → 新商品 id（套餐成員重對應用）

            for originalCategory in try context.fetchCategories(forEventId: originalEntity.id) {
                var categoryModel = originalCategory.toModel()
                categoryModel.id = UUID()
                categoryModel.eventId = newEventEntity.id
                let newCategoryEntity = CDCategoryEntity.make(from: categoryModel, in: context)

                // 複製該 Category 下的所有 Products
                for originalProduct in try context.fetchProductEntities(forCategoryId: originalCategory.id) {
                    var productModel = originalProduct.toModel()
                    productModel.id = UUID()
                    productModel.eventId = newEventEntity.id
                    productModel.categoryId = newCategoryEntity.id
                    productModel.createdAt = Date()
                    // 只帶入正庫存（超賣的負數不帶進新場次），與下面建立的進貨異動一致
                    productModel.stock = max(productModel.stock, 0)
                    let newProductEntity = CDProductEntity.make(from: productModel, in: context)
                    productIdMap[originalProduct.id] = newProductEntity.id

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
                            eventId: newEventEntity.id, at: now, in: context
                        )
                    }
                }
            }

            // 複製未刪除的套餐與組合：換新 id、成員換成新商品 id，照片一起帶過去
            for original in try context.fetchBundleEntities(forEventId: originalEntity.id) {
                guard let copy = original.toModel().remapped(productIdMap: productIdMap) else {
                    // 會複製全部商品，正常不會發生
                    logger.error("duplicate: bundle member missing from product id map, bundle skipped: \(original.id, privacy: .public)")
                    assertionFailure("bundle member missing from product id map")
                    continue
                }
                _ = CDBundleEntity.make(from: copy, eventId: newEventEntity.id, in: context)
            }

            guard context.saveOrRollback("EventDuplicator.duplicate") else { return nil }
            return newEventEntity.toModel()
        } catch {
            logger.error("duplicate failed: \(String(describing: error), privacy: .public)")
            context.rollback()
            return nil
        }
    }
}
