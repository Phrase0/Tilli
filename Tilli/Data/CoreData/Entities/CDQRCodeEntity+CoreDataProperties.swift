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
    @NSManaged public var deletedAt: Date?       // 軟刪除時間（nil 表示未刪除）
    @NSManaged public var ownerDeviceId: UUID?   // 擁有者（建立它的那台）的裝置 ID；nil = 沒有擁有者資料，視為這台（只有測試資料會是空的）
    @NSManaged public var ownerDeviceName: String? // 擁有者的收銀裝置名稱（顯示「來自 …」）
    @NSManaged public var ownerSince: Date?      // 成為擁有者的時間（建立時）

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
