//
//  CDEventEntity+Mapping.swift
//  Tilli
//
//  CDEventEntity ↔ EventModel（唯一一份對應）。
//  `update(from:)` 不寫 id、createdAt、刪除狀態、擁有者。
//  類別與套餐不在 `EventModel` 內，依 `eventId` 另外查（`fetchCategories(forEventId:)`、`fetchBundleEntities(forEventId:)`）。
//

import Foundation
import CoreData

extension CDEventEntity {

    var ownership: Ownership {
        get { Ownership(deviceId: ownerDeviceId, deviceName: ownerDeviceName, since: ownerSince) }
        set {
            ownerDeviceId = newValue.deviceId
            ownerDeviceName = newValue.deviceName
            ownerSince = newValue.since
        }
    }

    func toModel() -> EventModel {
        EventModel(
            id: id,
            title: title,
            startDate: startDate,
            endDate: endDate,
            dateType: EventDateType(rawValue: dateType) ?? .single,
            createdAt: createdAt,
            currency: currency,
            discounts: activeDiscounts,
            deletedAt: deletedAt,
            ownership: ownership
        )
    }

    func update(from model: EventModel) {
        title = model.title
        startDate = model.startDate
        endDate = model.endDate
        dateType = model.dateType.rawValue
        currency = model.currency
        if let data = JSONFieldCodec.encode(model.discounts, field: "event.discountsData") {
            discountsData = data
        }
    }

    static func make(from model: EventModel, in context: NSManagedObjectContext) -> CDEventEntity {
        let entity = CDEventEntity(context: context)
        entity.id = model.id
        entity.createdAt = model.createdAt
        entity.update(from: model)
        return entity
    }
}
