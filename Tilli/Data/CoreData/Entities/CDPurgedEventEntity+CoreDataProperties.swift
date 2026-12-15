//
//  CDPurgedEventEntity+CoreDataProperties.swift
//  Tilli
//
//  永久刪除的場次紀錄：場次與底下資料都已硬刪除，只留 id 與刪除時間（匯入同一個場次時要先問）。
//

import Foundation
import CoreData

extension CDPurgedEventEntity {

    @nonobjc public class func fetchRequest() -> NSFetchRequest<CDPurgedEventEntity> {
        return NSFetchRequest<CDPurgedEventEntity>(entityName: "CDPurgedEventEntity")
    }

    @NSManaged public var id: UUID               // 被永久刪除的場次 id
    @NSManaged public var purgedAt: Date         // 永久刪除的時間
}
