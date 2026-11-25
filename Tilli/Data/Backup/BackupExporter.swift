//
//  BackupExporter.swift
//  Tilli
//
//  把 CoreData 讀成 BackupSnapshot（備份匯出的唯一實作）。
//  - .full：所有 entity（含已刪除）、所有收款碼、個人資料、所有套餐照片；忽略 qrCodeIds
//  - .event(id)：該場次與它的類別、商品（含已刪除）、全部交易／作廢／庫存異動、
//    該場次的套餐照片、qrCodeIds 指定的收款碼（依傳入順序，不存在的略過）；不含個人資料
//  找不到指定的場次時，快照不含任何場次與資料。
//  manifest 帶這台的裝置 ID；這台擁有的場次與收款碼，擁有者名稱寫成目前的收銀裝置名稱（spec §9.2）。
//  `transferCode` 有值時是換機檔（spec §9.6）：這台擁有的場次與收款碼，擁有者寫成這個代碼。
//

import Foundation
import CoreData

enum BackupExporter {

    static func snapshot(scope: BackupScope, qrCodeIds: [UUID] = [],
                         context: NSManagedObjectContext, deviceName: String,
                         appVersion: String, now: Date, transferCode: UUID? = nil) throws -> BackupSnapshot {
        let device = DeviceIdentity.current
        let manifest = BackupManifest(appVersion: appVersion, createdAt: now,
                                      deviceName: deviceName, scope: scope,
                                      deviceId: device, transferCode: transferCode)
        var snapshot = BackupSnapshot(manifest: manifest)
        /// 這台擁有的寫成「這台＋目前名稱」（換機檔寫成換機代碼），其他照原樣
        func exported(_ owner: Ownership, createdAt: Date?) -> Ownership {
            guard owner.isOwned(by: device) else { return owner }
            if let transferCode {
                return Ownership(deviceId: transferCode, deviceName: nil, since: now)
            }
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

        // 套餐照片：檔案還在才帶
        for event in eventEntities {
            for bundle in event.activeBundles {
                if let data = BundleImageStore.data(for: bundle.id) {
                    snapshot.bundleImages[bundle.id] = data
                }
            }
        }

        snapshot.categories = try fetchScoped(CDCategoryEntity.fetchRequest(), scope: scope, eventIds: eventIds,
                                              format: "eventId IN %@ OR event.id IN %@", context: context)
            .sorted { ($0.sortOrder, $0.id.uuidString) < ($1.sortOrder, $1.id.uuidString) }
            .map(categoryRecord)
        snapshot.products = try fetchScoped(CDProductEntity.fetchRequest(), scope: scope, eventIds: eventIds,
                                            format: "eventId IN %@", context: context)
            .sorted { ($0.sortOrder, $0.id.uuidString) < ($1.sortOrder, $1.id.uuidString) }
            .map(productRecord)
        snapshot.transactions = try fetchScoped(CDTransactionEntity.fetchRequest(), scope: scope, eventIds: eventIds,
                                                format: "eventId IN %@", context: context)
            .sorted { $0.timestamp < $1.timestamp }
            .map { TransactionModel(entity: $0) }
        snapshot.voids = try fetchScoped(CDTransactionVoidEntity.fetchRequest(), scope: scope, eventIds: eventIds,
                                         format: "eventId IN %@", context: context)
            .sorted { $0.voidedAt < $1.voidedAt }
            .map { $0.toModel() }
        snapshot.inventoryChanges = try fetchScoped(CDInventoryChangeEntity.fetchRequest(), scope: scope, eventIds: eventIds,
                                                    format: "eventId IN %@ OR event.id IN %@", context: context)
            .sorted { $0.timestamp < $1.timestamp }
            .map { InventoryChangeModel(entity: $0) }

        func qrCode(_ entity: CDQRCodeEntity) -> QRCodeModel {
            var model = QRCodeModel(entity: entity)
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

    // MARK: - Entity → Record（匯入端算價格差也用這裡，唯一一份）

    static func eventRecord(_ e: CDEventEntity) -> EventRecord {
        EventRecord(id: e.id, title: e.title, currency: e.currency,
                    dateType: e.dateType, startDate: e.startDate, endDate: e.endDate, createdAt: e.createdAt,
                    deletedAt: e.deletedAt, purgedAt: e.purgedAt,
                    bundles: e.activeBundles, discounts: e.activeDiscounts, owner: e.ownership)
    }

    private static func categoryRecord(_ c: CDCategoryEntity) -> CategoryRecord {
        CategoryRecord(id: c.id, name: c.name,
                       eventId: c.eventId ?? c.event.id, isDisabled: c.isDisabled,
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
