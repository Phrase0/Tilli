//
//  CDProductEntity+Mapping.swift
//  Tilli
//
//  CDProductEntity ↔ ProductModel（唯一一份對應）。
//  `update(from:)` 不寫 id、createdAt、刪除狀態、關聯；`imageData` 照 model 寫（nil 就清掉）。
//

import Foundation
import CoreData

extension CDProductEntity {

    func toModel() -> ProductModel {
        ProductModel(
            id: id,
            eventId: eventId,
            name: name,
            price: price.decimalValue,
            stock: Int(stock),
            categoryId: categoryId,
            imageData: imageData,
            isDisabled: isDisabled,
            createdAt: createdAt,
            sortOrder: Int(sortOrder)
        )
    }

    func update(from model: ProductModel) {
        eventId = model.eventId
        name = model.name
        price = NSDecimalNumber(decimal: model.price)
        stock = Int32(clamping: model.stock)
        categoryId = model.categoryId
        imageData = model.imageData
        isDisabled = model.isDisabled
        sortOrder = Int16(clamping: model.sortOrder)
    }

    static func make(from model: ProductModel, in context: NSManagedObjectContext) -> CDProductEntity {
        let entity = CDProductEntity(context: context)
        entity.id = model.id
        entity.createdAt = model.createdAt
        entity.update(from: model)
        return entity
    }
}
