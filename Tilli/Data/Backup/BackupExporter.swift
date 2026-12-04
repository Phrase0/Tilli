//
//  BackupExporter.swift
//  Tilli
//
//  把 CoreData 讀成 BackupSnapshot（備份匯出的唯一實作）。
//  - .full：所有 entity（含已刪除；單獨刪除的套餐除外）、所有收款碼、個人資料、所有套餐照片；忽略 qrCodeIds
//  - .event(id)：該場次與它的類別、商品（含已刪除）、全部交易／作廢／庫存異動、
//    該場次的套餐照片、qrCodeIds 指定的收款碼（依傳入順序，不存在的略過）；不含個人資料
//  找不到指定的場次時，快照不含任何場次與資料。
//  manifest 帶這台的裝置 ID；這台擁有的場次與收款碼，擁有者名稱寫成目前的收銀裝置名稱。
//  整個 App 的 manifest 另帶帳號代碼（預設沒有就產生；沒開 iCloud 雲碟時為空），單一場次不帶。
//

import Foundation
import CoreData

enum BackupExporter {

    static func snapshot(scope: BackupScope, qrCodeIds: [UUID] = [],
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
        snapshot.events = try eventEntities.map { entity in
            let bundles = try exportedBundles(of: entity, context: context)
            var record = eventRecord(entity, bundles: bundles)
            record.owner = exported(entity.ownership, createdAt: entity.createdAt)
            // 套餐照片：還有照片才帶
            for bundle in bundles {
                if let data = bundle.imageData { snapshot.bundleImages[bundle.id] = data }
            }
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

    /// 場次的套餐與組合（依顯示順序）：未刪除的，加上跟著場次一起刪除的（`deletedWithEvent`）；
    /// 單獨刪除的不帶。model 帶著 `imageData`，寫進 record 前由 `eventRecord` 拿掉
    private static func exportedBundles(of event: CDEventEntity,
                                        context: NSManagedObjectContext) throws -> [BundleModel] {
        try context.fetchBundleEntities(forEventId: event.id, includeDeleted: true)
            .filter { $0.deletedAt == nil || $0.deletedWithEvent }
            .map { $0.toModel() }
            .sortedForDisplay()
    }

    // MARK: - Entity → Record（匯入端算價格差也用這裡，唯一一份）

    /// `bundles` 只寫進設定欄位（照片另放 `bundleImages`、刪除狀態跟著場次）
    static func eventRecord(_ e: CDEventEntity, bundles: [BundleModel] = []) -> EventRecord {
        let settings = bundles.map { bundle -> BundleModel in
            var copy = bundle
            copy.imageData = nil
            copy.deletedAt = nil
            return copy
        }
        return EventRecord(id: e.id, title: e.title, currency: e.currency,
                           dateType: e.dateType, startDate: e.startDate, endDate: e.endDate, createdAt: e.createdAt,
                           deletedAt: e.deletedAt, purgedAt: e.purgedAt,
                           bundles: settings, discounts: e.activeDiscounts, owner: e.ownership)
    }

    private static func categoryRecord(_ c: CDCategoryEntity) -> CategoryRecord {
        CategoryRecord(id: c.id, name: c.name,
                       eventId: c.eventId, isDisabled: c.isDisabled,
                       sortOrder: Int(c.sortOrder),
                       deletedAt: c.deletedAt, deletedWithEvent: c.deletedWithEvent)
    }

    static func productRecord(_ p: CDProductEntity) -> ProductRecord {
        ProductRecord(id: p.id, name: p.name, categoryId: p.categoryId, eventId: p.eventId,
                      price: p.price.decimalValue, stock: Int(p.stock), sortOrder: Int(p.sortOrder),
                      isDisabled: p.isDisabled, createdAt: p.createdAt, imageData: p.imageData,
                      deletedAt: p.deletedAt, deletedWithEvent: p.deletedWithEvent)
    }
}
