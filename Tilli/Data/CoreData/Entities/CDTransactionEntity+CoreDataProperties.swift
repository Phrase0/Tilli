//
//  CDTransactionEntity+CoreDataProperties.swift
//  Tilli
//
//  Created by Peiyun on 2025/7/29.
//
//

import Foundation
import CoreData

extension CDTransactionEntity {

    @nonobjc public class func fetchRequest() -> NSFetchRequest<CDTransactionEntity> {
        return NSFetchRequest<CDTransactionEntity>(entityName: "CDTransactionEntity")
    }

    @NSManaged public var id: UUID
    @NSManaged public var eventId: UUID
    @NSManaged public var eventTitle: String
    @NSManaged public var currency: String
    @NSManaged public var itemsData: Data?
    @NSManaged public var totalAmount: NSDecimalNumber
    @NSManaged public var paymentMethod: String
    @NSManaged public var timestamp: Date
    @NSManaged public var occurredAt: Date?           // 補記帳時的實際發生時間
    @NSManaged public var appliedDiscountsData: Data?  // [AppliedDiscount] 的 JSON
    @NSManaged public var event: CDEventEntity?

    @NSManaged public var deviceName: String     // 收銀裝置名稱快照
    @NSManaged public var paymentQRCodeId: UUID?     // 付款碼 id（現金為 nil）
    @NSManaged public var paymentQRCodeName: String? // 付款碼名稱快照
    @NSManaged public var updatedAt: Date?       // 建立當下的時間，之後永不改變（append-only）

}


extension CDTransactionEntity {

    var items: [SummaryItemModel] {
        get {
            guard let data = self.itemsData else { return [] }
            return (try? JSONDecoder().decode([SummaryItemModel].self, from: data)) ?? []
        }
        set {
            self.itemsData = try? JSONEncoder().encode(newValue)
        }
    }

    var appliedDiscounts: [AppliedDiscount] {
        get {
            guard let data = self.appliedDiscountsData else { return [] }
            return (try? JSONDecoder().decode([AppliedDiscount].self, from: data)) ?? []
        }
        set {
            self.appliedDiscountsData = newValue.isEmpty ? nil : (try? JSONEncoder().encode(newValue))
        }
    }

    func update(from model: TransactionModel, context: NSManagedObjectContext) {
        self.id = model.id
        self.eventId = model.eventId
        self.eventTitle = model.eventTitle
        self.currency = model.currency
        self.totalAmount = NSDecimalNumber(decimal: model.totalAmount)
        self.paymentMethod = model.paymentMethod.rawValue
        self.timestamp = model.timestamp
        self.occurredAt = model.occurredAt
        self.items = model.items
        self.appliedDiscounts = model.appliedDiscounts
        self.deviceName = model.deviceName
        self.paymentQRCodeId = model.paymentQRCodeId
        self.paymentQRCodeName = model.paymentQRCodeName
    }

    func toModel() -> TransactionModel {
        TransactionModel(entity: self)
    }
}
