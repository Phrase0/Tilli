//
//  POSCheckoutFooter.swift
//  Tilli
//
//  Created by Peiyun on 2026/12/5.
//

import SwiftUI

/// 收銀頁底部：折扣 chip（百分比、減額兩區各自單選）、折扣提醒、清除鈕與結帳鈕
struct POSCheckoutFooter: View {
    /// 場次有設定折扣才顯示折扣區
    let showsDiscounts: Bool
    let percentageDiscounts: [DiscountModel]
    let amountDiscounts: [DiscountModel]
    let isSelected: (DiscountModel) -> Bool
    let onToggleDiscount: (DiscountModel) -> Void
    let discountWarning: String?
    /// 購物車小計；0 時清除鈕與結帳鈕停用
    let subtotal: Decimal
    let pricing: CartPricing
    let currency: String
    let onClear: () -> Void
    let onCheckout: () -> Void

    var body: some View {
        VStack(spacing: DesignSystem.Spacing.sm) {
            if showsDiscounts {
                discountSection
            }

            if let discountWarning {
                HStack {
                    Spacer()
                    Image(systemName: "info.circle")
                        .foregroundColor(DesignSystem.ColorToken.alertRed)
                    Text(discountWarning)
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.ColorToken.alertRed)
                }
            }

            HStack(spacing: DesignSystem.Spacing.sm) {
                Button(action: onClear) {
                    Image(systemName: "trash")
                        .font(.system(size: 16))
                        .foregroundColor(DesignSystem.ColorToken.ink)
                        .padding(DesignSystem.Spacing.md)
                        .background(DesignSystem.ColorToken.quietFill)
                        .clipShape(RoundedRectangle(cornerRadius: DesignSystem.Radius.md))
                }
                .disabled(subtotal == 0)

                Button(action: onCheckout) {
                    CheckoutButtonLabel(
                        subtotal: pricing.subtotal,
                        total: pricing.total,
                        savings: pricing.savings,
                        currency: currency
                    )
                    .padding(.horizontal, DesignSystem.Spacing.md)
                    .padding(.vertical, DesignSystem.Spacing.md)
                    .background(subtotal > 0
                                ? DesignSystem.ColorToken.buttonFilled
                                : DesignSystem.ColorToken.muted)
                    .clipShape(RoundedRectangle(cornerRadius: DesignSystem.Radius.md))
                }
                .disabled(subtotal == 0)
            }
        }
        .padding(DesignSystem.Spacing.md)
    }

    // MARK: - 折扣（兩區各自單選，可同時一個百分比 + 一個減額）

    private var discountSection: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.xs) {
            if !percentageDiscounts.isEmpty {
                discountRow(title: "discountPercentageHeader", discounts: percentageDiscounts)
            }
            if !amountDiscounts.isEmpty {
                discountRow(title: "discountAmountHeader", discounts: amountDiscounts)
            }
        }
    }

    /// 一列折扣：左邊固定標籤，右邊 chip 可水平捲動
    private func discountRow(title: LocalizedStringKey, discounts: [DiscountModel]) -> some View {
        HStack(spacing: DesignSystem.Spacing.sm) {
            Text(title)
                .font(DesignSystem.Typography.caption)
                .foregroundColor(DesignSystem.ColorToken.muted)
                .fixedSize()

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: DesignSystem.Spacing.xs) {
                    ForEach(discounts) { discount in
                        discountChip(discount)
                    }
                }
            }
        }
    }

    private func discountChip(_ discount: DiscountModel) -> some View {
        let selected = isSelected(discount)
        return Button {
            onToggleDiscount(discount)
        } label: {
            // 減額折扣顯示成 -5 而不是 NT$5 —— chip 要短，幣別由下方總計表達
            Text(DiscountCalculator.deductionText(type: discount.type, value: discount.value))
                .font(DesignSystem.Typography.caption)
                .padding(.horizontal, DesignSystem.Spacing.sm)
                .padding(.vertical, DesignSystem.Spacing.xs)
                .background(selected ? DesignSystem.ColorToken.ink : DesignSystem.ColorToken.quietFill)
                .foregroundColor(selected ? DesignSystem.ColorToken.paper : DesignSystem.ColorToken.ink)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}
