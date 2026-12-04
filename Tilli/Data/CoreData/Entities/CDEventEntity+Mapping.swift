//
//  CDEventEntity+Mapping.swift
//  Tilli
//
//  CDEventEntity ↔ EventModel（唯一一份對應）。
//  `update(from:)` 不寫 id、createdAt、刪除狀態、擁有者、關聯，也不寫 `bundlesData`：
//  套餐只經 `EventRepository.saveBundles`（避免設定頁的舊快照覆蓋）與建立時的 `make(from:in:)` 寫入。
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

    /// 類別依 `sortOrder` 排序，只取未刪除的類別與商品
    func toModel() -> EventModel {
        EventModel(
            id: id,
            title: title,
            startDate: startDate,
            endDate: endDate,
            dateType: EventDateType(rawValue: dateType) ?? .single,
            categories: SoftDeleteOps.activeCategories(of: self)
                .sorted { $0.sortOrder < $1.sortOrder }
                .map { $0.toModel() },
            createdAt: createdAt,
            currency: currency,
            discounts: activeDiscounts,
            bundles: activeBundles,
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
        if let data = JSONFieldCodec.encode(model.bundles, field: "event.bundlesData") {
            entity.bundlesData = data
        }
        return entity
    }
}
