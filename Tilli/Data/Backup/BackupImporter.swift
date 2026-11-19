//
//  BackupImporter.swift
//  Tilli
//
//  把備份快照／合併結果寫進 CoreData（備份匯入的唯一實作）。
//  - `overwrite`：整個 App 覆蓋，清空所有 entity 與 BundleImages/ 後寫入快照（含 tombstone）
//  - `overwriteEvent`：單一場次覆蓋，只取代同 id 的場次（含已刪除的）與底下的資料；收款碼依 id 新增（排在這台的後面）
//    或取較新者、不刪；個人資料與其他場次不動
//  - `applyMerge`：寫入 `BackupMerger.resolve` 的結果，刪除、復原走 SoftDeleteOps（刪商品／類別連帶處理套餐），
//    庫存走 StockRecalculator
//  三者都是「全部寫進 context → 一次 save()」；任何錯誤 rollback 並 throw `BackupError.writeFailed`。
//  套餐照片檔、UserDefaults 的紀錄（含給自動備份看的「資料變更時間」）、`localDataDidChange`
//  都在存檔成功後才處理。
//  呼叫前 context 不應有未存的變更（失敗時會一起被 rollback，成功時會一起存檔）。
//

import Foundation
import CoreData

extension Notification.Name {
    /// 匯入（覆蓋或合併）存檔成功後發送；`EventDataSource`、場次列表收到就重新載入
    static let localDataDidChange = Notification.Name("localDataDidChange")
}

/// 合併後賣超過庫存的商品（`count` = 超賣件數，正數）
struct OversoldItem: Equatable {
    let eventName: String
    let productName: String
    let count: Int
}

/// 合併的結果畫面要提示的內容
struct MergeReport: Equatable {
    let oversold: [OversoldItem]
    let priceMismatches: [PriceMismatch]
}

enum BackupImporter {

    // MARK: - 覆蓋（整個 App）

    static func overwrite(with s: BackupSnapshot, context: NSManagedObjectContext,
                          now: Date = Date(), defaults: UserDefaults = .standard) throws {
        try commit(context) {
            for name in allEntityNames {
                let request = NSFetchRequest<NSManagedObject>(entityName: name)
                request.includesPropertyValues = false
                for object in try context.fetch(request) { context.delete(object) }
            }
            let writer = try Writer(context: context, loadExisting: false)
            try writer.write(s)
            if let profile = s.profile {
                CDUserProfileEntity(context: context).update(from: profile)
            }
        }

        let keep = Set(s.bundleImages.keys)
        for id in BundleImageStore.storedBundleIds() where !keep.contains(id) {
            BundleImageStore.delete(for: id)
        }
        writeBundleImages(s.bundleImages)
        AutoBackupScheduler.recordLocalDataChange(at: now, defaults: defaults)
        postDidChange()
    }

    // MARK: - 覆蓋（單一場次）

