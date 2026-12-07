//
//  InventoryProductRow.swift
//  Tilli
//
//  Created by Peiyun on 2026/12/7.
//
//  管理商品清單與套餐詳細頁成員的商品列（子元件，只收算好的值）：縮圖、名稱（已下架標籤、整列灰）、價格、庫存徽章、›。
//  點列由呼叫端包成按鈕，進商品詳細頁。
//

import SwiftUI

struct InventoryProductRow: View {
    let item: InventoryProductRowItem

    var body: some View {
        HStack(spacing: DesignSystem.Spacing.sm) {
            InventoryRowThumbnail(image: item.thumbnail, isDisabled: item.isDisabled)

            VStack(alignment: .leading, spacing: DesignSystem.Spacing.xxs) {
                HStack(spacing: DesignSystem.Spacing.xs) {
                    Text(verbatim: item.name)
                        .font(DesignSystem.Typography.body)
                        .fontWeight(.semibold)
                        .foregroundColor(item.isDisabled ? DesignSystem.ColorToken.muted : DesignSystem.ColorToken.ink)
                        .lineLimit(1)
                    if item.isDisabled {
                        // 已下架
                        TagLabel("bundleMemberDisabledTag", onQuietFill: true)
                    }
                }
                Text(verbatim: item.priceText)
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.ColorToken.muted)
            }

            Spacer(minLength: DesignSystem.Spacing.xs)

            HStack(spacing: DesignSystem.Spacing.xxs) {
                if item.showsLowStock {
                    Image(systemName: "exclamationmark.triangle.fill")
                }
                Text(verbatim: item.stockText)
            }
            .font(DesignSystem.Typography.caption)
            .foregroundColor(item.showsLowStock ? DesignSystem.ColorToken.alertRed : DesignSystem.ColorToken.muted)

            InventoryRowChevron()
        }
        .padding(.horizontal, DesignSystem.Spacing.sm)
        .padding(.vertical, DesignSystem.Spacing.xs)
        .background(item.isDisabled ? DesignSystem.ColorToken.quietFill : DesignSystem.ColorToken.cardSurface)
        .contentShape(Rectangle())
    }
}

/// 列上的縮圖（40×40、12 圓角）；沒有圖時是灰底相片圖示。圖片已由 VM 解碼好
struct InventoryRowThumbnail: View {
    let image: UIImage?
    let isDisabled: Bool

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Rectangle()
                    .foregroundColor(DesignSystem.ColorToken.quietFill)
                    .overlay(Image(systemName: "photo").foregroundColor(DesignSystem.ColorToken.muted))
            }
        }
        .frame(width: 40, height: 40)
        .clipShape(RoundedRectangle(cornerRadius: DesignSystem.Radius.sm))
        .grayscale(isDisabled ? 1 : 0)
        .opacity(isDisabled ? 0.6 : 1)
    }
}

/// 列尾的 ›（點列進下一頁）
struct InventoryRowChevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(DesignSystem.Typography.caption.weight(.semibold))
            .foregroundColor(DesignSystem.ColorToken.muted)
    }
}

/// 列的分組外框：16 圓角、細框；列之間有分隔線（由呼叫端放 `Divider`）
extension View {
    func inventoryRowGroup() -> some View {
        self
            .background(DesignSystem.ColorToken.cardSurface)
            .clipShape(RoundedRectangle(cornerRadius: DesignSystem.Radius.md))
            .overlay(
                RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                    .stroke(DesignSystem.Border.cardColor, lineWidth: DesignSystem.Border.cardWidth)
            )
    }
}
