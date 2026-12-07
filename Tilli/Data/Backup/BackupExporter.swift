//
//  BackupExporter.swift
//  Tilli
//
//  把 CoreData 讀成 BackupSnapshot（備份匯出的唯一實作）。
//  - .full：所有 entity（含已刪除；單獨刪除的套餐除外）、所有收款碼、個人資料、永久刪除的場次紀錄；忽略 qrCodeIds
//  - .event(id)：該場次與它的類別、商品、套餐（含已刪除；單獨刪除的套餐除外）、全部交易／作廢／庫存異動、
//    qrCodeIds 指定的收款碼（依傳入順序，不存在的略過）；不含個人資料
//  套餐照片在 `BundleRecord.imageData` 內。Entity → Model 走 `+Mapping` 的 `toModel()`，Model → Record 走 Record 的 init。
//  找不到指定的場次時，快照不含任何場次與資料。
//  manifest 帶這台的裝置 ID；這台擁有的場次與收款碼，擁有者名稱寫成目前的收銀裝置名稱。
//  整個 App 的 manifest 另帶帳號代碼（預設沒有就產生；沒開 iCloud 雲碟時為空），單一場次不帶。
//

import Foundation
import CoreData

struct BackupExporter {

    /// 讀資料的 context：App 用 viewContext（主執行緒），測試傳入記憶體 container 的 context
    let context: NSManagedObjectContext

    init(context: NSManagedObjectContext = PersistenceController.shared.container.viewContext) {
        self.context = context
    }

    /// 用這個 exporter 的 context 讀成快照
    func snapshot(scope: BackupScope, qrCodeIds: [UUID] = [], deviceName: String,
                  appVersion: String, now: Date,
                  accountCode: @autoclosure () -> UUID? = AccountIdentity.exportCode()) throws -> BackupSnapshot {
        try Self.snapshot(scope: scope, qrCodeIds: qrCodeIds, context: context, deviceName: deviceName,
                          appVersion: appVersion, now: now, accountCode: accountCode())
    }

