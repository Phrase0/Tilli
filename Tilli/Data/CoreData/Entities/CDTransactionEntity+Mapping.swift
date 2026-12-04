//
//  CDTransactionEntity+Mapping.swift
//  Tilli
//
//  CDTransactionEntity ↔ TransactionModel（唯一一份對應）。交易是流水帳，建立後不再更新。
//  `update(from:)` 不寫 id、關聯。
//

import Foundation
import CoreData

extension CDTransactionEntity {

    /// 沒有資料或解碼失敗為空陣列
    var items: [SummaryItemModel] {
        get {
            JSONFieldCodec.decode([SummaryItemModel].self, from: itemsData, field: "transaction.itemsData") ?? []
        }
        set {
            if let data = JSONFieldCodec.encode(newValue, field: "transaction.itemsData") {
                itemsData = data
            }
        }
    }

    /// 沒有資料或解碼失敗視為沒有折扣；空陣列存 nil
    var appliedDiscounts: [AppliedDiscount] {
        get {
            JSONFieldCodec.decode([AppliedDiscount].self, from: appliedDiscountsData, field: "transaction.appliedDiscountsData") ?? []
        }
        set {
            if newValue.isEmpty {
                appliedDiscountsData = nil
            } else if let data = JSONFieldCodec.encode(newValue, field: "transaction.appliedDiscountsData") {
                appliedDiscountsData = data
            }
        }
    }

    func toModel() -> TransactionModel {
        TransactionModel(
            id: id,
            eventId: eventId,
            eventTitle: eventTitle,
            currency: currency,
            items: items,
            totalAmount: totalAmount.decimalValue,
            paymentMethod: PaymentMethod(rawValue: paymentMethod) ?? .cash,
            timestamp: timestamp,
            occurredAt: occurredAt,
            appliedDiscounts: appliedDiscounts,
            deviceName: deviceName,
            paymentQRCodeId: paymentQRCodeId,
            paymentQRCodeName: paymentQRCodeName
        )
    }

    func update(from model: TransactionModel) {
        eventId = model.eventId
        eventTitle = model.eventTitle
        currency = model.currency
        totalAmount = NSDecimalNumber(decimal: model.totalAmount)
        paymentMethod = model.paymentMethod.rawValue
        timestamp = model.timestamp
        occurredAt = model.occurredAt
        items = model.items
        appliedDiscounts = model.appliedDiscounts
        deviceName = model.deviceName
        paymentQRCodeId = model.paymentQRCodeId
        paymentQRCodeName = model.paymentQRCodeName
    }

    static func make(from model: TransactionModel, in context: NSManagedObjectContext) -> CDTransactionEntity {
        let entity = CDTransactionEntity(context: context)
        entity.id = model.id
        entity.update(from: model)
        return entity
    }
}
