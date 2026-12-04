//
//  AddEventDiscountSection.swift
//  Tilli
//
//  Created by Peiyun on 2026/12/5.
//

import SwiftUI

/// 場次表單的預設折扣：百分比、減額兩區，各自列出已設定的折扣（滑動刪除）與一行輸入列
struct AddEventDiscountSection: View {
    @Binding var editor: DiscountEditor
    var focusedField: FocusState<AddEventView.FocusField?>.Binding
    /// 折扣列顯示用的幣別
    let currency: String
    /// 按 + 或鍵盤完成：回傳 true 表示新增成功
    let onAdd: (DiscountType) -> Bool

    var body: some View {
        // 百分比折扣
        Section(header: Text("discountPercentageHeader")) {
            discountRows(editor.percentageDiscounts)
            discountInputRow(type: .percentage, focus: .newPercentageDiscount, unit: "%")
        }

        // 減額折扣
        Section(header: Text("discountAmountHeader")) {
            discountRows(editor.amountDiscounts)
            discountInputRow(type: .amount, focus: .newAmountDiscount)
        }
    }

    @ViewBuilder
    private func discountRows(_ discounts: [DiscountModel]) -> some View {
        ForEach(discounts) { discount in
            Text(discount.displayText(currency: currency))
        }
        .onDelete { indexSet in
            indexSet.forEach { editor.deleteDiscount(discounts[$0]) }
        }
    }

    /// 折扣輸入列。型別由「在哪一區輸入」決定，不需要再選。
    ///
    /// `unit` 只有百分比用得到（`%`）；減額折扣不顯示幣別尾段 ——
    /// Section 標題已經說了是減額，再掛一個 `NT$` 只是雜訊。
    private func discountInputRow(
        type: DiscountType,
        focus: AddEventView.FocusField,
        unit: String? = nil
    ) -> some View {
        let canAdd = editor.canAddDiscount(type: type)

        return VStack(alignment: .leading, spacing: DesignSystem.Spacing.xxs) {
            HStack(spacing: DesignSystem.Spacing.sm) {
                // 數值
                TextField(
                    "addEventDiscountValuePlaceholder",
                    text: type == .percentage ? $editor.newPercentageValue : $editor.newAmountValue
                )
                .keyboardType(.numberPad)
                .frame(width: 80)
                .focused(focusedField, equals: focus)
                .submitLabel(.done)
                .onSubmit { if canAdd { addDiscountAction(type: type) } }

                if let unit {
                    Text(unit)
                        .foregroundColor(DesignSystem.ColorToken.muted)
                }

                Spacer()

                // + 固定在最右方，沒輸入或輸入有誤時變灰且不可按 —— 讓「要按這裡新增」一直看得見
                Button {
                    addDiscountAction(type: type)
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.title2)
                        .foregroundColor(canAdd
                                         ? DesignSystem.ColorToken.ink
                                         : DesignSystem.ColorToken.muted)
                }
                .disabled(!canAdd)
            }
            .frame(height: 36)

            // 輸入有誤（例如此折扣已存在）直接顯示在輸入欄下方，不跳提醒視窗
            if let error = editor.validateDiscountValue(for: type) {
                Text(error)
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.ColorToken.alertRed)
            }
        }
    }

    private func addDiscountAction(type: DiscountType) {
        if onAdd(type) {
            // 新增成功後把游標留在同一區，方便連續輸入
            let field: AddEventView.FocusField = type == .percentage ? .newPercentageDiscount : .newAmountDiscount
            focusedField.wrappedValue = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                focusedField.wrappedValue = field
            }
        }
    }
}
