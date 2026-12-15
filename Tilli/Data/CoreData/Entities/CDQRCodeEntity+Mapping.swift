//
//  CDQRCodeEntity+Mapping.swift
//  Tilli
//
//  CDQRCodeEntity ↔ QRCodeModel（唯一一份對應）。
//  `update(from:)` 不寫 id、createdAt、刪除狀態、擁有者。
//

import Foundation
import CoreData

extension CDQRCodeEntity {

    var ownership: Ownership {
        get { Ownership(deviceId: ownerDeviceId, deviceName: ownerDeviceName, since: ownerSince) }
        set {
            ownerDeviceId = newValue.deviceId
            ownerDeviceName = newValue.deviceName
            ownerSince = newValue.since
        }
    }

    func toModel() -> QRCodeModel {
        QRCodeModel(
            id: id,
            name: name,
            imageData: imageData,
            sortOrder: Int(sortOrder),
            createdAt: createdAt,
            ownership: ownership,
            deletedAt: deletedAt
        )
    }

    func update(from model: QRCodeModel) {
        name = model.name
        imageData = model.imageData
        sortOrder = Int16(clamping: model.sortOrder)
    }

    static func make(from model: QRCodeModel, in context: NSManagedObjectContext) -> CDQRCodeEntity {
        let entity = CDQRCodeEntity(context: context)
        entity.id = model.id
        entity.createdAt = model.createdAt
        entity.update(from: model)
        return entity
    }
}
