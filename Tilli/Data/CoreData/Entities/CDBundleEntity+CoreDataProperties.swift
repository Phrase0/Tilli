//
//  CDBundleEntity+CoreDataProperties.swift
//  Tilli
//

import Foundation
import CoreData

extension CDBundleEntity {

    @nonobjc public class func fetchRequest() -> NSFetchRequest<CDBundleEntity> {
        return NSFetchRequest<CDBundleEntity>(entityName: "CDBundleEntity")
    }

    @NSManaged public var id: UUID
    @NSManaged public var eventId: UUID
    @NSManaged public var name: String
    @NSManaged public var price: NSDecimalNumber
    @NSManaged public var kind: String              // `BundleKind.rawValue`：fixed／chooseAny
    @NSManaged public var requiredCount: Int16      // chooseAny 的 N；fixed 為 0
    @NSManaged public var productIdsData: Data?     // `[UUID]` 的 JSON；fixed 可重複
    @NSManaged public var isDisabled: Bool
    @NSManaged public var sortOrder: Int16
    @NSManaged public var imageData: Data?          // 套餐照片（Allows External Storage）
    @NSManaged public var imageUpdatedAt: Date?

    @NSManaged public var createdAt: Date
    @NSManaged public var deletedAt: Date?          // 軟刪除時間（nil 表示未刪除）
    @NSManaged public var deletedWithEvent: Bool    // 是否因場次刪除而一併刪除

}
