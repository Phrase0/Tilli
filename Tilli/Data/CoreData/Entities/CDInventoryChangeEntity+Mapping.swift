//
//  CDInventoryChangeEntity+Mapping.swift
//  Tilli
//
//  CDInventoryChangeEntity ↔ InventoryChangeModel（唯一一份對應）。庫存異動是流水帳，建立後不再更新。
//  `update(from:)` 不寫 id、關聯。
//

import Foundation
import CoreData

extension CDInventoryChangeEntity {

    func toModel() -> InventoryChangeModel {
        InventoryChangeModel(
            id: id,
            productId: productId,
            change: Int(change),
            reason: InventoryChangeReason(rawValue: reason) ?? .adjustment,
            customReason: customReason,
            transactionId: transactionId,
            timestamp: timestamp,
            eventId: eventId ?? event?.id,
            bundleName: bundleName,
            deviceName: deviceName,
            voidId: voidId
        )
    }

    func update(from model: InventoryChangeModel) {
        productId = model.productId
        change = Int32(clamping: model.change)
        reason = model.reason.rawValue
        customReason = model.customReason
        transactionId = model.transactionId
        timestamp = model.timestamp
        eventId = model.eventId
        bundleName = model.bundleName
        deviceName = model.deviceName
        voidId = model.voidId
    }

    static func make(from model: InventoryChangeModel, in context: NSManagedObjectContext) -> CDInventoryChangeEntity {
        let entity = CDInventoryChangeEntity(context: context)
        entity.id = model.id
        entity.update(from: model)
        return entity
    }
}
