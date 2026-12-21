//
//  ExportEventView.swift
//  Tilli
//
//  場次 ⋯ →「匯出這個場次」：勾選要一起帶上的收款碼（預設都不勾），
//  還沒設定收銀裝置名稱時先跳出填寫。按「匯出」產生 .tilli 檔並打開分享面板；分享完成才記為「共用中」。
//

import SwiftUI

struct ExportEventView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var viewModel: ExportEventViewModel
    @State private var deviceNameJustSaved = false

    init(event: EventModel, qrCodes: [QRCodeModel]) {
        _viewModel = StateObject(wrappedValue: ExportEventViewModel(event: event, qrCodes: qrCodes))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: DesignSystem.Spacing.lg) {
                        VStack(alignment: .leading, spacing: DesignSystem.Spacing.xxs) {
                            // 要一起帶上哪些收款碼？
                            Text("exportEventQRCodeQuestion")
                                .font(DesignSystem.Typography.title2)
                                .foregroundColor(DesignSystem.ColorToken.ink)
                            // 對方匯入後，勾選的收款碼會加進他的收款碼清單。
                            Text("exportEventQRCodeHint")
                                .font(DesignSystem.Typography.caption)
                                .foregroundColor(DesignSystem.ColorToken.muted)
                        }
                        qrCodeCard
                        DeviceNameSavedLabel()
                    }
                    .padding(DesignSystem.Spacing.md)
                }

                Button {
                    Task { await viewModel.export() }
                } label: {
                    // 匯出
                    ActionButtonLabel(title: "exportEventButton", isEnabled: !viewModel.isExporting)
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isExporting)
                .padding(DesignSystem.Spacing.md)
            }
            .background(DesignSystem.ColorToken.paper.ignoresSafeArea())
            .navigationTitle(viewModel.event.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    // 取消
                    Button("commonCancel") { dismiss() }
                }
            }
            .overlay {
                if viewModel.isExporting {
                    ProgressView()
                        .padding(DesignSystem.Spacing.lg)
                        .background(DesignSystem.ColorToken.cardSurface)
                        .clipShape(RoundedRectangle(cornerRadius: DesignSystem.Radius.md))
                }
            }
            .sheet(item: $viewModel.shareItem) { item in
                ActivityViewController(activityItems: [item.url]) { completed in
                    viewModel.shareFinished(completed: completed)
                }
            }
            // 名稱填好、填寫畫面完全關掉後才匯出（同時開兩個畫面時分享面板會開不出來）
            .sheet(isPresented: $viewModel.showDeviceNamePrompt, onDismiss: {
                guard deviceNameJustSaved else { return }
                deviceNameJustSaved = false
                Task { await viewModel.export() }
            }) {
                DeviceNameRequiredSheet(onSaved: {
                    deviceNameJustSaved = true
                    viewModel.showDeviceNamePrompt = false
                }, onCancel: { viewModel.showDeviceNamePrompt = false })
            }
            // 匯出成功
            .alert("backupExportSuccess", isPresented: $viewModel.showExportSuccess) {
                Button("commonConfirm") { dismiss() }
            } message: {
                // 場次檔已匯出。在另一台手機開啟這個檔案即可匯入。
                Text("exportEventSuccessMessage")
            }
            .alert(
                viewModel.errorMessage ?? "",
                isPresented: Binding(get: { viewModel.errorMessage != nil },
                                     set: { if !$0 { viewModel.errorMessage = nil } })
            ) {
                Button("commonOK", role: .cancel) { viewModel.errorMessage = nil }
            }
        }
    }

    @ViewBuilder
    private var qrCodeCard: some View {
        if viewModel.qrCodes.isEmpty {
            // 這台還沒有收款碼
            Text("exportEventNoQRCodes")
                .font(DesignSystem.Typography.body)
                .foregroundColor(DesignSystem.ColorToken.muted)
                .cardContainer()
        } else {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                ForEach(viewModel.qrCodes) { qrCode in
                    Button {
                        viewModel.toggle(qrCode.id)
                    } label: {
                        HStack(spacing: DesignSystem.Spacing.sm) {
                            SelectionCheckmark(isOn: viewModel.isSelected(qrCode.id))
                            Text(verbatim: qrCode.name)
                                .font(DesignSystem.Typography.body)
                                .foregroundColor(DesignSystem.ColorToken.ink)
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .cardContainer()
        }
    }
}
