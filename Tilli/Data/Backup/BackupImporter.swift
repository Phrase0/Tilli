//
//  BackupImporter.swift
//  Tilli
//
//  把備份快照寫進 CoreData（備份匯入的唯一實作）。
//  - `overwrite`：整個 App 覆蓋，只能還原到同一個 Apple ID 的手機（或這台自己匯出的，`RestoreCheck`）；
//    清空所有 entity 後寫入快照（含已刪除的、永久刪除紀錄），這台的裝置 ID 換成備份裡的（新手機就是原本那台）
//  - `overwriteEvent`：單一場次覆蓋，只取代同 id 的場次（含已刪除的）與底下的資料；這台已有的場次擁有者不變；
//    收款碼只新增或更新、不刪；個人資料與其他場次不動
//  - `mergeEvent`：單一場次合併：流水帳取聯集；場次設定整份採用某一邊（`BackupMerger.adoptsIncoming`）；
//    收款碼只新增或更新、不刪；庫存走 StockRecalculator
//  管理權固定：檔案裡沒有擁有者資料的視為匯出那台擁有；這台已有的場次與收款碼，擁有者不會被檔案改掉。
//  單一場次（覆蓋或合併）遇到這台已永久刪除的場次（`EventPurge`）：沒傳 `reimportPurged: true` 就
//  throw `BackupError.eventPurged`、什麼都不寫；傳了就拿掉刪除紀錄、只用檔案內容重建（擁有者照檔案）。
//  三者都是「全部寫進 context → 一次 save()」；任何錯誤 rollback 並 throw `BackupError.writeFailed`。
//  套餐是場次設定：寫入場次時，這個場次的套餐整份換成檔案裡的 `BundleRecord`（照片在 record 內）。
//  Record → Model 走 Record 的 `toModel()`，Model → Entity 走 `+Mapping` 的 `update(from:)`；
//  只有匯入會寫的欄位（id、createdAt、刪除狀態、擁有者）在 `Writer` 各 upsert 明確寫入。
//  UserDefaults 的紀錄、`localDataDidChange` 都在存檔成功後才處理。
//  呼叫前 context 不應有未存的變更（失敗時會一起被 rollback，成功時會一起存檔）。
//

import Foundation
import CoreData
import os

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Tilli", category: "BackupImporter")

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
    var newTransactionCount = 0
    var newProductCount = 0
    var oversold: [OversoldItem] = []
    var priceMismatches: [PriceMismatch] = []
    var notices: [MergeNotice] = []
}

/// 整個 App 覆蓋前的確認視窗：這台有、檔案沒有的資料（覆蓋後會消失）
struct LocalOnlyCounts: Equatable {
    let eventCount: Int
    let transactionCount: Int
}

struct BackupImporter {

    /// 寫入的 context：App 用 viewContext（主執行緒），測試傳入記憶體 container 的 context
    let context: NSManagedObjectContext

    init(context: NSManagedObjectContext = PersistenceController.shared.container.viewContext) {
        self.context = context
    }

    // MARK: - 用這個 importer 的 context（實作在下方 private static 版）

    func overwrite(with s: BackupSnapshot, now: Date, defaults: UserDefaults = .standard) throws {
        try Self.overwrite(with: s, context: context, now: now, defaults: defaults)
    }

    func overwriteEvent(with s: BackupSnapshot, eventId: UUID, incomingQRCodeIds: [UUID],
                        reimportPurged: Bool = false, now: Date, defaults: UserDefaults = .standard) throws {
        try Self.overwriteEvent(with: s, eventId: eventId, incomingQRCodeIds: incomingQRCodeIds,
                                reimportPurged: reimportPurged, context: context, now: now, defaults: defaults)
    }

