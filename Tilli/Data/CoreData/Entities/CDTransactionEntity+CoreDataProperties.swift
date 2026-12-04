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
    @NSManaged public var paymentQRCodeId: UUID?     // 收款碼 id（現金為 nil）
    @NSManaged public var paymentQRCodeName: String? // 收款碼名稱快照

}
