//
//  OutOfStockBadge.swift
//  Tilli
//
//  Created by Peiyun on 2026/12/5.
//

import SwiftUI

/// 收銀頁商品卡片（列表、格狀共用）的庫存標示：缺貨時紅色「無庫存」標籤，否則灰字「庫存: N」
struct OutOfStockBadge: View {
    let isOutOfStock: Bool
    let stock: Int

    var body: some View {
        if isOutOfStock {
            // 無庫存
            Text("posOutOfStock")
                .font(DesignSystem.Typography.caption)
                .foregroundColor(DesignSystem.ColorToken.alertRed)
                .padding(.horizontal, DesignSystem.Spacing.xxs)
                .padding(.vertical, 2)
                .background(DesignSystem.ColorToken.alertRed.opacity(0.1))
                .clipShape(RoundedRectangle(cornerRadius: 4))
        } else {
            // 庫存: %d
            Text("posStockCount \(stock)")
                .font(DesignSystem.Typography.caption)
                .foregroundColor(DesignSystem.ColorToken.muted)
        }
    }
}