    func mergeEvent(with s: BackupSnapshot, eventId: UUID, incomingQRCodeIds: [UUID],
                    reimportPurged: Bool = false, now: Date, defaults: UserDefaults = .standard) throws -> MergeReport {
        try Self.mergeEvent(with: s, eventId: eventId, incomingQRCodeIds: incomingQRCodeIds,
                            reimportPurged: reimportPurged, context: context, now: now, defaults: defaults)
    }

    /// 這個場次在這台已永久刪除（有刪除紀錄、且這台沒有這個場次）；查詢失敗當成沒有（寫入時 importer 會再擋一次）
    func isPurged(eventId: UUID) -> Bool {
        (try? Self.isPurgedHere(eventId, context: context)) ?? false
    }

    func localOnlyCounts(comparedWith s: BackupSnapshot) -> LocalOnlyCounts {
        Self.localOnlyCounts(comparedWith: s, context: context)
    }

    func localOnlyTransactionCount(eventId: UUID, comparedWith s: BackupSnapshot) -> Int {
        Self.localOnlyTransactionCount(eventId: eventId, comparedWith: s, context: context)
    }

    /// 這台現有的交易 id（匯入結果算「新增」用）；讀不到時為空
    func existingTransactionIds() -> Set<UUID> { existingIds(of: CDTransactionEntity.self) }

    /// 這台現有的商品 id（含已刪除的；匯入結果算「新增」用）；讀不到時為空
    func existingProductIds() -> Set<UUID> { existingIds(of: CDProductEntity.self) }

    private func existingIds<T: NSManagedObject>(of type: T.Type) -> Set<UUID> {
        let request = NSFetchRequest<NSDictionary>(entityName: String(describing: type))
        request.resultType = .dictionaryResultType
        request.propertiesToFetch = ["id"]
        return Set(((try? context.fetch(request)) ?? []).compactMap { $0["id"] as? UUID })
    }

    // MARK: - 覆蓋（整個 App）

    /// 不是同一個 Apple ID 等不能還原時 throw `BackupError.restoreNotAllowed`，什麼都不寫。
    private static func overwrite(with s: BackupSnapshot, context: NSManagedObjectContext,
                                  now: Date, defaults: UserDefaults) throws {
        let check = restoreCheck(s, defaults: defaults)
        guard check == .allowed else { throw BackupError.restoreNotAllowed(check) }
        // 還原後不在備份裡的場次：這台的場次紀錄（上次用的收款碼、共用中）一併清掉
        let localEventIds = Set(((try? fetch(CDEventEntity.self, nil, context)) ?? []).map(\.id))
        try commit(context) {
            try deleteAllEntities(in: context)
            let writer = try Writer(context: context, loadExisting: false, fileDeviceId: s.manifest.deviceId)
            try writer.write(s)
            if let profile = s.profile {
                _ = CDUserProfileEntity.make(from: profile, in: context)
            }
            // 永久刪除紀錄以備份為準
            for record in s.purgedEvents {
                let entity = CDPurgedEventEntity(context: context)
                entity.id = record.id
                entity.purgedAt = record.purgedAt
            }
        }

        EventPurge.clearLocalRecords(Array(localEventIds.subtracting(s.events.map(\.id))), defaults: defaults)
        OwnershipLocalState.reset(defaults: defaults)
        if let id = s.manifest.deviceId { DeviceIdentity.adopt(id) }
        postDidChange()
    }

    /// 整個 App 的備份能不能還原到這台：這台自己匯出的，或這台認得備份的帳號代碼（同一個 Apple ID）
    static func restoreCheck(_ s: BackupSnapshot, defaults: UserDefaults = .standard) -> RestoreCheck {
        RestoreCheck.check(fileDeviceId: s.manifest.deviceId, fileAccount: s.manifest.accountCode,
                           thisDevice: DeviceIdentity.current,
                           thisAccounts: AccountIdentity.knownCodes(defaults: defaults))
    }

