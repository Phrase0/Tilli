//
//  BackupImporter.swift
//  Tilli
//
//  把備份快照寫進 CoreData（備份匯入的唯一實作）。
//  - `overwrite`：整個 App 覆蓋，清空所有 entity 與 BundleImages/ 後寫入快照（含已刪除的）。
//    換機檔的場次與收款碼改由這台管理；其他別台擁有的記為可「改由這台管理」（spec §9.6）
//  - `overwriteEvent`：單一場次覆蓋，只取代同 id 的場次（含已刪除的）與底下的資料；收款碼照 §9.3b；
//    個人資料與其他場次不動
//  - `mergeEvent`：單一場次合併（spec §9.3）：流水帳取聯集；場次設定整份採用擁有者那邊（`BackupMerger.adoptsIncoming`）；
//    收款碼照 §9.3b；庫存走 StockRecalculator
//  三者都是「全部寫進 context → 一次 save()」；任何錯誤 rollback 並 throw `BackupError.writeFailed`。
//  套餐照片檔、UserDefaults 的紀錄、`localDataDidChange` 都在存檔成功後才處理。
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

enum BackupImporter {

    // MARK: - 覆蓋（整個 App）

    static func overwrite(with s: BackupSnapshot, context: NSManagedObjectContext,
                          now: Date = Date(), defaults: UserDefaults = .standard) throws {
        let me = DeviceIdentity.current
        let myName = DeviceName.current(defaults: defaults)
        var claimableEvents = Set<UUID>()
        var claimableQRCodes = Set<UUID>()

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
            let mine = Ownership.thisDevice(since: now, deviceName: myName)
            for event in writer.events.values {
                if let code = s.manifest.transferCode, event.ownerDeviceId == code {
                    event.ownership = mine
                } else if !event.ownership.isOwned(by: me) {
                    claimableEvents.insert(event.id)
                }
            }
            for qrCode in writer.qrCodes.values {
                if let code = s.manifest.transferCode, qrCode.ownerDeviceId == code {
                    qrCode.ownership = mine
                } else if !qrCode.ownership.isOwned(by: me) {
                    claimableQRCodes.insert(qrCode.id)
                }
            }
        }

