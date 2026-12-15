//
//  TransactionModel+Summary.swift
//  Tilli
//
//  交易清單的筆數與總金額。
//

import Foundation

extension Array where Element == TransactionModel {

    /// 交易摘要（筆數 + 總金額）。
    ///
    /// ⭐ 一律用 `MoneyHelper.add`，不用原生 `+`（捨入行為不同）。場次列表與日曆都用這裡，是唯一的定義。
    var summary: (count: Int, total: Decimal) {
        (count: count, total: total)
    }

    /// 總金額
    var total: Decimal {
        reduce(Decimal(0)) { MoneyHelper.add($0, $1.totalAmount) }
    }
}
