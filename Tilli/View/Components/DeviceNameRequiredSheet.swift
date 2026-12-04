//
//  DeviceNameRequiredSheet.swift
//  Tilli
//
//  匯入、匯出前這台還沒設定收銀裝置名稱時跳出：沒填不能繼續，只能取消。
//  別台會看到「來自 <名稱>」，交易也記下是哪台收的。存好後呼叫 `onSaved`。
//  `DeviceNameSavedLabel`：存好後顯示「收銀裝置：<名稱>」，讓使用者知道已經存好。
//

import SwiftUI

struct DeviceNameRequiredSheet: View {
    let onSaved: () -> Void
    let onCancel: () -> Void
    @StateObject private var viewModel = DeviceNameViewModel(mode: .required)

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                // 先幫這台手機取個名字
                Text("deviceNameRequiredTitle")
                    .font(DesignSystem.Typography.title2)
                    .foregroundColor(DesignSystem.ColorToken.ink)
                // 另一台會看到「來自 這個名字」，交易也會記下是哪台收的。之後可以在「我的」修改。
                Text("deviceNameRequiredHint")
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.ColorToken.muted)
                // 例如：小明的 iPhone
                TextField(String.localized("deviceNameRequiredPlaceholder"), text: $viewModel.name)
                    .font(DesignSystem.Typography.body)
                    .padding(DesignSystem.Spacing.md)
                    .background(DesignSystem.ColorToken.cardSurface)
                    .clipShape(RoundedRectangle(cornerRadius: DesignSystem.Radius.sm))
                    .submitLabel(.done)
                    .onSubmit(save)
                Spacer()
            }
            .padding(DesignSystem.Spacing.lg)
            .background(DesignSystem.ColorToken.paper.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    // 取消
                    Button("commonCancel", action: onCancel)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    // 儲存
                    Button("profileEditSave", action: save)
                        .disabled(!viewModel.canSave)
                }
            }
        }
        .interactiveDismissDisabled()
    }

    private func save() {
        if viewModel.save() { onSaved() }
    }
}

/// 「收銀裝置：<名稱>」：設定過名稱才顯示
struct DeviceNameSavedLabel: View {
    @StateObject private var viewModel = DeviceNameViewModel(mode: .display)

    var body: some View {
        if let savedName = viewModel.savedName {
            // 收銀裝置：%@
            Label {
                Text("deviceNameSaved \(savedName)")
            } icon: {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundColor(DesignSystem.ColorToken.marketGreen)
            }
            .font(DesignSystem.Typography.caption)
            .foregroundColor(DesignSystem.ColorToken.ink)
        }
    }
}
