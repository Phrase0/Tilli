//
//  CDProductEntity+CoreDataProperties.swift
//  Tilli
//
//  Created by Peiyun on 2025/8/3.
//
//

import Foundation
import CoreData

extension CDProductEntity {

    @nonobjc public class func fetchRequest() -> NSFetchRequest<CDProductEntity> {
        return NSFetchRequest<CDProductEntity>(entityName: "CDProductEntity")
    }
    
    @NSManaged public var categoryId: UUID
    @NSManaged public var id: UUID
    @NSManaged public var eventId: UUID
    @NSManaged public var name: String
    @NSManaged public var price: NSDecimalNumber
    @NSManaged public var stock: Int32
    @NSManaged public var imageData: Data?
    @NSManaged public var category: CDCategoryEntity
    @NSManaged public var inventoryChanges: NSSet?
    @NSManaged public var isDisabled: Bool
    @NSManaged public var sortOrder: Int16

    @NSManaged public var createdAt: Date?       // 產品建立時間
    @NSManaged public var updatedAt: Date?       // 最後更新時間
    @NSManaged public var deletedAt: Date?       // 軟刪除時間（nil 表示未刪除）
    @NSManaged public var deletedWithEvent: Bool // 是否因場次刪除而一併刪除

}

extension CDProductEntity {
    
    func update(from model: ProductModel, context: NSManagedObjectContext) {
        self.id = model.id
        self.eventId = model.eventId
        self.name = model.name
        self.price = NSDecimalNumber(decimal: model.price)
        self.stock = Int32(model.stock)
        self.categoryId = model.categoryId
        if let imageData = model.imageData {
            self.imageData = imageData
        }
        self.isDisabled = model.isDisabled
        self.createdAt = model.createdAt
        self.sortOrder = Int16(model.sortOrder)
    }

    func toModel() -> ProductModel {
            ProductModel(entity: self)
        }
}
