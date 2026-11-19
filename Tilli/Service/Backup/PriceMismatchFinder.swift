//
//  PriceMismatchFinder.swift
//  Tilli
//
//  匯入結果的「價格跟目前不同」提示（spec §9.5）：只提示，不改任何資料。
//

import Foundation

/// 一列「以 NT$60 賣出 3 件（目前 NT$70，差 NT$30）」
struct PriceMismatch: Equatable {
    let eventName: String
    let productName: String
    /// 交易快照單價
    let soldPrice: Decimal
    /// 合併後商品的目前價格
    let currentPrice: Decimal
    let quantity: Int
    /// （目前價格 − 快照單價）× 件數；負數代表多收
    var difference: Decimal
    /// 場次的幣別（顯示金額用）
    let currency: Currency
}

enum PriceMismatchFinder {

    /// 比對這次新併入的交易與合併後的商品價格。
    /// 同場次、同商品、同快照單價合成一列，依第一次出現的順序；同價、找不到或已刪除的商品不列。
    /// 場次名稱與幣別取自場次紀錄；找不到場次時用交易快照的名稱與幣別。
    static func find(newTransactions: [TransactionModel], products: [ProductRecord],
                     events: [EventRecord]) -> [PriceMismatch] {
        let current = Dictionary(products.filter { $0.deletedAt == nil }.map { ($0.id, $0) },
                                 uniquingKeysWith: { a, _ in a })
        let eventsById = Dictionary(events.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

        struct Key: Hashable {
            let eventId: UUID
            let productId: UUID
            let soldPrice: Decimal
        }
        var order: [Key] = []
        var rows: [Key: PriceMismatch] = [:]

        for transaction in newTransactions {
            for item in transaction.items {
                guard let product = current[item.productId], product.price != item.price else { continue }
                let key = Key(eventId: transaction.eventId, productId: item.productId, soldPrice: item.price)
                let quantity = (rows[key]?.quantity ?? 0) + item.quantity
                if rows[key] == nil { order.append(key) }
                let event = eventsById[transaction.eventId]
                rows[key] = PriceMismatch(
                    eventName: event?.title ?? transaction.eventTitle,
                    productName: product.name,
                    soldPrice: item.price,
                    currentPrice: product.price,
                    quantity: quantity,
                    difference: MoneyHelper.multiply(MoneyHelper.subtract(product.price, item.price),
                                                     Decimal(quantity)),
                    currency: Currency(rawValue: event?.currency ?? transaction.currency) ?? .twd)
            }
        }
        return order.compactMap { rows[$0] }
    }
}
