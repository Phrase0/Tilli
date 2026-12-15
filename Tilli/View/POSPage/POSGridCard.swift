//
//  POSGridCard.swift
//  Tilli
//
//  Created by Peiyun on 2026/12/5.
//

import SwiftUI

/// 收銀頁格狀模式的商品卡片：上方方形圖片（右下角增減元件），下方名稱、價格、庫存。缺貨時圖片轉灰、卡片底色變淡
struct POSGridCard<Stepper: View>: View {
    let product: ProductModel
    let currency: String
    let isOutOfStock: Bool
    /// 點卡片（不加入購物車）
    let onTap: () -> Void
    @ViewBuilder let stepper: () -> Stepper

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            EntityImageView(
                imageData: product.imageData,
                contentMode: .fill
            )
            .aspectRatio(1, contentMode: .fill)
            .frame(minWidth: 0, maxWidth: .infinity)
            .clipped()
            .grayscale(isOutOfStock ? 1.0 : 0.0)
            .opacity(isOutOfStock ? 0.6 : 1.0)
            .overlay(alignment: .bottomTrailing) {
                stepper()
                    .padding(DesignSystem.Spacing.xxs)
            }

            VStack(alignment: .leading, spacing: DesignSystem.Spacing.xxs) {
                Text(product.name)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(isOutOfStock ? DesignSystem.ColorToken.muted : DesignSystem.ColorToken.ink)
                    .lineLimit(1)

                Text(MoneyHelper.format(product.price, currencyCode: currency))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(isOutOfStock ? DesignSystem.ColorToken.muted : DesignSystem.ColorToken.ink)

                OutOfStockBadge(isOutOfStock: isOutOfStock, stock: product.stock)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(DesignSystem.Spacing.xs)
        }
        .background(isOutOfStock ? DesignSystem.ColorToken.quietFill : DesignSystem.ColorToken.cardSurface)
        .clipShape(RoundedRectangle(cornerRadius: DesignSystem.Radius.sm))
        .shadow(
            color: DesignSystem.Shadow.cardColor,
            radius: DesignSystem.Shadow.cardRadius,
            x: DesignSystem.Shadow.cardX,
            y: DesignSystem.Shadow.cardY
        )
        .onTapGesture(perform: onTap)
    }
}
