//
//  EventRepository.swift
//  Tilli
//
//  Created by Peiyun on 2025/7/27.
//

import CoreData
import Combine
import os

class EventRepository: ObservableObject {
    private let container: NSPersistentContainer
    private let context: NSManagedObjectContext
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Tilli", category: "EventRepository")

    @Published var events: [EventModel] = []

    init(container: NSPersistentContainer = PersistenceController.shared.container) {
        self.container = container
        self.context = container.viewContext
        fetchEvents()
    }

    // MARK: - Event CRUD Operations
    
    /// 取得所有未刪除的 Event（類別另外用 `fetchCategories(forEventId:)` 取）
    func fetchEvents() {
        let request: NSFetchRequest<CDEventEntity> = CDEventEntity.fetchRequest()
        request.predicate = SoftDelete.notDeleted
        request.sortDescriptors = [NSSortDescriptor(key: "createdAt", ascending: false)]

        do {
            let result = try context.fetch(request)
            let newEvents = result.map { $0.toModel() }
            self.events = newEvents
        } catch {
            logger.error("fetch events failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// 根據 ID 取得特定 Event
    func fetchEvent(by id: UUID) -> EventModel? {
        let request: NSFetchRequest<CDEventEntity> = CDEventEntity.fetchRequest()
        request.predicate = SoftDelete.and(NSPredicate(format: "id == %@", id as CVarArg))

        do {
            if let entity = try context.fetch(request).first {
                return entity.toModel()
            }
        } catch {
            logger.error("fetch event by id failed: \(String(describing: error), privacy: .public)")
        }
        return nil
    }

    /// 場次的類別，依 `sortOrder` 排序；預設排除已刪除的
    func fetchCategories(forEventId eventId: UUID, includeDeleted: Bool = false) -> [CategoryModel] {
        // 讀取顯示用：查詢失敗（已記錄）時回傳空陣列
        ((try? context.fetchCategories(forEventId: eventId, includeDeleted: includeDeleted)) ?? []).map { $0.toModel() }
    }

    /// 新增 Event 與它的類別（類別的 `eventId` 一律設成這個場次）。驗證不過或存檔失敗回傳 false（不留）
    func addEvent(_ model: EventModel, categories: [CategoryModel] = []) -> Bool {
        guard isWritable(model, operation: "addEvent") else { return false }

        let entity = CDEventEntity.make(from: model, in: context)
        entity.ownership = .thisDevice(since: Date(), deviceName: DeviceName.current())

        for categoryModel in categories {
            let categoryEntity = CDCategoryEntity.make(from: categoryModel, in: context)
            categoryEntity.eventId = entity.id
        }

        guard context.saveOrRollback("EventRepository.addEvent") else { return false }
        fetchEvents()
        return true
    }

    /// 更新 Event 與它的類別：`categories` 是編輯後的完整類別清單（不在清單內的類別會被刪除）。
    /// 驗證不過、找不到場次、不是擁有者、查詢或存檔失敗回傳 false，整次修改撤回。
    func updateEvent(_ model: EventModel, categories: [CategoryModel], now: Date = Date()) -> Bool {
        guard isWritable(model, operation: "updateEvent") else { return false }

        let request: NSFetchRequest<CDEventEntity> = CDEventEntity.fetchRequest()
        request.predicate = SoftDelete.and(NSPredicate(format: "id == %@", model.id as CVarArg))

        do {
            guard let entity = try context.fetch(request).first else {
                logger.error("updateEvent: event not found")
                return false
            }
            // 不是擁有者不能改場次設定：只拒絕
            guard entity.ownership.isOwnedByThisDevice else {
                logger.error("updateEvent: not owner, rejected")
                return false
            }

            // 更新 Event 基本屬性（套餐不在場次上，見 `BundleRepository`）
            entity.update(from: model)

            // 處理 Categories 的變更（移除類別會連帶處理套餐／組合）；查詢失敗整次不存
            try updateCategoriesForEvent(entity: entity, newCategories: categories, now: now)

            guard context.saveOrRollback("EventRepository.updateEvent") else { return false }
            fetchEvents()
            return true
        } catch {
            logger.error("updateEvent failed: \(String(describing: error), privacy: .public)")
            context.rollback()
            return false
        }
    }
    
    /// 更新 Event 的 Categories（不存檔）。
    /// 類別、商品或套餐查詢失敗時 throw（呼叫端撤回整次修改），不把失敗當成「沒有商品」放行刪除。
    private func updateCategoriesForEvent(entity: CDEventEntity, newCategories: [CategoryModel], now: Date) throws {
        let existingCategories = Set(try context.fetchCategories(forEventId: entity.id))
        let existingCategoryIds = Set(existingCategories.map { $0.id })
        // 已刪除的類別 id 也算「存在」：過期的類別清單帶著它時不可再建一個同 id 的類別
        let allCategoryIds = Set(try context.fetchCategories(forEventId: entity.id, includeDeleted: true).map { $0.id })
        let newCategoryIds = Set(newCategories.map { $0.id })

        // 找出需要刪除的 categories
        let categoriesToDelete = existingCategories.filter { !newCategoryIds.contains($0.id) }

        // 找出需要新增的 categories
        let categoriesToAdd = newCategories.filter { !allCategoryIds.contains($0.id) }

        // 找出需要更新的 categories
        let categoriesToUpdate = newCategories.filter { existingCategoryIds.contains($0.id) }

        // 刪除不再需要的 categories：類別底下還在的商品（含已下架）有一個賣過就不刪；
        // 已刪除商品的交易不擋。判斷用 `TransactionIndex.hasTransaction(anyOf:)`，
        // 與 `AddEventViewModel.canDeleteCategory` 同一份答案。
        //
        // 守衛（repository 是最後一道防線）**只拒絕、不偷偷做別的事**：
        // 擋下的類別原封不動留著，UI 重載後會看到它還在。
        //
        // 刪除類別會一併刪除（軟刪除）底下商品；這些商品被套餐／組合使用時，同一次存檔連帶處理
        // （規則見 `BundleDeletionImpact`，設定頁的確認視窗已先列出同一份影響）。
        let index = context.transactionIndex(forEventId: entity.id)
        let removable = try categoriesToDelete.filter { categoryEntity in
            let productIds = try context.fetchProductEntities(forCategoryId: categoryEntity.id).map(\.id)
            guard let index, !index.hasTransaction(anyOf: productIds) else {
                logger.notice("category with sold products (or index unavailable) kept: \(categoryEntity.id, privacy: .public)")
                return false
            }
            return true
        }
        if !removable.isEmpty {
            let productIds = Set(try removable.flatMap { try context.fetchProductEntities(forCategoryId: $0.id) }.map(\.id))
            let impact = BundleDeletionImpact.impact(
                ofDeleting: productIds,
                bundles: try context.fetchBundleEntities(forEventId: entity.id).map { $0.toModel() },
                activeProductIds: try SoftDeleteOps.activeProductIds(forEventId: entity.id, in: context)
            )
            if SoftDeleteOps.applyBundleImpact(impact, now: now, in: context) {
                for categoryEntity in removable {
                    try SoftDeleteOps.deleteCategory(categoryEntity, now: now, in: context)
                }
            } else {
                logger.error("bundle impact failed, categories kept")
            }
        }

        // 新增新的 categories
        for categoryModel in categoriesToAdd {
            let categoryEntity = CDCategoryEntity.make(from: categoryModel, in: context)
            categoryEntity.eventId = entity.id
        }

        // 更新現有的 categories
        for categoryModel in categoriesToUpdate {
            if let categoryEntity = existingCategories.first(where: { $0.id == categoryModel.id }) {
                categoryEntity.update(from: categoryModel)
            }
        }
    }

    /// 刪除 Event（軟刪除）
    ///
    /// 場次、底下尚未刪除的類別、商品與套餐標上 `deletedAt`（另標 `deletedWithEvent`）。
    /// 交易、作廢紀錄、庫存異動、商品圖片與套餐照片都保留（照片由啟動時的清理依 30 天規則清掉）。
    /// 找不到場次、查詢或存檔失敗回傳 false，什麼都不改。
    func deleteEvent(_ eventId: UUID, now: Date = Date()) -> Bool {
        guard SoftDeleteOps.deleteEvent(eventId, now: now, in: context) else { return false }
        guard context.saveOrRollback("EventRepository.deleteEvent") else { return false }
        fetchEvents()
        return true
    }

    /// 一次刪除多個場次（批次刪除），同一次存檔；每個場次的規則同 `deleteEvent`。
    /// 任何一個刪不了（找不到、查詢失敗）或存檔失敗，就全部撤回並回傳 false。
    func deleteEvents(_ eventIds: [UUID], now: Date = Date()) -> Bool {
        for id in eventIds {
            guard SoftDeleteOps.deleteEvent(id, now: now, in: context) else {
                context.rollback()
                return false
            }
        }
        guard context.saveOrRollback("EventRepository.deleteEvents") else { return false }
        fetchEvents()
        return true
    }

    // MARK: - 最近刪除（會員功能，目前還沒有權限檢查）

    /// 刪除未滿 30 天的場次，刪除時間新到舊
    func fetchRecentlyDeletedEvents(now: Date = Date()) -> [EventModel] {
        let request: NSFetchRequest<CDEventEntity> = CDEventEntity.fetchRequest()
        request.predicate = NSPredicate(format: "deletedAt != nil")
        let entities = (try? context.fetch(request)) ?? []
        return entities
            .filter { RecentlyDeleted.isRestorable(deletedAt: $0.deletedAt ?? now, now: now) }
            .sorted { ($0.deletedAt ?? .distantPast) > ($1.deletedAt ?? .distantPast) }
            .map { $0.toModel() }
    }

    /// 復原已刪除的場次（規則見 `SoftDeleteOps.restoreEvent`）。存檔失敗回傳 false 並撤回。
    func restoreEvent(_ eventId: UUID) -> Bool {
        guard SoftDeleteOps.restoreEvent(eventId, in: context) else { return false }
        guard context.saveOrRollback("EventRepository.restoreEvent") else { return false }
        fetchEvents()
        return true
    }

    /// 一次復原多個場次（「最近刪除」的全部復原／復原勾選的），同一次存檔。
    /// 任何一個不能復原（找不到、未刪除、已永久刪除）就全部撤回並回傳 false。
    func restoreEvents(_ eventIds: [UUID]) -> Bool {
        for id in eventIds {
            guard SoftDeleteOps.restoreEvent(id, in: context) else {
                context.rollback()
                return false
            }
        }
        guard context.saveOrRollback("EventRepository.restoreEvents") else { return false }
        fetchEvents()
        return true
    }

    /// 在「最近刪除」永久刪除場次：硬刪除場次與底下所有資料，只留刪除紀錄（`EventPurge`），同一次存檔。
    /// 在背景執行（資料多時不卡畫面），完成後畫面用的 context 自動合併。
    /// 只處理已刪除的場次；其他 id 略過。查詢或存檔失敗回傳 false 並撤回。
    func permanentlyDeleteEvents(_ eventIds: [UUID], now: Date = Date(), defaults: UserDefaults = .standard) async -> Bool {
        guard !eventIds.isEmpty else { return true }
        return await purgeInBackground(now: now, defaults: defaults, operation: "EventRepository.permanentlyDeleteEvents") { context in
            let request: NSFetchRequest<CDEventEntity> = CDEventEntity.fetchRequest()
            request.predicate = NSPredicate(format: "id IN %@ AND deletedAt != nil", eventIds)
            return try context.fetch(request).map(\.id)
        }
    }

    /// 刪除滿 30 天的場次：永久刪除（同手動永久刪除，在背景執行）。啟動時執行，可重複執行。
    /// 查詢或存檔失敗時全部撤回並回傳 false；沒有要刪的回傳 true。
    @discardableResult
    func purgeExpiredDeletedEvents(now: Date = Date(), defaults: UserDefaults = .standard) async -> Bool {
        await purgeInBackground(now: now, defaults: defaults, operation: "EventRepository.purgeExpiredDeletedEvents") { context in
            let request: NSFetchRequest<CDEventEntity> = CDEventEntity.fetchRequest()
            request.predicate = NSPredicate(format: "deletedAt != nil")
            return try context.fetch(request)
                .filter { RecentlyDeleted.isExpired(deletedAt: $0.deletedAt ?? now, now: now) }
                .map(\.id)
        }
    }

    /// 在背景 context 找出要刪的場次、硬刪除、一次存檔；成功後清 UserDefaults 的場次紀錄。
    /// 場次列表不用重新載入：它本來就不含已刪除的場次。
    private func purgeInBackground(now: Date, defaults: UserDefaults, operation: String,
                                   select: @escaping (NSManagedObjectContext) throws -> [UUID]) async -> Bool {
        let context = container.newBackgroundContext()
        let logger = logger
        let purged: [UUID]? = await context.perform {
            do {
                let ids = try select(context)
                guard !ids.isEmpty else { return [] }
                for id in ids { try EventPurge.purge(id, at: now, in: context) }
                return context.saveOrRollback(operation) ? ids : nil
            } catch {
                context.rollback()
                logger.error("\(operation, privacy: .public) failed: \(String(describing: error), privacy: .public)")
                return nil
            }
        }
        guard let purged else { return false }
        EventPurge.clearLocalRecords(purged, defaults: defaults)
        return true
    }

    // MARK: - 寫入守衛

    /// 場次能不能寫入：名稱不可空白，日期符合 `EventDateRules`（不檢查交易範圍，那由場次設定頁負責）。只拒絕、不修改
    private func isWritable(_ model: EventModel, operation: String) -> Bool {
        if model.title.trimmingCharacters(in: .whitespaces).isEmpty {
            logger.error("\(operation, privacy: .public) rejected: empty title")
            return false
        }
        if let violation = EventDateRules.validate(model, transactionRange: nil) {
            logger.error("\(operation, privacy: .public) rejected: \(String(describing: violation), privacy: .public)")
            return false
        }
        return true
    }
}