    /// 整個 App 覆蓋的確認視窗：這台有、檔案沒有的未刪除場次數與交易筆數
    private static func localOnlyCounts(comparedWith s: BackupSnapshot, context: NSManagedObjectContext) -> LocalOnlyCounts {
        let fileEventIds = Set(s.events.map(\.id))
        let fileTransactionIds = Set(s.transactions.map(\.id))
        let events = (try? fetch(CDEventEntity.self, SoftDelete.notDeleted, context)) ?? []
        let transactions = (try? fetch(CDTransactionEntity.self, nil, context)) ?? []
        return LocalOnlyCounts(eventCount: events.filter { !fileEventIds.contains($0.id) }.count,
                               transactionCount: transactions.filter { !fileTransactionIds.contains($0.id) }.count)
    }

    // MARK: - 覆蓋（單一場次）

    /// 檔案裡沒有 `eventId` 這個場次 → throw `BackupError.eventNotInFile`；
    /// 已永久刪除且沒確認重新匯入 → throw `BackupError.eventPurged`。兩者都什麼都不寫。
    private static func overwriteEvent(with s: BackupSnapshot, eventId: UUID, incomingQRCodeIds: [UUID],
                                       reimportPurged: Bool, context: NSManagedObjectContext, now: Date,
                                       defaults: UserDefaults) throws {
        guard let record = s.events.first(where: { $0.id == eventId }) else {
            throw BackupError.eventNotInFile
        }
        try checkPurged(eventId, reimportPurged: reimportPurged, context: context)
        let scoped = scopedSnapshot(s, eventId: eventId, record: record)

        try commit(context) {
            try EventPurge.removeRecord(eventId, in: context)
            let single = NSPredicate(format: "id == %@", eventId as CVarArg)
            // 管理權固定：這台已有這個場次時，擁有者維持這台記的
            let keptOwner = try fetch(CDEventEntity.self, single, context).first?.ownership
            for object in try EventPurge.eventObjects(eventId, in: context) { context.delete(object) }

            let writer = try Writer(context: context, loadExisting: true, fileDeviceId: s.manifest.deviceId)
            try writer.write(scoped)
            if let keptOwner { writer.events[eventId]?.ownership = keptOwner }
            writer.mergeQRCodes(s.qrCodes)
            StockRecalculator.recompute(productIds: Set(scoped.products.map(\.id)), in: context)
        }

        markEventImported(eventId, incomingQRCodeIds: incomingQRCodeIds, now: now, defaults: defaults)
        postDidChange()
    }

    /// 單一場次覆蓋的確認視窗：這台這個場次有、檔案裡沒有的交易筆數（覆蓋後會消失）
    private static func localOnlyTransactionCount(eventId: UUID, comparedWith s: BackupSnapshot,
                                                  context: NSManagedObjectContext) -> Int {
        let fileIds = Set(s.transactions.map(\.id))
        let predicate = NSPredicate(format: "eventId == %@", eventId as CVarArg)
        let local = (try? fetch(CDTransactionEntity.self, predicate, context)) ?? []
        return local.filter { !fileIds.contains($0.id) }.count
    }

    // MARK: - 合併（單一場次）

