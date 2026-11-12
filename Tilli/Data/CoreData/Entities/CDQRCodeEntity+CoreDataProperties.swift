//
//  CDQRCodeEntity+CoreDataProperties.swift
//  Tilli
//
//  Created by Peiyun on 2025/9/18.
//

import Foundation
import CoreData

extension CDQRCodeEntity {

    @nonobjc public class func fetchRequest() -> NSFetchRequest<CDQRCodeEntity> {
        return NSFetchRequest<CDQRCodeEntity>(entityName: "CDQRCodeEntity")
    }

    @NSManaged public var id: UUID
    @NSManaged public var imageData: Data?
    @NSManaged public var name: String
    @NSManaged public var sortOrder: Int16
    @NSManaged public var createdAt: Date

    @NSManaged public var updatedAt: Date?       // 最後更新時間
    @NSManaged public var deletedAt: Date?       // 軟刪除時間（nil 表示未刪除）

}

extension CDQRCodeEntity: Identifiable {

}

extension CDQRCodeEntity {
    func update(from model: QRCodeModel, context: NSManagedObjectContext) {
        self.id = model.id
        self.name = model.name
        self.imageData = model.imageData
        self.sortOrder = Int16(clamping: model.sortOrder)
        self.createdAt = model.createdAt
        self.deletedAt = model.deletedAt
    }

    func toModel() -> QRCodeModel {
        QRCodeModel(entity: self)
    }
}
