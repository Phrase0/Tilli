//
//  POSProductCard.swift
//  Tilli
//
//  Created by Peiyun on 2026/12/5.
//

import SwiftUI

/// 收銀頁列表模式的商品卡片：左邊圖片，右邊名稱、價格、庫存與增減元件。缺貨時圖片轉灰、卡片底色變淡
struct POSProductCard<Stepper: View>: View {
    let product: ProductModel
    let currency: String
    let isOutOfStock: Bool
    /// 點卡片（不加入購物車）
    let onTap: () -> Void
    @ViewBuilder let stepper: () -> Stepper

    var body: some View {
        HStack(alignment: .center, spacing: DesignSystem.Spacing.sm) {
            EntityImageView(
                imageData: product.imageData,
                contentMode: .fill
            )
            .frame(width: 70, height: 70)
            .clipShape(RoundedRectangle(cornerRadius: DesignSystem.Radius.sm))
            .grayscale(isOutOfStock ? 1.0 : 0.0)
            .opacity(isOutOfStock ? 0.6 : 1.0)

            VStack(alignment: .leading, spacing: DesignSystem.Spacing.xs) {
                Text(product.name)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(isOutOfStock ? DesignSystem.ColorToken.muted : DesignSystem.ColorToken.ink)
                    .lineLimit(1)

                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(MoneyHelper.format(product.price, currencyCode: currency))
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(isOutOfStock ? DesignSystem.ColorToken.muted : DesignSystem.ColorToken.ink)

                        OutOfStockBadge(isOutOfStock: isOutOfStock, stock: product.stock)
                    }

                    Spacer()

                    stepper()
                }
            }
        }
        .padding(DesignSystem.Spacing.sm)
        .background(isOutOfStock ? DesignSystem.ColorToken.quietFill : DesignSystem.ColorToken.cardSurface)
        .clipShape(RoundedRectangle(cornerRadius: DesignSystem.Radius.sm))
        .shadow(
            color: DesignSystem.Shadow.cardColor,
            radius: DesignSystem.Shadow.cardRadius,
            x: DesignSystem.Shadow.cardX,
            y: DesignSystem.Shadow.cardY
        )
        .padding(.horizontal, DesignSystem.Spacing.md)
        .onTapGesture(perform: onTap)
    }
}