    /// 檔案裡沒有 `eventId` 這個場次 → throw `BackupError.eventNotInFile`；
    /// 已永久刪除且沒確認重新匯入 → throw `BackupError.eventPurged`。兩者都什麼都不寫。
    /// 成功後標記「共用中」，並把勾選的第一個收款碼設成這個場次上次用的。
    private static func mergeEvent(with s: BackupSnapshot, eventId: UUID, incomingQRCodeIds: [UUID],
                                   reimportPurged: Bool, context: NSManagedObjectContext, now: Date,
                                   defaults: UserDefaults) throws -> MergeReport {
        guard let record = s.events.first(where: { $0.id == eventId }) else {
            throw BackupError.eventNotInFile
        }
        try checkPurged(eventId, reimportPurged: reimportPurged, context: context)
        let scoped = scopedSnapshot(s, eventId: eventId, record: record)
        let me = DeviceIdentity.current
        let fileDeviceId = s.manifest.deviceId
        var report = MergeReport()
        var adopted = false

        try commit(context) {
            try EventPurge.removeRecord(eventId, in: context)
            let writer = try Writer(context: context, loadExisting: true, fileDeviceId: fileDeviceId)
            let existingTransactionIds = writer.transactionIds
            let existingProductIds = Set(writer.products.keys)
            let local = writer.events[eventId]
            adopted = BackupMerger.adoptsIncoming(local: local?.ownership, incoming: record.owner,
                                                  fileDeviceId: fileDeviceId, thisDevice: me)
            let eventName = adopted ? record.title : (local?.title ?? record.title)

            if adopted {
                let keepOrder = local != nil && OwnershipLocalState.isLocallyOrdered(eventId, defaults: defaults)
                let order = keepOrder ? try writer.sortOrders(eventId: eventId) : nil
                let keptOwner = local?.ownership
                try writer.write(scoped)
                // 管理權固定：這台已有的場次，擁有者維持這台記的
                if let keptOwner { writer.events[eventId]?.ownership = keptOwner }
                if let order { try writer.restore(order, eventId: eventId) }
            } else {
                // 設定維持這台的；這台缺的類別、商品補上（流水帳要接得上）
                try writer.write(scoped, settingsOnlyIfMissing: true)
            }
            writer.mergeQRCodes(s.qrCodes)

            let productIds = Set(writer.products.values.filter { $0.eventId == eventId }.map(\.id))
            StockRecalculator.recompute(productIds: productIds, in: context)

            let newTransactions = scoped.transactions.filter { !existingTransactionIds.contains($0.id) }
            report.newTransactionCount = newTransactions.count
            report.newProductCount = scoped.products
                .filter { $0.deletedAt == nil && !existingProductIds.contains($0.id) }.count
            if !adopted, local?.deletedAt != nil, !newTransactions.isEmpty {
                report.notices.append(.mergedIntoDeletedEvent(eventName: eventName))
            }
            let effective = TransactionVoidIndex(voids: scoped.voids).effective(newTransactions)
            report.oversold = writer.oversold(among: productIds)
            // 價格跟目前不同只給擁有者看：幫手不能改價，擁有者的舊價交易對幫手只是雜訊
            if writer.events[eventId]?.ownership.isOwned(by: me) == true {
                report.priceMismatches = writer.priceMismatches(newTransactions: effective)
            }
        }

        markEventImported(eventId, incomingQRCodeIds: incomingQRCodeIds, now: now, defaults: defaults)
        postDidChange()
        return report
    }

    // MARK: - 共用

    /// 已永久刪除、且呼叫端沒確認重新匯入 → throw `BackupError.eventPurged`；查詢失敗 → `writeFailed`
    private static func checkPurged(_ eventId: UUID, reimportPurged: Bool, context: NSManagedObjectContext) throws {
        guard !reimportPurged else { return }
        let purged: Bool
        do { purged = try isPurgedHere(eventId, context: context) } catch { throw BackupError.writeFailed }
        if purged { throw BackupError.eventPurged }
    }

    /// 有刪除紀錄、且這台沒有這個場次才算已永久刪除。
    /// 手改過或異常的整機備份可能同時有場次與刪除紀錄：場次還在就照一般匯入，不問要不要重新匯入
    private static func isPurgedHere(_ eventId: UUID, context: NSManagedObjectContext) throws -> Bool {
        guard try EventPurge.isPurged(eventId, in: context) else { return false }
        let request = CDEventEntity.fetchRequest()
        request.predicate = NSPredicate(format: "id == %@", eventId as CVarArg)
        return try context.count(for: request) == 0
    }

