//
//  POSDiscountSelection.swift
//  Tilli
//
//  收銀頁的折扣選取（值型別，由 `POSViewModel` 以 `@Published` 持有）：每個型別各自單選，
//  可同時一個百分比 + 一個定額；同一區再點一次等於取消。
//

import Foundation

struct POSDiscountSelection: Equatable {
    /// 用型別當 key 而不是兩個獨立欄位 —— 之後多一種折扣型別時，這裡不用改
    private(set) var selectedIds: [DiscountType: UUID] = [:]

    /// 某一型別的選項，升冪排列
    static func options(_ type: DiscountType, in discounts: [DiscountModel]) -> [DiscountModel] {
        discounts.filter { $0.type == type }.sorted { $0.value < $1.value }
    }

    /// 點選折扣 chip：同一區再點一次等於取消
    mutating func toggle(_ discount: DiscountModel) {
        if selectedIds[discount.type] == discount.id {
            selectedIds[discount.type] = nil
        } else {
            selectedIds[discount.type] = discount.id
        }
    }

    func isSelected(_ discount: DiscountModel) -> Bool {
        selectedIds[discount.type] == discount.id
    }

    /// 某一型別目前選的折扣；已不在場次折扣裡（被刪掉）時為 nil
    func selected(_ type: DiscountType, in discounts: [DiscountModel]) -> DiscountModel? {
        guard let id = selectedIds[type] else { return nil }
        return discounts.first { $0.id == id && $0.type == type }
    }

    /// 已選的折扣，**百分比在前、定額在後** —— 與 `DiscountCalculator` 的套用順序一致
    func selectedDiscounts(in discounts: [DiscountModel]) -> [DiscountModel] {
        [selected(.percentage, in: discounts), selected(.amount, in: discounts)].compactMap { $0 }
    }

    mutating func clear() {
        selectedIds.removeAll()
    }
}
