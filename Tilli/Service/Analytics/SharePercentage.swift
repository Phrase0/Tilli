//
//  SharePercentage.swift
//  Tilli
//
//  報表的占比取整：最大餘數法，讓一個區塊裡各項的百分比加起來恆為 100。
//

import Foundation

enum SharePercentage {

    /// 每一項占合計的百分比（整數）。
    ///
    /// 各項先捨去小數，差幾點就依小數部分由大到小各補 1，小數部分相同時取清單前面的。
    /// 負值當 0；合計為 0 時全部回傳 0。
    static func split(_ values: [Decimal]) -> [Int] {
        let amounts = values.map { max($0, 0) }
        let total = MoneyHelper.sum(amounts)
        guard total > 0 else { return values.map { _ in 0 } }

        var floors: [Int] = []
        var remainders: [Decimal] = []
        for amount in amounts {
            let raw = MoneyHelper.divide(MoneyHelper.multiply(amount, 100), total)
            let floor = MoneyHelper.roundDown(raw, scale: 0)
            floors.append(NSDecimalNumber(decimal: floor).intValue)
            remainders.append(MoneyHelper.subtract(raw, floor))
        }

        var left = 100 - floors.reduce(0, +)
        let order = amounts.indices.sorted { lhs, rhs in
            remainders[lhs] != remainders[rhs] ? remainders[lhs] > remainders[rhs] : lhs < rhs
        }
        for index in order where left > 0 {
            floors[index] += 1
            left -= 1
        }
        return floors
    }

    /// 畫面與 Excel 顯示的占比文字：有值但算出 0 顯示「<1%」，其他照數字。
    static func text(percent: Int, value: Decimal) -> String {
        percent == 0 && value > 0 ? "<1%" : "\(percent)%"
    }
}
