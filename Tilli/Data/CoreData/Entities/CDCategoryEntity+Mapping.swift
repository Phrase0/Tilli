//
//  CDCategoryEntity+Mapping.swift
//  Tilli
//
//  CDCategoryEntity ↔ CategoryModel（唯一一份對應）。
//  `update(from:)` 不寫 id、刪除狀態。
//

import Foundation
import CoreData

extension CDCategoryEntity {

    func toModel() -> CategoryModel {
        CategoryModel(
            id: id,
            name: name,
            isDisabled: isDisabled,
            sortOrder: Int(sortOrder),
            eventId: eventId
        )
    }

    /// `model.eventId` 為 nil 時不寫（`eventId` 必填，沒寫到的新類別存檔時驗證失敗）
    func update(from model: CategoryModel) {
        name = model.name
        isDisabled = model.isDisabled
        sortOrder = Int16(clamping: model.sortOrder)
        if let eventId = model.eventId { self.eventId = eventId }
    }

    static func make(from model: CategoryModel, in context: NSManagedObjectContext) -> CDCategoryEntity {
        let entity = CDCategoryEntity(context: context)
        entity.id = model.id
        entity.update(from: model)
        return entity
    }
}
