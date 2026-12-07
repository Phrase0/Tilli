//
//  SearchField.swift
//  Tilli
//
//  Created by Peiyun on 2026/12/7.
//
//  搜尋框（場次頁、管理商品頁共用）：放大鏡、輸入框、有文字時顯示清除鈕。外距由呼叫端決定。
//

import SwiftUI

struct SearchField: View {
    /// 輸入框的提示文字（已在地化）
    let prompt: String
    @Binding var text: String
    /// 呼叫端要控制鍵盤時傳入（例如捲動時收起）
    var isFocused: FocusState<Bool>.Binding?

    var body: some View {
        HStack(spacing: DesignSystem.Spacing.xs) {
            Image(systemName: "magnifyingglass")
                .foregroundColor(DesignSystem.ColorToken.muted)

            field
                .font(DesignSystem.Typography.body)

            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(DesignSystem.ColorToken.muted)
                }
            }
        }
        .padding(.horizontal, DesignSystem.Spacing.sm)
        .padding(.vertical, DesignSystem.Spacing.xs)
        .background(DesignSystem.ColorToken.quietFill)
        .clipShape(RoundedRectangle(cornerRadius: DesignSystem.Radius.sm))
    }

    @ViewBuilder
    private var field: some View {
        if let isFocused {
            TextField(prompt, text: $text).focused(isFocused)
        } else {
            TextField(prompt, text: $text)
        }
    }
}