    /// 資料模型裡的每個 entity 全部刪掉（不存檔）。entity 之間沒有 CoreData 關聯，刪除順序不影響結果
    private struct MissingModel: Error {}
    private static func deleteAllEntities(in context: NSManagedObjectContext) throws {
        guard let model = context.persistentStoreCoordinator?.managedObjectModel else { throw MissingModel() }
        for name in model.entities.compactMap(\.name) {
            let request = NSFetchRequest<NSManagedObject>(entityName: name)
            request.includesPropertyValues = false
            for object in try context.fetch(request) { context.delete(object) }
        }
    }

    /// 檔案裡這個場次與它的類別、商品、套餐、流水帳（收款碼、個人資料另外處理）
    private static func scopedSnapshot(_ s: BackupSnapshot, eventId: UUID, record: EventRecord) -> BackupSnapshot {
        BackupSnapshot(
            manifest: s.manifest,
            events: [record],
            categories: s.categories.filter { $0.eventId == eventId },
            products: s.products.filter { $0.eventId == eventId },
            bundles: s.bundles.filter { $0.eventId == eventId },
            transactions: s.transactions.filter { $0.eventId == eventId },
            voids: s.voids.filter { $0.eventId == eventId },
            inventoryChanges: s.inventoryChanges.filter { $0.eventId == eventId })
    }

    /// 執行寫入並存檔一次；任何錯誤都 rollback（context 回到呼叫前），
    /// throw `BackupError.writeFailed`
    private static func commit(_ context: NSManagedObjectContext, _ write: () throws -> Void) throws {
        do {
            try write()
            try context.save()
        } catch {
            context.rollback()
            logger.error("write failed: \(String(describing: error), privacy: .public)")
            throw BackupError.writeFailed
        }
    }

