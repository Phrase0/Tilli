//
//  TestHelpers.swift
//  TilliTests
//
//  Created by Peiyun on 2025/9/12.
//

import Foundation
import CoreData
@testable import Tilli

extension EventModel {
    static func mock(
        id: UUID = UUID(),
        title: String = "測試場次",
        startDate: Date = Date(),
        endDate: Date? = nil,
        dateType: EventDateType = .single,
        createdAt: Date = Date(),
        currency: String = "TWD",
        discounts: [DiscountModel] = []
    ) -> EventModel {
        EventModel(
            id: id,
            title: title,
            startDate: startDate,
            endDate: endDate,
            dateType: dateType,
            createdAt: createdAt,
            currency: currency,
            discounts: discounts
        )
    }
}

extension ProductModel {
    static func mock(
        id: UUID = UUID(),
        eventId: UUID = UUID(),
        name: String = "測試商品",
        price: Decimal = 100,
        stock: Int = 10,
        categoryId: UUID = UUID(),
        imageData: Data? = nil,
        isDisabled: Bool = false,
        createdAt: Date = Date()
    ) -> ProductModel {
        ProductModel(
            id: id,
            eventId: eventId,
            name: name,
            price: price,
            stock: stock,
            categoryId: categoryId,
            imageData: imageData,
            isDisabled: isDisabled,
            createdAt: createdAt
        )
    }
}

extension CategoryModel {
    static func mock(
        id: UUID = UUID(),
        name: String = "測試類別",
        isDisabled: Bool = false,
        sortOrder: Int = 0
    ) -> CategoryModel {
        CategoryModel(
            id: id,
            name: name,
            isDisabled: isDisabled,
            sortOrder: sortOrder
        )
    }
}

extension SummaryItemModel {
    static func mock(
        id: UUID = UUID(),
        productId: UUID = UUID(),
        name: String = "測試商品",
        price: Decimal = 100,
        categoryId: UUID = UUID(),
        category: String = "測試類別",
        quantity: Int = 1,
        timestamp: Date = Date(),
        bundleId: UUID? = nil,
        bundleName: String? = nil,
        bundleDiscount: Decimal = 0,
        bundleKind: BundleKind? = nil,
        bundleGroupCount: Int? = nil
    ) -> SummaryItemModel {
        SummaryItemModel(
            id: id,
            productId: productId,
            name: name,
            price: price,
            categoryId: categoryId,
            category: category,
            quantity: quantity,
            timestamp: timestamp,
            bundleId: bundleId,
            bundleName: bundleName,
            bundleDiscount: bundleDiscount,
            bundleKind: bundleKind,
            bundleGroupCount: bundleGroupCount
        )
    }
}

extension TransactionModel {
    static func mock(
        id: UUID = UUID(),
        eventId: UUID = UUID(),
        eventTitle: String = "測試場次",
        currency: String = "TWD",
        items: [SummaryItemModel] = [],
        totalAmount: Decimal = 0,
        paymentMethod: PaymentMethod = .cash,
        timestamp: Date = Date(),
        occurredAt: Date? = nil,
        appliedDiscounts: [AppliedDiscount] = []
    ) -> TransactionModel {
        TransactionModel(
            id: id,
            eventId: eventId,
            eventTitle: eventTitle,
            currency: currency,
            items: items,
            totalAmount: totalAmount,
            paymentMethod: paymentMethod,
            timestamp: timestamp,
            occurredAt: occurredAt,
            appliedDiscounts: appliedDiscounts
        )
    }
}

extension DiscountModel {
    /// 百分比折扣：`value` 是折掉的百分比（10 = 打九折）
    static func percentage(_ value: Decimal, id: UUID = UUID()) -> DiscountModel {
        DiscountModel(id: id, type: .percentage, value: value)
    }

    /// 定額折扣：`value` 是折抵的金額
    static func amount(_ value: Decimal, id: UUID = UUID()) -> DiscountModel {
        DiscountModel(id: id, type: .amount, value: value)
    }
}

// MARK: - CoreData

enum TestStore {
    /// 每次呼叫都建立一個獨立的 in-memory container，測試之間不互相污染
    /// 也把帳號代碼設成「沒開 iCloud 雲碟」：測試不讀寫模擬器真的 iCloud 鍵值儲存（要代碼的測試自己設）
    static func makeInMemoryContainer() -> NSPersistentContainer {
        AccountIdentity.override = []
        return PersistenceController(inMemory: true).container
    }
}

extension AppliedDiscount {
    static func mock(
        discountId: UUID = UUID(),
        type: DiscountType = .amount,
        value: Decimal = 10,
        amount: Decimal = 10
    ) -> AppliedDiscount {
        AppliedDiscount(discountId: discountId, type: type, value: value, amount: amount)
    }
}

extension BundleModel {
    static func mock(
        id: UUID = UUID(),
        name: String = "測試套餐",
        price: Decimal = 100,
        mode: BundleMode = .fixed,
        productIds: [UUID] = [UUID(), UUID()],
        isDisabled: Bool = false,
        createdAt: Date = Date(timeIntervalSince1970: 1_000),
        sortOrder: Int = 0
    ) -> BundleModel {
        BundleModel(
            id: id, name: name, price: price, mode: mode, productIds: productIds,
            isDisabled: isDisabled, createdAt: createdAt, sortOrder: sortOrder
        )
    }

    /// 固定套餐（成員全拿）
    static func fixedMock(
        id: UUID = UUID(),
        name: String = "固定套餐",
        price: Decimal = 100,
        productIds: [UUID] = [UUID(), UUID()]
    ) -> BundleModel {
        mock(id: id, name: name, price: price, mode: .fixed, productIds: productIds)
    }

    /// 任選組合（從候選中選 count 個）
    static func comboMock(
        id: UUID = UUID(),
        name: String = "任選組合",
        price: Decimal = 100,
        count: Int = 2,
        productIds: [UUID] = [UUID(), UUID(), UUID()]
    ) -> BundleModel {
        mock(id: id, name: name, price: price, mode: .chooseAny(count: count), productIds: productIds)
    }
}

extension CDEventEntity {
    /// 測試 fixture：直接建這個場次的 `CDBundleEntity`（不存檔；場次已刪除時標成跟著場次一起刪除）
    @discardableResult
    func insertBundles(_ bundles: [BundleModel]) -> [CDBundleEntity] {
        guard let context = managedObjectContext else { return [] }
        return bundles.map { bundle in
            let entity = CDBundleEntity.make(from: bundle, eventId: id, in: context)
            if let deletedAt {
                entity.deletedAt = deletedAt
                entity.deletedWithEvent = true
            }
            return entity
        }
    }

    /// 這個場次的套餐（含已刪除），依顯示順序
    func storedBundles(includeDeleted: Bool = false) throws -> [BundleModel] {
        guard let context = managedObjectContext else { return [] }
        return try context.fetchBundleEntities(forEventId: id, includeDeleted: includeDeleted)
            .map { $0.toModel() }.sortedForDisplay()
    }
}

extension CDEventEntity {
    /// 測試 fixture：把這個場次的套餐全部從 context 拿掉（不存檔）
    func removeAllBundles() throws {
        guard let context = managedObjectContext else { return }
        for entity in try context.fetchBundleEntities(forEventId: id, includeDeleted: true) {
            context.delete(entity)
        }
    }
}
