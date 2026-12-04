//
//  CDCategoryEntity+CoreDataProperties.swift
//  Tilli
//
//  Created by Peiyun on 2025/8/3.
//
//

import Foundation
import CoreData


extension CDCategoryEntity {

    @nonobjc public class func fetchRequest() -> NSFetchRequest<CDCategoryEntity> {
        return NSFetchRequest<CDCategoryEntity>(entityName: "CDCategoryEntity")
    }

    @NSManaged public var id: UUID
    @NSManaged public var name: String
    @NSManaged public var isDisabled: Bool
    @NSManaged public var sortOrder: Int16

    @NSManaged public var eventId: UUID?         // 所屬場次（參照；model 檔為必填，只有存檔前可能是 nil）
    @NSManaged public var deletedAt: Date?       // 軟刪除時間（nil 表示未刪除）
    @NSManaged public var deletedWithEvent: Bool // 是否因場次刪除而一併刪除

}
