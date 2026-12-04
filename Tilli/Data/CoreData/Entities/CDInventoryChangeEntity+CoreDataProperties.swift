//
//  CDInventoryChangeEntity+CoreDataProperties.swift
//  Tilli
//
//  Created by Peiyun on 2025/1/12.
//

import Foundation
import CoreData

extension CDInventoryChangeEntity {

    @nonobjc public class func fetchRequest() -> NSFetchRequest<CDInventoryChangeEntity> {
        return NSFetchRequest<CDInventoryChangeEntity>(entityName: "CDInventoryChangeEntity")
    }

    @NSManaged public var id: UUID
    @NSManaged public var productId: UUID
    @NSManaged public var change: Int32
    @NSManaged public var reason: String
    @NSManaged public var customReason: String?
    @NSManaged public var transactionId: UUID?
    @NSManaged public var timestamp: Date
    @NSManaged public var bundleName: String?    // 組合名稱快照
    @NSManaged public var event: CDEventEntity?
    @NSManaged public var product: CDProductEntity?

    @NSManaged public var eventId: UUID?         // 所屬場次
    @NSManaged public var deviceName: String     // 記錄此筆的收銀裝置名稱
    @NSManaged public var voidId: UUID?          // 由哪一筆作廢產生（回補）
}
