//
//  DeviceNameEditView.swift
//  Tilli
//
//  編輯收銀裝置名稱。交易、作廢、庫存異動會記下寫入當下的名稱；留空就用裝置型號。
//

import SwiftUI

struct DeviceNameEditView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var viewModel = DeviceNameViewModel(mode: .edit)

    var body: some View {
        ZStack {
            DesignSystem.ColorToken.paper
                .ignoresSafeArea()

            VStack(alignment: .leading, spacing: DesignSystem.Spacing.xs) {
                Text("settingDeviceName")
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.ColorToken.muted)

                TextField(viewModel.deviceModel, text: $viewModel.name)
                    .font(DesignSystem.Typography.body)
                    .padding(DesignSystem.Spacing.md)
                    .background(DesignSystem.ColorToken.cardSurface)
                    .clipShape(RoundedRectangle(cornerRadius: DesignSystem.Radius.sm))

                Text("deviceNameEditHint")
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.ColorToken.muted)

                Spacer()
            }
            .padding(DesignSystem.Spacing.lg)
        }
        .navigationTitle(String.localized("settingDeviceName"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("commonSave") {
                    viewModel.save()
                    dismiss()
                }
            }
        }
    }
}
