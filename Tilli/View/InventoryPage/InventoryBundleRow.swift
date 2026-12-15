//
//  InventoryBundleRow.swift
//  Tilli
//
//  Created by Peiyun on 2026/12/7.
//
//  管理商品清單的套餐／組合列（子元件，只收算好的值）：縮圖（只有套餐）、名稱（已下架標籤、整列灰）、價格、
//  成員摘要、⚠ 警告、›。點列由呼叫端包成按鈕，進套餐詳細頁。
//

import SwiftUI

struct InventoryBundleRow: View {
    let item: InventoryBundleRowItem

    var body: some View {
        HStack(spacing: DesignSystem.Spacing.sm) {
            if !item.isCombo {
                InventoryRowThumbnail(image: item.thumbnail, isDisabled: item.isDisabled)
            }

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
                if !item.summary.isEmpty {
                    Text(verbatim: item.summary)
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.ColorToken.muted)
                        .lineLimit(1)
                }
                if let warning = item.warning {
                    HStack(spacing: DesignSystem.Spacing.xxs) {
                        Image(systemName: "exclamationmark.triangle.fill")
                        Text(verbatim: warning)
                            .lineLimit(1)
                    }
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.ColorToken.alertRed)
                }
            }

            Spacer(minLength: DesignSystem.Spacing.xs)

            Text(verbatim: item.priceText)
                .font(DesignSystem.Typography.caption)
                .foregroundColor(DesignSystem.ColorToken.muted)

            InventoryRowChevron()
        }
        .padding(.horizontal, DesignSystem.Spacing.sm)
        .padding(.vertical, DesignSystem.Spacing.xs)
        .background(item.isDisabled ? DesignSystem.ColorToken.quietFill : DesignSystem.ColorToken.cardSurface)
        .contentShape(Rectangle())
    }
}
