//
//  CDEventEntity+CoreDataProperties.swift
//  Tilli
//
//  Created by Peiyun on 2025/8/3.
//
//

import Foundation
import CoreData

extension CDEventEntity {

    @nonobjc public class func fetchRequest() -> NSFetchRequest<CDEventEntity> {
        return NSFetchRequest<CDEventEntity>(entityName: "CDEventEntity")
    }

    
    @NSManaged public var id: UUID
    @NSManaged public var title: String
    @NSManaged public var startDate: Date        // 場次開始日期（必填）
    @NSManaged public var endDate: Date?         // 場次結束日期（可選，nil 表示無限期）
    @NSManaged public var dateType: String       // 場次類型："single" | "multi" | "permanent"
    @NSManaged public var createdAt: Date
    @NSManaged public var currency: String
    @NSManaged public var discountsData: Data?   // 折扣選項（JSON 編碼）
    @NSManaged public var bundlesData: Data?     // 組合與套餐（JSON 編碼的 [BundleModel]）
    @NSManaged public var deletedAt: Date?       // 軟刪除時間（nil 表示未刪除）
    @NSManaged public var ownerDeviceId: UUID?   // 擁有者（建立它的那台）的裝置 ID；nil = 沒有擁有者資料，視為這台（只有測試資料會是空的）
    @NSManaged public var ownerDeviceName: String? // 擁有者的收銀裝置名稱（顯示「來自 …」）
    @NSManaged public var ownerSince: Date?      // 成為擁有者的時間（建立時）
    @NSManaged public var purgedAt: Date?        // 在「最近刪除」永久刪除的時間（nil 表示沒有）；有值就不列出、不能復原

}
