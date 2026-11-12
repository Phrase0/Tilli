//
//  CDUserProfileEntity+CoreDataProperties.swift
//  Tilli
//
//  Created by Peiyun on 2026/9/6.
//  本機個人資料（名稱、頭貼），整個 App 只有一筆。
//

import Foundation
import CoreData

extension CDUserProfileEntity {

    @nonobjc public class func fetchRequest() -> NSFetchRequest<CDUserProfileEntity> {
        return NSFetchRequest<CDUserProfileEntity>(entityName: "CDUserProfileEntity")
    }

    @NSManaged public var id: UUID
    @NSManaged public var name: String
    @NSManaged public var imageData: Data?
    @NSManaged public var createdAt: Date
    @NSManaged public var updatedAt: Date

}

extension CDUserProfileEntity: Identifiable {

}

extension CDUserProfileEntity {

    func update(from model: UserProfileModel) {
        self.id = model.id
        self.name = model.name
        self.imageData = model.imageData
        self.createdAt = model.createdAt
        self.updatedAt = model.updatedAt
    }

    func toModel() -> UserProfileModel {
        UserProfileModel(
            id: id,
            name: name,
            imageData: imageData,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }
}
