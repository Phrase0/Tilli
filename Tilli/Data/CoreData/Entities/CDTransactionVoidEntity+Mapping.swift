//
//  CDTransactionVoidEntity+Mapping.swift
//  Tilli
//
//  CDTransactionVoidEntity ↔ TransactionVoidModel（唯一一份對應）。作廢紀錄是流水帳，建立後不再更新。
//  `update(from:)` 不寫 id。
//

import Foundation
import CoreData

extension CDTransactionVoidEntity {

    func toModel() -> TransactionVoidModel {
        TransactionVoidModel(
            id: id,
            transactionId: transactionId,
            eventId: eventId,
            voidedAt: voidedAt,
            reason: VoidReason(rawValue: reason) ?? .other,
            note: note,
            restocked: restocked,
            deviceName: deviceName
        )
    }

    func update(from model: TransactionVoidModel) {
        transactionId = model.transactionId
        eventId = model.eventId
        voidedAt = model.voidedAt
        reason = model.reason.rawValue
        note = model.note
        restocked = model.restocked
        deviceName = model.deviceName
    }

    static func make(from model: TransactionVoidModel, in context: NSManagedObjectContext) -> CDTransactionVoidEntity {
        let entity = CDTransactionVoidEntity(context: context)
        entity.id = model.id
        entity.update(from: model)
        return entity
    }
}