    /// 檔案裡沒有 `eventId` 這個場次 → throw `BackupError.eventNotInFile`，什麼都不寫。
    /// 檔案裡的收款碼：這台沒有的新增；同 id 的以 updatedAt 較新者為準（毫秒），這台已刪除的不會被救回；
    /// 這台的收款碼不刪。
    static func overwriteEvent(with s: BackupSnapshot, eventId: UUID, incomingQRCodeIds: [UUID],
                               context: NSManagedObjectContext, now: Date,
                               defaults: UserDefaults = .standard) throws {
        guard let record = s.events.first(where: { $0.id == eventId }) else {
            throw BackupError.eventNotInFile
        }
        let scoped = BackupSnapshot(
            manifest: s.manifest,
            events: [record],
            categories: s.categories.filter { $0.eventId == eventId },
            products: s.products.filter { $0.eventId == eventId },
            transactions: s.transactions.filter { $0.eventId == eventId },
            voids: s.voids.filter { $0.eventId == eventId },
            inventoryChanges: s.inventoryChanges.filter { $0.eventId == eventId })
        var oldBundleIds: [UUID] = []

        try commit(context) {
            let single = NSPredicate(format: "id == %@", eventId as CVarArg)
            let byEventId = NSPredicate(format: "eventId == %@", eventId as CVarArg)
            let byEventIdOrRelation = NSPredicate(format: "eventId == %@ OR event.id == %@",
                                                  eventId as CVarArg, eventId as CVarArg)
            let events = try fetch(CDEventEntity.self, single, context)
            oldBundleIds = events.flatMap { $0.storedBundles.map(\.id) }
            let doomed: [NSManagedObject] = events
                + (try fetch(CDCategoryEntity.self, byEventIdOrRelation, context))
                + (try fetch(CDProductEntity.self, byEventId, context))
                + (try fetch(CDTransactionEntity.self, byEventId, context))
                + (try fetch(CDTransactionVoidEntity.self, byEventId, context))
                + (try fetch(CDInventoryChangeEntity.self, byEventIdOrRelation, context))
            for object in doomed { context.delete(object) }

            let writer = try Writer(context: context, loadExisting: true)
            try writer.write(scoped)
            let newQRCodes = BackupMerger.appendingNewQRCodes(
                s.qrCodes.filter { writer.qrCodes[$0.id] == nil },
                after: writer.qrCodes.values.map { Int($0.sortOrder) })
            let placed = Dictionary(newQRCodes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for model in s.qrCodes { writer.upsertKeepingNewer(placed[model.id] ?? model) }
            StockRecalculator.recompute(productIds: Set(scoped.products.map(\.id)), in: context)
        }

        for id in oldBundleIds where s.bundleImages[id] == nil {
            BundleImageStore.delete(for: id)
        }
        writeBundleImages(s.bundleImages.filter { id, _ in record.bundles.contains { $0.id == id } })
        markEventImported(eventId, incomingQRCodeIds: incomingQRCodeIds, now: now, defaults: defaults)
        AutoBackupScheduler.recordLocalDataChange(at: now, defaults: defaults)
        postDidChange()
    }

    /// 單一場次覆蓋的確認視窗：這台這個場次有、檔案裡沒有的交易筆數（覆蓋後會消失）
    static func localOnlyTransactionCount(eventId: UUID, comparedWith s: BackupSnapshot,
                                          context: NSManagedObjectContext) -> Int {
        let fileIds = Set(s.transactions.map(\.id))
        let predicate = NSPredicate(format: "eventId == %@", eventId as CVarArg)
        let local = (try? fetch(CDTransactionEntity.self, predicate, context)) ?? []
        return local.filter { !fileIds.contains($0.id) }.count
    }

    // MARK: - 合併

    /// 寫入合併結果：upsert 快照每一筆（流水帳只新增 B 沒有的 id）→ 套用刪除與復原 → 重算受影響商品的庫存。
    /// 回傳受影響、未刪除且庫存 < 0 的商品，以及新併入的有效交易與合併後商品價格不同的項目。
    /// 單一場次檔（`incomingScope == .event`）成功後標記「共用中」，並把勾選的第一個收款碼設成這個場次上次用的。
    static func applyMerge(_ r: MergeResult, incomingScope: BackupScope, incomingQRCodeIds: [UUID],
                           context: NSManagedObjectContext, now: Date,
                           defaults: UserDefaults = .standard) throws -> MergeReport {
        let s = r.snapshot
        var report = MergeReport(oversold: [], priceMismatches: [])
        var deletedBundleImageIds = r.deletedBundleImageIds

        try commit(context) {
            let writer = try Writer(context: context, loadExisting: true)
            let existingTransactionIds = writer.transactionIds
            try writer.write(s)
            if let profile = s.profile {
                let request: NSFetchRequest<CDUserProfileEntity> = CDUserProfileEntity.fetchRequest()
                let entity = try context.fetch(request).first ?? CDUserProfileEntity(context: context)
                entity.update(from: profile)
            }

            // 刪除商品／類別前，先依 BundleDeletionImpact 連帶刪除或修剪同場次的套餐、組合
            let impacted = try writer.applyBundleImpact(of: r.deletions, now: now)
            deletedBundleImageIds += impacted

            for ref in r.deletions {
                switch ref {
                case .event(let id):
                    SoftDeleteOps.deleteEvent(id, now: now, in: context)
                    // A 已永久刪除：purgedAt 已隨快照寫入，刪除後就不能在「最近刪除」復原
                    if let purgedAt = s.events.first(where: { $0.id == id })?.purgedAt {
                        writer.events[id]?.purgedAt = purgedAt
                    }
                case .category(let id):
                    if let entity = writer.categories[id] { SoftDeleteOps.deleteCategory(entity, now: now) }
                case .product(let id):
                    if let entity = writer.products[id] { SoftDeleteOps.deleteProduct(entity, now: now) }
                case .bundle, .discount, .qrCode:
                    break // 已寫在快照裡
                }
            }
            for id in r.restoreEventIds {
                SoftDeleteOps.restoreEvent(id, now: now, in: context)
            }
            StockRecalculator.recompute(productIds: r.affectedProductIds, in: context)

            let newTransactions = TransactionVoidIndex(voids: s.voids)
                .effective(s.transactions.filter { !existingTransactionIds.contains($0.id) })
            report = MergeReport(oversold: writer.oversold(among: r.affectedProductIds),
                                 priceMismatches: writer.priceMismatches(newTransactions: newTransactions))
        }

        let deletedImages = Set(deletedBundleImageIds)
        for id in deletedImages {
            BundleImageStore.delete(for: id)
        }
        writeBundleImages(s.bundleImages.filter { id, data in
            !deletedImages.contains(id) && BundleImageStore.data(for: id) != data
        })
        if case .event(let eventId) = incomingScope {
            markEventImported(eventId, incomingQRCodeIds: incomingQRCodeIds, now: now, defaults: defaults)
        }
        AutoBackupScheduler.recordLocalDataChange(at: now, defaults: defaults)
        postDidChange()
        return report
    }

    // MARK: - 共用

    private static let allEntityNames = [
        "CDEventEntity", "CDCategoryEntity", "CDProductEntity", "CDTransactionEntity",
        "CDTransactionVoidEntity", "CDInventoryChangeEntity", "CDQRCodeEntity", "CDUserProfileEntity",
    ]

    /// 執行寫入並存檔一次；任何錯誤都 rollback（context 回到呼叫前），
    /// throw `BackupError.writeFailed`
    private static func commit(_ context: NSManagedObjectContext, _ write: () throws -> Void) throws {
        do {
            try write()
            try context.save()
        } catch {
            context.rollback()
            print("BackupImporter 寫入失敗: \(error)")
            throw BackupError.writeFailed
        }
    }

    private static func fetch<T: NSManagedObject>(_ type: T.Type, _ predicate: NSPredicate?,
                                                  _ context: NSManagedObjectContext) throws -> [T] {
        let request = NSFetchRequest<T>(entityName: String(describing: type))
        request.predicate = predicate
        return try context.fetch(request)
    }

    private static func writeBundleImages(_ images: [UUID: Data]) {
        for (id, data) in images {
            BundleImageStore.restore(data, for: id)
        }
    }

    private static func markEventImported(_ eventId: UUID, incomingQRCodeIds: [UUID], now: Date,
                                          defaults: UserDefaults) {
        SharedEventRegistry.markShared(eventId, at: now, defaults: defaults)
        if let first = incomingQRCodeIds.first {
            PaymentQRCodePreference.setLastUsed(first, eventId: eventId, defaults: defaults)
        }
    }

    private static func postDidChange() {
        NotificationCenter.default.post(name: .localDataDidChange, object: nil)
    }
}

// MARK: - 寫入

/// 依 id 寫入快照：文件類（場次、類別、商品、收款碼）照快照寫入每個欄位（含 updatedAt、刪除狀態、圖片）；
/// 流水帳（交易、作廢紀錄、庫存異動）只新增還沒有的 id，`updatedAt` 設為 timestamp／voidedAt／timestamp。
/// 關聯（類別→場次、商品→類別、交易與異動→場次）依快照的 id 接上；必填的關聯找不到時留空，存檔驗證會失敗。
private final class Writer {
    let context: NSManagedObjectContext
    var events: [UUID: CDEventEntity] = [:]
    var categories: [UUID: CDCategoryEntity] = [:]
    var products: [UUID: CDProductEntity] = [:]
    var qrCodes: [UUID: CDQRCodeEntity] = [:]
    var transactionIds = Set<UUID>()
    var voidIds = Set<UUID>()
    var changeIds = Set<UUID>()

