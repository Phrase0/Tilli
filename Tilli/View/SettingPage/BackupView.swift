//
//  BackupView.swift
//  Tilli
//
//  「我的 → 備份與還原」：自動備份到 iCloud 開關（預設關）與狀態（上次備份時間與檔名）、匯出整個 App
//  （分享完成跳「匯出成功」）、從「檔案」選一個 .tilli 還原（說明自動備份與還原前備份放在哪）。
//

import SwiftUI

struct BackupView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var viewModel = BackupViewModel()
    @State private var showFileImporter = false
    @State private var deviceNameJustSaved = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.lg) {
                autoBackupCard
                exportCard
                restoreSection
            }
            .padding(DesignSystem.Spacing.md)
        }
        .background(DesignSystem.ColorToken.paper.ignoresSafeArea())
        // 備份與還原
        .navigationTitle(String.localized("backupTitle"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await viewModel.load() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await viewModel.load() } }
        }
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.tilliBackup]) { result in
            Task { await viewModel.importPickedFile(result) }
        }
        .sheet(item: $viewModel.importRequest, onDismiss: { Task { await viewModel.load() } }) { request in
            ImportFlowView(request: request)
        }
        .sheet(item: $viewModel.shareItem) { item in
            ActivityViewController(activityItems: [item.url]) { completed in
                viewModel.shareFinished(completed: completed)
            }
        }
        // 匯出前沒設定收銀裝置名稱：先填，沒填不能匯出
        // 填寫畫面完全關掉後才匯出（同時開兩個畫面時分享面板會開不出來）
        .sheet(isPresented: $viewModel.showDeviceNamePrompt, onDismiss: {
            guard deviceNameJustSaved else { return }
            deviceNameJustSaved = false
            Task { await viewModel.exportAll() }
        }) {
            DeviceNameRequiredSheet(onSaved: {
                deviceNameJustSaved = true
                viewModel.showDeviceNamePrompt = false
            }, onCancel: { viewModel.showDeviceNamePrompt = false })
        }
        // 匯出成功
        .alert("backupExportSuccess", isPresented: $viewModel.showExportSuccess) {
            Button("commonConfirm") { }
        } message: {
            // 備份檔已匯出。只能在同一個 Apple ID 的手機還原（換手機或手機遺失時用）；要給幫手請用場次的「匯出這個場次」。
            Text("backupExportSuccessMessage")
        }
        .alert(
            viewModel.errorMessage ?? "",
            isPresented: Binding(get: { viewModel.errorMessage != nil },
                                 set: { if !$0 { viewModel.errorMessage = nil } })
        ) {
            Button("commonOK", role: .cancel) { viewModel.errorMessage = nil }
        }
    }

    // MARK: - 自動備份

    private var autoBackupCard: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.xs) {
            Toggle(isOn: Binding(
                get: { viewModel.isAutoBackupEnabled },
                set: { viewModel.setAutoBackupEnabled($0) }
            )) {
                // 自動備份到 iCloud
                Text("backupAutoToggle")
                    .font(DesignSystem.Typography.body)
                    .foregroundColor(DesignSystem.ColorToken.ink)
            }
            Text(verbatim: viewModel.statusText)
                .font(DesignSystem.Typography.caption)
                .foregroundColor(DesignSystem.ColorToken.muted)
            if let fileName = viewModel.lastBackupFileName {
                Text(verbatim: fileName)
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.ColorToken.muted)
                    .textSelection(.enabled)
            }
            // App 切到背景時自動備份，保留最近 7 份。
            Text("backupAutoHint")
                .font(DesignSystem.Typography.caption)
                .foregroundColor(DesignSystem.ColorToken.muted)
        }
        .cardContainer()
    }

    // MARK: - 匯出

    private var exportCard: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
            Button {
                Task { await viewModel.requestExportAll() }
            } label: {
                HStack(spacing: DesignSystem.Spacing.xs) {
                    if viewModel.isExporting {
                        ProgressView()
                    }
                    // 匯出備份
                    ActionButtonLabel(title: "backupExport", isEnabled: !viewModel.isExporting)
                }
            }
            .buttonStyle(.plain)
            .disabled(viewModel.isExporting)
            // 產生一個 .tilli 檔，可以用 AirDrop 傳送或存到「檔案」。
            Text("backupExportHint")
                .font(DesignSystem.Typography.caption)
                .foregroundColor(DesignSystem.ColorToken.muted)
            DeviceNameSavedLabel()
        }
        .cardContainer()
    }

    // MARK: - 還原

    private var restoreSection: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
            // 從備份還原
            Text("backupRestoreSection")
                .font(DesignSystem.Typography.caption)
                .foregroundColor(DesignSystem.ColorToken.muted)
            restoreCard
        }
    }

    private var restoreCard: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
            Button {
                showFileImporter = true
            } label: {
                HStack(spacing: DesignSystem.Spacing.xs) {
                    if viewModel.isReadingPickedFile {
                        ProgressView()
                    }
                    // 從檔案選擇
                    ActionButtonLabel(title: "backupChooseFile", kind: .secondary,
                                      isEnabled: !viewModel.isReadingPickedFile)
                }
            }
            .buttonStyle(.plain)
            .disabled(viewModel.isReadingPickedFile)
            // 自動備份在「檔案」App › iCloud 雲碟 › Tilli，還原前備份在「檔案」App › 我的 iPhone › Tilli。
            Text("backupRestoreLocationHint")
                .font(DesignSystem.Typography.caption)
                .foregroundColor(DesignSystem.ColorToken.muted)
            if let fileName = viewModel.lastPreRestoreFileName {
                // 上次還原前備份：%@
                Text(verbatim: String.localized("backupLastPreRestore \(fileName)"))
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.ColorToken.muted)
                    .textSelection(.enabled)
            }
        }
        .cardContainer()
    }
}