    private static func snapshot(scope: BackupScope, qrCodeIds: [UUID] = [],
                                 context: NSManagedObjectContext, deviceName: String,
                                 appVersion: String, now: Date,
                                 accountCode: @autoclosure () -> UUID? = AccountIdentity.exportCode()) throws -> BackupSnapshot {
        let device = DeviceIdentity.current
        let isFull = scope == .full
        let manifest = BackupManifest(appVersion: appVersion, createdAt: now,
                                      deviceName: deviceName, scope: scope,
                                      deviceId: device, accountCode: isFull ? accountCode() : nil)
        var snapshot = BackupSnapshot(manifest: manifest)
        /// 這台擁有的寫成「這台＋目前名稱」，其他照原樣
        func exported(_ owner: Ownership, createdAt: Date?) -> Ownership {
            guard owner.isOwned(by: device) else { return owner }
            return Ownership(deviceId: device, deviceName: deviceName,
                             since: owner.since ?? createdAt ?? Date(timeIntervalSince1970: 0))
        }

        var eventEntities: [CDEventEntity]
        switch scope {
        case .full:
            eventEntities = try fetch(CDEventEntity.fetchRequest(), context: context)
        case .event(let eventId):
            let request = CDEventEntity.fetchRequest()
            request.predicate = NSPredicate(format: "id == %@", eventId as CVarArg)
            eventEntities = try fetch(request, context: context)
        }
        eventEntities.sort { $0.createdAt < $1.createdAt }

        let eventIds = eventEntities.map(\.id)
        snapshot.events = eventEntities.map { entity in
            var record = eventRecord(entity)
            record.owner = exported(entity.ownership, createdAt: entity.createdAt)
            return record
        }

        snapshot.categories = try fetchScoped(CDCategoryEntity.fetchRequest(), scope: scope, eventIds: eventIds,
                                              format: "eventId IN %@", context: context)
            .sorted { ($0.sortOrder, $0.id.uuidString) < ($1.sortOrder, $1.id.uuidString) }
            .map(categoryRecord)
        snapshot.products = try fetchScoped(CDProductEntity.fetchRequest(), scope: scope, eventIds: eventIds,
                                            format: "eventId IN %@", context: context)
            .sorted { ($0.sortOrder, $0.id.uuidString) < ($1.sortOrder, $1.id.uuidString) }
            .map(productRecord)
        // 套餐：未刪除的，加上跟著場次一起刪除的（`deletedWithEvent`）；單獨刪除的不帶
        // 依場次 id 分組，組內照顯示順序（`sortedForDisplay`）
        let bundleEntities = try fetchScoped(CDBundleEntity.fetchRequest(), scope: scope, eventIds: eventIds,
                                             format: "eventId IN %@", context: context)
            .filter { $0.deletedAt == nil || $0.deletedWithEvent }
        let deletedWithEvent = Set(bundleEntities.filter(\.deletedWithEvent).map(\.id))
        snapshot.bundles = Dictionary(grouping: bundleEntities, by: \.eventId)
            .sorted { $0.key.uuidString < $1.key.uuidString }
            .flatMap { eventId, entities in
                entities.map { $0.toModel() }.sortedForDisplay().map {
                    BundleRecord($0, eventId: eventId, deletedWithEvent: deletedWithEvent.contains($0.id))
                }
            }
        snapshot.transactions = try fetchScoped(CDTransactionEntity.fetchRequest(), scope: scope, eventIds: eventIds,
                                                format: "eventId IN %@", context: context)
            .sorted { $0.timestamp < $1.timestamp }
            .map { $0.toModel() }
        snapshot.voids = try fetchScoped(CDTransactionVoidEntity.fetchRequest(), scope: scope, eventIds: eventIds,
                                         format: "eventId IN %@", context: context)
            .sorted { $0.voidedAt < $1.voidedAt }
            .map { $0.toModel() }
        snapshot.inventoryChanges = try fetchScoped(CDInventoryChangeEntity.fetchRequest(), scope: scope, eventIds: eventIds,
                                                    format: "eventId IN %@", context: context)
            .sorted { $0.timestamp < $1.timestamp }
            .map { $0.toModel() }

        func qrCode(_ entity: CDQRCodeEntity) -> QRCodeModel {
            var model = entity.toModel()
            model.ownership = exported(entity.ownership, createdAt: entity.createdAt)
            return model
        }

        switch scope {
        case .full:
            let all = try fetch(CDQRCodeEntity.fetchRequest(), context: context)
            snapshot.qrCodes = all
                .sorted { ($0.sortOrder, $0.createdAt) < ($1.sortOrder, $1.createdAt) }
                .map { qrCode($0) }
            snapshot.profile = try fetch(CDUserProfileEntity.fetchRequest(), context: context)
                .first.map { $0.toModel() }
            snapshot.purgedEvents = try fetch(CDPurgedEventEntity.fetchRequest(), context: context)
                .sorted { ($0.purgedAt, $0.id.uuidString) < ($1.purgedAt, $1.id.uuidString) }
                .map { PurgedEventRecord(id: $0.id, purgedAt: $0.purgedAt) }
        case .event:
            if !qrCodeIds.isEmpty {
                let request = CDQRCodeEntity.fetchRequest()
                request.predicate = NSPredicate(format: "id IN %@", qrCodeIds)
                let byId = Dictionary(try fetch(request, context: context).map { ($0.id, $0) },
                                      uniquingKeysWith: { first, _ in first })
                snapshot.qrCodes = qrCodeIds.compactMap { byId[$0] }.map { qrCode($0) }
            }
            snapshot.profile = nil
        }
        return snapshot
    }

    // MARK: - 讀取

    private static func fetch<T: NSManagedObject>(_ request: NSFetchRequest<T>,
                                                  context: NSManagedObjectContext) throws -> [T] {
        try context.fetch(request)
    }

    /// .full 取全部；.event 只取 format 以 eventIds 篩出的（format 內每個 %@ 都代入 eventIds）
    private static func fetchScoped<T: NSManagedObject>(_ request: NSFetchRequest<T>, scope: BackupScope,
                                                        eventIds: [UUID], format: String,
                                                        context: NSManagedObjectContext) throws -> [T] {
        if case .event = scope {
            let args = Array(repeating: eventIds as NSArray, count: format.components(separatedBy: "%@").count - 1)
            request.predicate = NSPredicate(format: format, argumentArray: args)
        }
        return try context.fetch(request)
    }

    // MARK: - Entity → Record（匯入端算價格差、測試也用這裡，唯一一份）
    // 欄位對應在 `+Mapping` 與 Record 的 init；這裡只補 model 沒有的欄位（刪除狀態、永久刪除時間）

    static func eventRecord(_ e: CDEventEntity) -> EventRecord {
        EventRecord(e.toModel())
    }

    private static func categoryRecord(_ c: CDCategoryEntity) -> CategoryRecord {
        CategoryRecord(c.toModel(), deletedAt: c.deletedAt, deletedWithEvent: c.deletedWithEvent)
    }

    static func productRecord(_ p: CDProductEntity) -> ProductRecord {
        ProductRecord(p.toModel(), deletedAt: p.deletedAt, deletedWithEvent: p.deletedWithEvent)
    }

    static func bundleRecord(_ b: CDBundleEntity) -> BundleRecord {
        BundleRecord(b.toModel(), eventId: b.eventId, deletedWithEvent: b.deletedWithEvent)
    }
}
