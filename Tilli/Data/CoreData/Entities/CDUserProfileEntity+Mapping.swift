//
//  CDUserProfileEntity+Mapping.swift
//  Tilli
//
//  CDUserProfileEntity ↔ UserProfileModel（唯一一份對應）。`update(from:)` 不寫 id。
//

import Foundation
import CoreData

extension CDUserProfileEntity {

    func toModel() -> UserProfileModel {
        UserProfileModel(id: id, name: name, imageData: imageData)
    }

    func update(from model: UserProfileModel) {
        name = model.name
        imageData = model.imageData
    }

    static func make(from model: UserProfileModel, in context: NSManagedObjectContext) -> CDUserProfileEntity {
        let entity = CDUserProfileEntity(context: context)
        entity.id = model.id
        entity.update(from: model)
        return entity
    }
}
