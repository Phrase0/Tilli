//
//  CDBundleEntity+Mapping.swift
//  Tilli
//
//  CDBundleEntity ↔ BundleModel（唯一一份對應）。
//  `mode` 拆成 `kind`（字串）＋`requiredCount`（chooseAny 的 N，fixed 存 0）；`productIds` 存 JSON（fixed 可重複）。
//  `update(from:)` 不寫 id、eventId、createdAt、刪除狀態；`imageData` 照 model 寫（nil 就清掉），
//  但已軟刪除的套餐不寫照片（刪除時已清掉，不可被舊快照帶回）。呼叫端傳的 model 要帶著要保留的照片（從 entity 讀出的，或備份匯入補好的）。
//  `BundleModel` 沒有 eventId，建立時由 `make(from:eventId:in:)` 寫入。
//

import Foundation
import CoreData
import os

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Tilli", category: "CDBundleEntity")

extension CDBundleEntity {

    func toModel() -> BundleModel {
        BundleModel(
            id: id,
            name: name,
            price: price.decimalValue,
            mode: mode,
            productIds: JSONFieldCodec.decode([UUID].self, from: productIdsData, field: "bundle.productIdsData") ?? [],
            isDisabled: isDisabled,
            createdAt: createdAt,
            sortOrder: Int(sortOrder),
            imageUpdatedAt: imageUpdatedAt,
            imageData: imageData,
            deletedAt: deletedAt
        )
    }

    /// 無法辨識的 `kind` 記錄後當 fixed（只有寫入端出錯才會發生）
    private var mode: BundleMode {
        guard let known = BundleKind(rawValue: kind) else {
            logger.error("unknown bundle kind: \(self.kind, privacy: .public)")
            return .fixed
        }
        return BundleMode(kind: known, requiredCount: Int(requiredCount))
    }

    func update(from model: BundleModel) {
        name = model.name
        price = NSDecimalNumber(decimal: model.price)
        kind = model.kind.rawValue
        requiredCount = Int16(clamping: model.mode.storedRequiredCount)
        if let data = JSONFieldCodec.encode(model.productIds, field: "bundle.productIdsData") {
            productIdsData = data
        }
        isDisabled = model.isDisabled
        sortOrder = Int16(clamping: model.sortOrder)
        if deletedAt == nil { imageData = model.imageData }
        imageUpdatedAt = model.imageUpdatedAt
    }

    static func make(from model: BundleModel, eventId: UUID, in context: NSManagedObjectContext) -> CDBundleEntity {
        let entity = CDBundleEntity(context: context)
        entity.id = model.id
        entity.eventId = eventId
        entity.createdAt = model.createdAt
        entity.update(from: model)
        return entity
    }
}