    /// `loadExisting`：先讀這台已有的資料（context 內已標記刪除的不算）
    init(context: NSManagedObjectContext, loadExisting: Bool) throws {
        self.context = context
        guard loadExisting else { return }
        func load<T: NSManagedObject>(_ type: T.Type) throws -> [T] {
            try context.fetch(NSFetchRequest<T>(entityName: String(describing: type))).filter { !$0.isDeleted }
        }
        events = Dictionary(try load(CDEventEntity.self).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        categories = Dictionary(try load(CDCategoryEntity.self).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        products = Dictionary(try load(CDProductEntity.self).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        qrCodes = Dictionary(try load(CDQRCodeEntity.self).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        transactionIds = Set(try load(CDTransactionEntity.self).map(\.id))
        voidIds = Set(try load(CDTransactionVoidEntity.self).map(\.id))
        changeIds = Set(try load(CDInventoryChangeEntity.self).map(\.id))
    }

    /// 寫入快照除了個人資料、套餐照片以外的全部內容
    func write(_ s: BackupSnapshot) throws {
        for record in s.events { try upsert(record) }
        for record in s.categories { upsert(record) }
        for record in s.products { upsert(record) }
        for model in s.transactions { insert(model) }
        for model in s.voids { insert(model) }
        for model in s.inventoryChanges { insert(model) }
        for model in s.qrCodes { upsert(model) }
    }

    private func upsert(_ r: EventRecord) throws {
        let e = events[r.id] ?? CDEventEntity(context: context)
        e.id = r.id
        e.title = r.title
        e.currency = r.currency
        e.dateType = r.dateType
        e.startDate = r.startDate
        e.endDate = r.endDate
        e.createdAt = r.createdAt ?? r.updatedAt
        e.bundlesData = try JSONEncoder().encode(r.bundles)
        e.discountsData = try JSONEncoder().encode(r.discounts)
        e.deletedAt = r.deletedAt
        e.purgedAt = r.purgedAt
        e.touch(at: r.updatedAt)
        events[r.id] = e
    }

    private func upsert(_ r: CategoryRecord) {
        let c = categories[r.id] ?? CDCategoryEntity(context: context)
        c.id = r.id
        c.name = r.name
        c.eventId = r.eventId
        c.isDisabled = r.isDisabled
        c.sortOrder = Int16(clamping: r.sortOrder)
        c.createdAt = r.createdAt
        c.deletedAt = r.deletedAt
        c.deletedWithEvent = r.deletedWithEvent
        c.setValue(r.eventId.flatMap { events[$0] }, forKey: "event")
        c.touch(at: r.updatedAt)
        categories[r.id] = c
    }

    private func upsert(_ r: ProductRecord) {
        let p = products[r.id] ?? CDProductEntity(context: context)
        p.id = r.id
        p.name = r.name
        p.categoryId = r.categoryId
        p.eventId = r.eventId
        p.price = NSDecimalNumber(decimal: r.price)
        p.stock = Int32(clamping: r.stock)
        p.sortOrder = Int16(clamping: r.sortOrder)
        p.isDisabled = r.isDisabled
        p.createdAt = r.createdAt
        p.imageData = r.imageData
        p.deletedAt = r.deletedAt
        p.deletedWithEvent = r.deletedWithEvent
        p.setValue(categories[r.categoryId], forKey: "category")
        p.touch(at: r.updatedAt)
        products[r.id] = p
    }

    private func upsert(_ model: QRCodeModel) {
        let q = qrCodes[model.id] ?? CDQRCodeEntity(context: context)
        q.update(from: model, context: context)
        q.touch(at: model.updatedAt)
        qrCodes[model.id] = q
    }

    /// 單一場次覆蓋的收款碼：這台沒有 → 新增；這台已刪除 → 不動；兩邊都在且檔案較新（毫秒）→ 更新；
    /// 檔案標為已刪除的不會刪掉這台的
    func upsertKeepingNewer(_ model: QRCodeModel) {
        if let existing = qrCodes[model.id] {
            guard existing.deletedAt == nil, model.deletedAt == nil,
                  BackupTimestamp.isNewer(model.updatedAt, than: existing.updatedAt ?? existing.createdAt) else { return }
        }
        upsert(model)
    }

    /// 合併要刪的商品、類別對套餐與組合的影響（`BundleDeletionImpact`），依場次寫回 `bundlesData`。
    /// 只算目前未刪除的商品；回傳一併刪除的套餐／組合 id（存檔成功後刪照片）。編碼失敗 throw。
    func applyBundleImpact(of deletions: [MergeItemRef], now: Date) throws -> [UUID] {
        var productIdsByEvent: [UUID: Set<UUID>] = [:]
        func add(_ product: CDProductEntity) {
            guard product.deletedAt == nil else { return }
            productIdsByEvent[product.eventId, default: []].insert(product.id)
        }
        for ref in deletions {
            switch ref {
            case .category(let id):
                if let category = categories[id], category.deletedAt == nil {
                    SoftDeleteOps.activeProducts(of: category).forEach(add)
                }
            case .product(let id):
                if let product = products[id] { add(product) }
            case .event, .bundle, .discount, .qrCode:
                break
            }
        }
        var deletedIds: [UUID] = []
        for (eventId, productIds) in productIdsByEvent {
            guard let event = events[eventId] else { continue }
            let impact = BundleDeletionImpact.impact(ofDeleting: productIds, bundles: event.activeBundles,
                                                     activeProductIds: SoftDeleteOps.activeProductIds(of: event))
            guard let ids = SoftDeleteOps.applyBundleImpact(impact, to: event, now: now) else {
                throw BackupError.writeFailed
            }
            deletedIds += ids
        }
        return deletedIds
    }

    private func insert(_ model: TransactionModel) {
        guard transactionIds.insert(model.id).inserted else { return }
        let t = CDTransactionEntity(context: context)
        t.update(from: model, context: context)
        t.event = events[model.eventId]
        t.touch(at: model.timestamp)
    }

    private func insert(_ model: TransactionVoidModel) {
        guard voidIds.insert(model.id).inserted else { return }
        let v = CDTransactionVoidEntity(context: context)
        v.update(from: model, context: context)
        v.touch(at: model.voidedAt)
    }

    private func insert(_ model: InventoryChangeModel) {
        guard changeIds.insert(model.id).inserted else { return }
        let c = CDInventoryChangeEntity(context: context)
        c.update(from: model, context: context)
        c.event = model.eventId.flatMap { events[$0] }
        c.product = products[model.productId]
        c.touch(at: model.timestamp)
    }

    // MARK: 合併結果

    /// 指定商品裡未刪除、所屬場次未刪除、庫存 < 0 的，依場次名稱、商品名稱排序
    func oversold(among productIds: Set<UUID>) -> [OversoldItem] {
        productIds.compactMap { products[$0] }
            .filter { $0.deletedAt == nil && $0.stock < 0 }
            .compactMap { product -> OversoldItem? in
                guard let event = events[product.eventId], event.deletedAt == nil else { return nil }
                return OversoldItem(eventName: event.title, productName: product.name, count: Int(-product.stock))
            }
            .sorted { ($0.eventName, $0.productName) < ($1.eventName, $1.productName) }
    }

    /// 新併入的交易與合併後（含刪除、復原）商品價格的比對
    func priceMismatches(newTransactions: [TransactionModel]) -> [PriceMismatch] {
        let productIds = Set(newTransactions.flatMap { $0.items.map(\.productId) })
        let current = productIds.compactMap { products[$0] }.map(BackupExporter.productRecord)
        let eventIds = Set(newTransactions.map(\.eventId))
        let eventRecords = eventIds.compactMap { events[$0] }.map(BackupExporter.eventRecord)
        return PriceMismatchFinder.find(newTransactions: newTransactions, products: current, events: eventRecords)
    }
}