    fileprivate static func fetch<T: NSManagedObject>(_ type: T.Type, _ predicate: NSPredicate?,
                                                      _ context: NSManagedObjectContext) throws -> [T] {
        let request = NSFetchRequest<T>(entityName: String(describing: type))
        request.predicate = predicate
        return try context.fetch(request)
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

/// 依 id 寫入快照：場次（連同它的套餐）、類別、商品、收款碼照快照寫入每個欄位（含擁有者、刪除狀態、圖片）；
/// 流水帳（交易、作廢紀錄、庫存異動）只新增還沒有的 id。
/// 參照（類別、套餐、庫存異動→場次，商品→類別）指到不存在的資料時整份不寫（`MissingReference`）。
private final class Writer {
    let context: NSManagedObjectContext
    /// 匯出那台的裝置 ID：檔案裡沒有擁有者資料的視為它擁有
    let fileDeviceId: UUID?
    var events: [UUID: CDEventEntity] = [:]
    var categories: [UUID: CDCategoryEntity] = [:]
    var products: [UUID: CDProductEntity] = [:]
    var qrCodes: [UUID: CDQRCodeEntity] = [:]
    var transactionIds = Set<UUID>()
    var voidIds = Set<UUID>()
    var changeIds = Set<UUID>()

    /// 這台排過的順序（不是擁有者時，擁有者的新版合併後保留）
    struct SortOrders {
        var categories: [UUID: Int16] = [:]
        var products: [UUID: Int16] = [:]
        var bundles: [UUID: Int] = [:]
    }

    /// `loadExisting`：先讀這台已有的資料（context 內已標記刪除的不算）
    init(context: NSManagedObjectContext, loadExisting: Bool, fileDeviceId: UUID?) throws {
        self.context = context
        self.fileDeviceId = fileDeviceId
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

    /// 寫入快照除了個人資料以外的全部內容。
    /// `settingsOnlyIfMissing`：場次（含套餐）、類別、商品只補這台沒有的，已有的不動（合併時採用這台的設定）
    func write(_ s: BackupSnapshot, settingsOnlyIfMissing: Bool = false) throws {
        let bundlesByEvent = Dictionary(grouping: s.bundles, by: \.eventId)
        for record in s.events where !(settingsOnlyIfMissing && events[record.id] != nil) {
            upsert(record)
            try replaceBundles(eventId: record.id, with: bundlesByEvent[record.id] ?? [])
        }
        for record in s.bundles where events[record.eventId] == nil {
            throw MissingReference(entity: "bundle", id: record.id)
        }
        for record in s.categories where !(settingsOnlyIfMissing && categories[record.id] != nil) { try upsert(record) }
        for record in s.products where !(settingsOnlyIfMissing && products[record.id] != nil) { try upsert(record) }
        for model in s.transactions { insert(model) }
        for model in s.voids { insert(model) }
        for model in s.inventoryChanges { try insert(model) }
        if !settingsOnlyIfMissing {
            for model in s.qrCodes { upsert(model) }
        }
    }

    /// 套餐查詢失敗時 throw（整次匯入撤回），不當成這台沒排過
    func sortOrders(eventId: UUID) throws -> SortOrders {
        var order = SortOrders()
        for c in categories.values where c.eventId == eventId { order.categories[c.id] = c.sortOrder }
        for p in products.values where p.eventId == eventId { order.products[p.id] = p.sortOrder }
        for b in try bundleEntities(eventId: eventId) where b.deletedAt == nil {
            order.bundles[b.id] = Int(b.sortOrder)
        }
        return order
    }

    func restore(_ order: SortOrders, eventId: UUID) throws {
        for (id, value) in order.categories { categories[id]?.sortOrder = value }
        for (id, value) in order.products { products[id]?.sortOrder = value }
        guard !order.bundles.isEmpty else { return }
        for bundle in try bundleEntities(eventId: eventId) where bundle.deletedAt == nil {
            if let value = order.bundles[bundle.id] { bundle.sortOrder = Int16(clamping: value) }
        }
    }

    private func upsert(_ r: EventRecord) {
        let model = r.toModel()
        let e = events[r.id] ?? CDEventEntity(context: context)
        e.update(from: model)
        e.id = model.id
        e.createdAt = model.createdAt
        e.deletedAt = model.deletedAt
        e.ownership = filled(model.ownership)
        events[r.id] = e
    }

    /// 場次的套餐整份換成檔案裡的：檔案沒有的刪掉；照片照檔案（檔案沒有照片就清掉，同商品）
    private func replaceBundles(eventId: UUID, with records: [BundleRecord]) throws {
        let existing = Dictionary(try bundleEntities(eventId: eventId).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let incomingIds = Set(records.map(\.id))
        for (id, entity) in existing where !incomingIds.contains(id) { context.delete(entity) }
        for r in records {
            let model = r.toModel()
            let b = existing[r.id] ?? CDBundleEntity(context: context)
            b.deletedAt = nil  // `update(from:)` 不寫已刪除套餐的照片，先清掉再寫
            b.update(from: model)
            b.id = r.id
            b.eventId = r.eventId
            b.createdAt = model.createdAt
            b.deletedAt = r.deletedAt
            b.deletedWithEvent = r.deletedWithEvent
        }
    }

    /// 這台這個場次的套餐（含已刪除；context 內已標記刪除的不算）
    private func bundleEntities(eventId: UUID) throws -> [CDBundleEntity] {
        try context.fetchBundleEntities(forEventId: eventId, includeDeleted: true).filter { !$0.isDeleted }
    }

    /// 類別指到不存在的場次、商品指到不存在的類別、庫存異動指到不存在的場次：整份不寫
    struct MissingReference: Error {
        let entity: String
        let id: UUID
    }

    private func upsert(_ r: CategoryRecord) throws {
        guard let eventId = r.eventId, events[eventId] != nil else { throw MissingReference(entity: "category", id: r.id) }
        let c = categories[r.id] ?? CDCategoryEntity(context: context)
        c.update(from: r.toModel())
        c.id = r.id
        c.deletedAt = r.deletedAt
        c.deletedWithEvent = r.deletedWithEvent
        categories[r.id] = c
    }

    private func upsert(_ r: ProductRecord) throws {
        guard categories[r.categoryId] != nil else { throw MissingReference(entity: "product", id: r.id) }
        let model = r.toModel()
        let p = products[r.id] ?? CDProductEntity(context: context)
        p.update(from: model)
        p.id = r.id
        p.createdAt = model.createdAt
        p.deletedAt = r.deletedAt
        p.deletedWithEvent = r.deletedWithEvent
        products[r.id] = p
    }

    private func upsert(_ model: QRCodeModel) {
        let q = qrCodes[model.id] ?? CDQRCodeEntity(context: context)
        q.update(from: model)
        q.id = model.id
        q.createdAt = model.createdAt
        q.deletedAt = model.deletedAt
        q.ownership = filled(model.ownership)
        qrCodes[model.id] = q
    }

    /// 檔案裡沒有擁有者資料 → 匯出那台
    private func filled(_ owner: Ownership) -> Ownership {
        guard owner.deviceId == nil else { return owner }
        var copy = owner
        copy.deviceId = fileDeviceId
        return copy
    }

    /// 單一場次檔帶來的收款碼：
    /// 這台沒有 → 新增，排在後面；這台刪掉的 → 再加回來（排在後面），擁有者維持這台記的；
    /// 這台有 → `BackupMerger.adoptsIncoming` 為真時才更新名稱、圖片，排序與擁有者不變。
    /// 這台的收款碼不刪。
    func mergeQRCodes(_ incoming: [QRCodeModel]) {
        let me = DeviceIdentity.current
        let appended = BackupMerger.appendingNewQRCodes(
            incoming.filter { qrCodes[$0.id] == nil || qrCodes[$0.id]?.deletedAt != nil },
            after: qrCodes.values.filter { $0.deletedAt == nil }.map { Int($0.sortOrder) })
        let placed = Dictionary(appended.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for model in incoming {
            if let model = placed[model.id] {
                let owner = qrCodes[model.id]?.ownership
                var restored = model
                restored.deletedAt = nil
                upsert(restored)
                if let owner { qrCodes[model.id]?.ownership = owner }
                continue
            }
            guard let existing = qrCodes[model.id],
                  BackupMerger.adoptsIncoming(local: existing.ownership, incoming: filled(model.ownership),
                                              fileDeviceId: fileDeviceId, thisDevice: me) else { continue }
            existing.name = model.name
            existing.imageData = model.imageData
        }
    }

    private func insert(_ model: TransactionModel) {
        guard transactionIds.insert(model.id).inserted else { return }
        _ = CDTransactionEntity.make(from: model, in: context)
    }

    private func insert(_ model: TransactionVoidModel) {
        guard voidIds.insert(model.id).inserted else { return }
        _ = CDTransactionVoidEntity.make(from: model, in: context)
    }

    private func insert(_ model: InventoryChangeModel) throws {
        guard changeIds.insert(model.id).inserted else { return }
        guard let eventId = model.eventId, events[eventId] != nil else {
            throw MissingReference(entity: "inventoryChange", id: model.id)
        }
        _ = CDInventoryChangeEntity.make(from: model, in: context)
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

    /// 新併入的交易與合併後商品價格的比對
    func priceMismatches(newTransactions: [TransactionModel]) -> [PriceMismatch] {
        let productIds = Set(newTransactions.flatMap { $0.items.map(\.productId) })
        let current = productIds.compactMap { products[$0] }.map(BackupExporter.productRecord)
        let eventIds = Set(newTransactions.map(\.eventId))
        let eventRecords = eventIds.compactMap { events[$0] }.map { BackupExporter.eventRecord($0) }
        return PriceMismatchFinder.find(newTransactions: newTransactions, products: current, events: eventRecords)
    }
}
