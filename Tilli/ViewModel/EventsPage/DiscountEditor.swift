//
//  DiscountEditor.swift
//  Tilli
//
//  場次設定頁的折扣輸入（值型別，由 `AddEventViewModel` 以 `@Published var discountEditor` 持有）：
//  百分比、定額兩區各一個輸入欄，型別由「在哪一區輸入」決定。
//

import Foundation

struct DiscountEditor {
    /// 依輸入順序；升冪排序在存檔時做（`sortedForStorage`）
    var discounts: [DiscountModel]
    var newPercentageValue: String = ""
    var newAmountValue: String = ""

    init(discounts: [DiscountModel]) {
        self.discounts = discounts
    }

    /// 百分比折扣（維持輸入順序，見 `tryAddDiscount`）
    var percentageDiscounts: [DiscountModel] {
        discounts.filter { $0.type == .percentage }
    }

    /// 減額折扣（同上）
    var amountDiscounts: [DiscountModel] {
        discounts.filter { $0.type == .amount }
    }

    /// 某一區的輸入值
    func newValue(for type: DiscountType) -> String {
        type == .percentage ? newPercentageValue : newAmountValue
    }

    private mutating func clearNewValue(for type: DiscountType) {
        if type == .percentage { newPercentageValue = "" } else { newAmountValue = "" }
    }

    /// 輸入欄的錯誤訊息（空白不顯示錯誤）：須為正整數、百分比不超過 100、同一區不重複
    func validateDiscountValue(for type: DiscountType) -> String? {
        let trimmed = newValue(for: type).trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }

        guard let value = Decimal(string: trimmed), value > 0 else {
            // 請輸入有效的數值
            return String.localized("addEventInvalidValue")
        }

        let nsValue = NSDecimalNumber(decimal: value)
        let rounded = nsValue.rounding(accordingToBehavior: NSDecimalNumberHandler(
            roundingMode: .plain,
            scale: 0,
            raiseOnExactness: false,
            raiseOnOverflow: false,
            raiseOnUnderflow: false,
            raiseOnDivideByZero: false
        ))
        if nsValue.compare(rounded) != .orderedSame {
            // 折扣必須是整數
            return String.localized("addEventDiscountInteger")
        }

        if type == .percentage && value > 100 {
            // 折扣百分比不可超過 100
            return String.localized("addEventDiscountMax")
        }

        if discounts.contains(where: { $0.type == type && $0.value == value }) {
            // 此折扣已存在
            return String.localized("addEventDiscountDuplicate")
        }

        return nil
    }

    /// 輸入欄的 + 能不能按：有輸入且通過驗證（錯誤直接顯示在輸入欄下方）
    func canAddDiscount(type: DiscountType) -> Bool {
        !newValue(for: type).trimmingCharacters(in: .whitespaces).isEmpty && validateDiscountValue(for: type) == nil
    }

    /// 輸入欄的值是否與同一區既有的折扣相同
    private func isDuplicatePending(type: DiscountType) -> Bool {
        let trimmed = newValue(for: type).trimmingCharacters(in: .whitespaces)
        guard let value = Decimal(string: trimmed) else { return false }
        return discounts.contains { $0.type == type && $0.value == value }
    }

    /// 新增輸入欄的折扣；失敗回傳錯誤訊息。
    ///
    /// ⭐ **新增時不排序**，一律 append 在最後。
    /// 邊打邊排會讓剛輸入的那一列在清單裡跳來跳去；升冪排序延到儲存時做
    /// （`sortedForStorage`）。POS 的 chip 是即時計算排序，不受這裡影響。
    mutating func tryAddDiscount(type: DiscountType) -> String? {
        let trimmed = newValue(for: type).trimmingCharacters(in: .whitespaces)

        guard !trimmed.isEmpty else {
            // 請輸入數值
            return String.localized("addEventEnterValue")
        }

        if let error = validateDiscountValue(for: type) {
            return error
        }

        guard let value = Decimal(string: trimmed) else {
            // 請輸入有效的數值
            return String.localized("addEventInvalidValue")
        }

        discounts.append(DiscountModel(type: type, value: value))
        clearNewValue(for: type)
        return nil
    }

    mutating func deleteDiscount(_ discount: DiscountModel) {
        discounts.removeAll { $0.id == discount.id }
    }

    /// 存檔前：兩區各自加入還沒按 + 的輸入。與既有折扣相同時只清掉輸入欄（那個折扣本來就有，儲存結果相同）。
    /// 回傳錯誤訊息，nil 表示可以繼續
    mutating func commitPendingInputs() -> String? {
        for type in [DiscountType.percentage, .amount]
        where !newValue(for: type).trimmingCharacters(in: .whitespaces).isEmpty {
            if isDuplicatePending(type: type) {
                clearNewValue(for: type)
                continue
            }
            if let error = tryAddDiscount(type: type) {
                return error
            }
        }
        return nil
    }
}