        let keep = Set(s.bundleImages.keys)
        for id in BundleImageStore.storedBundleIds() where !keep.contains(id) {
            BundleImageStore.delete(for: id)
        }
        writeBundleImages(s.bundleImages)
        OwnershipLocalState.reset(defaults: defaults)
        OwnershipLocalState.setClaimable(eventIds: claimableEvents, qrCodeIds: claimableQRCodes, defaults: defaults)
        postDidChange()
    }

    /// 整個 App 覆蓋的確認視窗：這台有、檔案沒有的未刪除場次數與交易筆數
    static func localOnlyCounts(comparedWith s: BackupSnapshot, context: NSManagedObjectContext) -> LocalOnlyCounts {
        let fileEventIds = Set(s.events.map(\.id))
        let fileTransactionIds = Set(s.transactions.map(\.id))
        let events = (try? fetch(CDEventEntity.self, SoftDelete.notDeleted, context)) ?? []
        let transactions = (try? fetch(CDTransactionEntity.self, nil, context)) ?? []
        return LocalOnlyCounts(eventCount: events.filter { !fileEventIds.contains($0.id) }.count,
                               transactionCount: transactions.filter { !fileTransactionIds.contains($0.id) }.count)
    }

    // MARK: - 覆蓋（單一場次）

    /// 檔案裡沒有 `eventId` 這個場次 → throw `BackupError.eventNotInFile`，什麼都不寫。
    static func overwriteEvent(with s: BackupSnapshot, eventId: UUID, incomingQRCodeIds: [UUID],
                               context: NSManagedObjectContext, now: Date,
                               defaults: UserDefaults = .standard) throws {
        guard let record = s.events.first(where: { $0.id == eventId }) else {
            throw BackupError.eventNotInFile
        }
        let scoped = scopedSnapshot(s, eventId: eventId, record: record)
        var oldBundleIds: [UUID] = []

        try commit(context) {
            let single = NSPredicate(format: "id == %@", eventId as CVarArg)
            let byEventId = NSPredicate(format: "eventId == %@", eventId as CVarArg)
            let byEventIdOrRelation = NSPredicate(format: "eventId == %@ OR event.id == %@",
                                                  eventId as CVarArg, eventId as CVarArg)
            let events = try fetch(CDEventEntity.self, single, context)
            oldBundleIds = events.flatMap { $0.activeBundles.map(\.id) }
            let doomed: [NSManagedObject] = events
                + (try fetch(CDCategoryEntity.self, byEventIdOrRelation, context))
                + (try fetch(CDProductEntity.self, byEventId, context))
                + (try fetch(CDTransactionEntity.self, byEventId, context))
                + (try fetch(CDTransactionVoidEntity.self, byEventId, context))
                + (try fetch(CDInventoryChangeEntity.self, byEventIdOrRelation, context))
            for object in doomed { context.delete(object) }

            let writer = try Writer(context: context, loadExisting: true)
            try writer.write(scoped)
            writer.mergeQRCodes(s.qrCodes, fileDeviceId: s.manifest.deviceId)
            StockRecalculator.recompute(productIds: Set(scoped.products.map(\.id)), in: context)
        }

        for id in oldBundleIds where s.bundleImages[id] == nil {
            BundleImageStore.delete(for: id)
        }
        writeBundleImages(s.bundleImages.filter { id, _ in record.bundles.contains { $0.id == id } })
        markEventImported(eventId, incomingQRCodeIds: incomingQRCodeIds, now: now, defaults: defaults)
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

    // MARK: - 合併（單一場次）

    /// 檔案裡沒有 `eventId` 這個場次 → throw `BackupError.eventNotInFile`，什麼都不寫。
    /// 成功後標記「共用中」，並把勾選的第一個收款碼設成這個場次上次用的。
    static func mergeEvent(with s: BackupSnapshot, eventId: UUID, incomingQRCodeIds: [UUID],
                           context: NSManagedObjectContext, now: Date,
                           defaults: UserDefaults = .standard) throws -> MergeReport {
        guard let record = s.events.first(where: { $0.id == eventId }) else {
            throw BackupError.eventNotInFile
        }
        let scoped = scopedSnapshot(s, eventId: eventId, record: record)
        let me = DeviceIdentity.current
        let fileDeviceId = s.manifest.deviceId
        var report = MergeReport()
        var adopted = false
        var oldBundleIds: [UUID] = []

        try commit(context) {
            let writer = try Writer(context: context, loadExisting: true)
            let existingTransactionIds = writer.transactionIds
            let existingProductIds = Set(writer.products.keys)
            let local = writer.events[eventId]
            let localOwner = local?.ownership
            adopted = BackupMerger.adoptsIncoming(local: localOwner, incoming: record.owner,
                                                  fileDeviceId: fileDeviceId, thisDevice: me)
            let eventName = adopted ? record.title : (local?.title ?? record.title)

            if adopted {
                oldBundleIds = local?.activeBundles.map(\.id) ?? []
                let keepOrder = local != nil && OwnershipLocalState.isLocallyOrdered(eventId, defaults: defaults)
                let order = keepOrder ? writer.sortOrders(eventId: eventId) : nil
                try writer.write(scoped)
                if let order { try writer.restore(order, eventId: eventId) }
                if let localOwner, localOwner.isOwned(by: me), !record.owner.isOwned(by: me) {
                    report.notices.append(.ownershipMovedAway(eventName: eventName,
                                                              ownerName: record.owner.deviceName ?? ""))
                }
            } else {
                // 設定維持這台的；這台缺的類別、商品補上（流水帳要接得上）
                try writer.write(scoped, settingsOnlyIfMissing: true)
                let incomingOwner = record.owner.deviceId ?? fileDeviceId
                if let localOwner, localOwner.isOwned(by: me), incomingOwner != me,
                   fileDeviceId != nil, fileDeviceId == incomingOwner {
                    report.notices.append(.staleSettingsIgnored(eventName: eventName))
                }
            }
            writer.mergeQRCodes(s.qrCodes, fileDeviceId: fileDeviceId)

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
            report.priceMismatches = writer.priceMismatches(newTransactions: effective)
        }

        if adopted {
            for id in oldBundleIds where !record.bundles.contains(where: { $0.id == id }) {
                BundleImageStore.delete(for: id)
            }
            writeBundleImages(s.bundleImages.filter { id, data in
                record.bundles.contains { $0.id == id } && BundleImageStore.data(for: id) != data
            })
        }
        markEventImported(eventId, incomingQRCodeIds: incomingQRCodeIds, now: now, defaults: defaults)
        postDidChange()
        return report
    }

    // MARK: - 共用

    private static let allEntityNames = [
        "CDEventEntity", "CDCategoryEntity", "CDProductEntity", "CDTransactionEntity",
        "CDTransactionVoidEntity", "CDInventoryChangeEntity", "CDQRCodeEntity", "CDUserProfileEntity",
    ]

    /// 檔案裡這個場次與它的類別、商品、流水帳（收款碼、個人資料另外處理）
    private static func scopedSnapshot(_ s: BackupSnapshot, eventId: UUID, record: EventRecord) -> BackupSnapshot {
        BackupSnapshot(
            manifest: s.manifest,
            events: [record],
            categories: s.categories.filter { $0.eventId == eventId },
            products: s.products.filter { $0.eventId == eventId },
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
            print("BackupImporter 寫入失敗: \(error)")
            throw BackupError.writeFailed
        }
    }

    fileprivate static func fetch<T: NSManagedObject>(_ type: T.Type, _ predicate: NSPredicate?,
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

/// 依 id 寫入快照：場次、類別、商品、收款碼照快照寫入每個欄位（含擁有者、刪除狀態、圖片）；
/// 流水帳（交易、作廢紀錄、庫存異動）只新增還沒有的 id。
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

    /// 這台排過的順序（不是擁有者時，擁有者的新版合併後保留，spec §9.7）
    struct SortOrders {
        var categories: [UUID: Int16] = [:]
        var products: [UUID: Int16] = [:]
        var bundles: [UUID: Int] = [:]
    }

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

    /// 寫入快照除了個人資料、套餐照片以外的全部內容。
    /// `settingsOnlyIfMissing`：場次、類別、商品只補這台沒有的，已有的不動（合併時採用這台的設定）
    func write(_ s: BackupSnapshot, settingsOnlyIfMissing: Bool = false) throws {
        for record in s.events where !(settingsOnlyIfMissing && events[record.id] != nil) { try upsert(record) }
        for record in s.categories where !(settingsOnlyIfMissing && categories[record.id] != nil) { upsert(record) }
        for record in s.products where !(settingsOnlyIfMissing && products[record.id] != nil) { upsert(record) }
        for model in s.transactions { insert(model) }
        for model in s.voids { insert(model) }
        for model in s.inventoryChanges { insert(model) }
        if !settingsOnlyIfMissing {
            for model in s.qrCodes { upsert(model) }
        }
    }

    func sortOrders(eventId: UUID) -> SortOrders {
        var order = SortOrders()
        for c in categories.values where (c.eventId ?? c.event.id) == eventId { order.categories[c.id] = c.sortOrder }
        for p in products.values where p.eventId == eventId { order.products[p.id] = p.sortOrder }
        for b in events[eventId]?.activeBundles ?? [] { order.bundles[b.id] = b.sortOrder }
        return order
    }

    func restore(_ order: SortOrders, eventId: UUID) throws {
        for (id, value) in order.categories { categories[id]?.sortOrder = value }
        for (id, value) in order.products { products[id]?.sortOrder = value }
        guard let event = events[eventId], !order.bundles.isEmpty else { return }
        let bundles = event.activeBundles.map { bundle -> BundleModel in
            var copy = bundle
            if let value = order.bundles[bundle.id] { copy.sortOrder = value }
            return copy
        }
        event.bundlesData = try JSONEncoder().encode(bundles)
    }

    private func upsert(_ r: EventRecord) throws {
        let e = events[r.id] ?? CDEventEntity(context: context)
        e.id = r.id
        e.title = r.title
        e.currency = r.currency
        e.dateType = r.dateType
        e.startDate = r.startDate
        e.endDate = r.endDate
        e.createdAt = r.createdAt ?? r.startDate
        e.bundlesData = try JSONEncoder().encode(r.bundles)
        e.discountsData = try JSONEncoder().encode(r.discounts)
        e.deletedAt = r.deletedAt
        e.purgedAt = r.purgedAt
        e.ownership = r.owner
        events[r.id] = e
    }

    private func upsert(_ r: CategoryRecord) {
        let c = categories[r.id] ?? CDCategoryEntity(context: context)
        c.id = r.id
        c.name = r.name
        c.eventId = r.eventId
        c.isDisabled = r.isDisabled
        c.sortOrder = Int16(clamping: r.sortOrder)
        c.deletedAt = r.deletedAt
        c.deletedWithEvent = r.deletedWithEvent
        c.setValue(r.eventId.flatMap { events[$0] }, forKey: "event")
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
        products[r.id] = p
    }

    private func upsert(_ model: QRCodeModel) {
        let q = qrCodes[model.id] ?? CDQRCodeEntity(context: context)
        q.update(from: model, context: context)
        q.ownership = model.ownership
        qrCodes[model.id] = q
    }

    /// 單一場次檔帶來的收款碼（spec §9.3b）：
    /// 這台沒有 → 新增，排在後面；這台刪掉的 → 再加回來（排在後面）；
    /// 這台有 → 擁有者規則（`BackupMerger.adoptsIncoming`）判定採用檔案時才更新名稱、圖片、擁有者，排序不變。
    /// 這台的收款碼不刪。
    func mergeQRCodes(_ incoming: [QRCodeModel], fileDeviceId: UUID?) {
        let me = DeviceIdentity.current
        let appended = BackupMerger.appendingNewQRCodes(
            incoming.filter { qrCodes[$0.id] == nil || qrCodes[$0.id]?.deletedAt != nil },
            after: qrCodes.values.filter { $0.deletedAt == nil }.map { Int($0.sortOrder) })
        let placed = Dictionary(appended.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for model in incoming {
            if let model = placed[model.id] {
                let existing = qrCodes[model.id]
                let keepOwner = existing.map {
                    !BackupMerger.adoptsIncoming(local: $0.ownership, incoming: model.ownership,
                                                 fileDeviceId: fileDeviceId, thisDevice: me)
                } ?? false
                let owner = existing?.ownership
                var restored = model
                restored.deletedAt = nil
                upsert(restored)
                if keepOwner, let owner { qrCodes[model.id]?.ownership = owner }
                continue
            }
            guard let existing = qrCodes[model.id],
                  BackupMerger.adoptsIncoming(local: existing.ownership, incoming: model.ownership,
                                              fileDeviceId: fileDeviceId, thisDevice: me) else { continue }
            existing.name = model.name
            existing.imageData = model.imageData
            existing.ownership = model.ownership
        }
    }

    private func insert(_ model: TransactionModel) {
        guard transactionIds.insert(model.id).inserted else { return }
        let t = CDTransactionEntity(context: context)
        t.update(from: model, context: context)
        t.event = events[model.eventId]
    }

    private func insert(_ model: TransactionVoidModel) {
        guard voidIds.insert(model.id).inserted else { return }
        let v = CDTransactionVoidEntity(context: context)
        v.update(from: model, context: context)
    }

    private func insert(_ model: InventoryChangeModel) {
        guard changeIds.insert(model.id).inserted else { return }
        let c = CDInventoryChangeEntity(context: context)
        c.update(from: model, context: context)
        c.event = model.eventId.flatMap { events[$0] }
        c.product = products[model.productId]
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
        let eventRecords = eventIds.compactMap { events[$0] }.map(BackupExporter.eventRecord)
        return PriceMismatchFinder.find(newTransactions: newTransactions, products: current, events: eventRecords)
    }
}
