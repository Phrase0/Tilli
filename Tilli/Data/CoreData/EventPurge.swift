//
//  EventPurge.swift
//  Tilli
//
//  永久刪除（硬刪除）場次的唯一實作：場次與底下的類別、商品、套餐、交易、作廢紀錄、庫存異動都從資料庫移除，
//  只留一筆刪除紀錄（`CDPurgedEventEntity`：場次 id＋刪除時間）。
//  「最近刪除」手動永久刪除、刪除滿 30 天（啟動時）都走這裡；單一場次覆蓋匯入清掉舊資料也用 `eventObjects`。
//  寫入操作都**不存檔**，由呼叫端存檔；存檔成功後呼叫端再清 UserDefaults 的場次紀錄（`clearLocalRecords`）。
//

import CoreData

enum EventPurge {

    /// 場次本身與同 `eventId` 的所有資料（含已刪除的）；查詢失敗 throw
    static func eventObjects(_ eventId: UUID, in context: NSManagedObjectContext) throws -> [NSManagedObject] {
        let single = NSPredicate(format: "id == %@", eventId as CVarArg)
        let byEventId = NSPredicate(format: "eventId == %@", eventId as CVarArg)
        func fetch<T: NSManagedObject>(_ type: T.Type, _ predicate: NSPredicate) throws -> [NSManagedObject] {
            let request = NSFetchRequest<T>(entityName: String(describing: type))
            request.predicate = predicate
            request.includesPropertyValues = false
            return try context.fetch(request)
        }
        return try fetch(CDEventEntity.self, single)
            + fetch(CDCategoryEntity.self, byEventId)
            + fetch(CDProductEntity.self, byEventId)
            + fetch(CDBundleEntity.self, byEventId)
            + fetch(CDTransactionEntity.self, byEventId)
            + fetch(CDTransactionVoidEntity.self, byEventId)
            + fetch(CDInventoryChangeEntity.self, byEventId)
    }

    /// 硬刪除場次與底下所有資料，並寫一筆刪除紀錄（不存檔）。查詢失敗 throw，什麼都不刪
    static func purge(_ eventId: UUID, at date: Date, in context: NSManagedObjectContext) throws {
        let doomed = try eventObjects(eventId, in: context)
        for object in doomed { context.delete(object) }
        guard try !isPurged(eventId, in: context) else { return }
        let record = CDPurgedEventEntity(context: context)
        record.id = eventId
        record.purgedAt = date
    }

    /// 這個場次有沒有刪除紀錄（永久刪除過、還沒重新匯入）
    static func isPurged(_ eventId: UUID, in context: NSManagedObjectContext) throws -> Bool {
        let request = CDPurgedEventEntity.fetchRequest()
        request.predicate = NSPredicate(format: "id == %@", eventId as CVarArg)
        return try context.count(for: request) > 0
    }

    /// 拿掉刪除紀錄（重新匯入時，不存檔）
    static func removeRecord(_ eventId: UUID, in context: NSManagedObjectContext) throws {
        let request = CDPurgedEventEntity.fetchRequest()
        request.predicate = NSPredicate(format: "id == %@", eventId as CVarArg)
        for record in try context.fetch(request) { context.delete(record) }
    }

    /// 存檔成功後：清掉這台 UserDefaults 裡這些場次的紀錄（上次用的收款碼、共用中、自己排過順序）
    static func clearLocalRecords(_ eventIds: [UUID], defaults: UserDefaults = .standard) {
        for id in eventIds {
            PaymentQRCodePreference.clear(eventId: id, defaults: defaults)
            SharedEventRegistry.clear(id, defaults: defaults)
            OwnershipLocalState.forget(id, defaults: defaults)
        }
    }
}
