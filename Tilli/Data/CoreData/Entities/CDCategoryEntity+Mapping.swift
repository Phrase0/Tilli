//
//  CDCategoryEntity+Mapping.swift
//  Tilli
//
//  CDCategoryEntity ↔ CategoryModel（唯一一份對應）。
//  `update(from:)` 不寫 id、刪除狀態、關聯。
//

import Foundation
import CoreData

extension CDCategoryEntity {

    /// 只帶未刪除的商品
    func toModel() -> CategoryModel {
        CategoryModel(
            id: id,
            name: name,
            products: SoftDeleteOps.activeProducts(of: self).map { $0.toModel() },
            isDisabled: isDisabled,
            sortOrder: Int(sortOrder),
            eventId: eventId ?? event.id
        )
    }

    func update(from model: CategoryModel) {
        name = model.name
        isDisabled = model.isDisabled
        sortOrder = Int16(clamping: model.sortOrder)
        eventId = model.eventId
    }

    static func make(from model: CategoryModel, in context: NSManagedObjectContext) -> CDCategoryEntity {
        let entity = CDCategoryEntity(context: context)
        entity.id = model.id
        entity.update(from: model)
        return entity
    }
}
