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

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.lg) {
                autoBackupCard
                exportCard
                transferCard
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
        // 要換新手機嗎？
        .alert("transferConfirmTitle", isPresented: $viewModel.showTransferConfirm) {
            // 產生換機檔
            Button("transferConfirmAction") { Task { await viewModel.exportTransfer() } }
            Button("commonCancel", role: .cancel) { }
        } message: {
            // 接下來會產生換機檔，請傳到新手機並在新手機打開。傳出後，這台的場次改由新手機管理，這台只能收銀。
            Text("transferConfirmMessage")
        }
        // 已交給新手機
        .alert("transferSuccessTitle", isPresented: $viewModel.showTransferSuccess) {
            Button("commonConfirm") { }
        } message: {
            // 請在新手機打開這個檔案。沒換成的話，可以在場次「⋯」選「改由這台管理」拿回來。
            Text("transferSuccessMessage")
        }
        // 匯出成功
        .alert("backupExportSuccess", isPresented: $viewModel.showExportSuccess) {
            Button("commonConfirm") { }
        } message: {
            // 備份檔已匯出。在另一台手機開啟這個檔案即可還原。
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
        .backupCard()
    }

    // MARK: - 匯出

    private var exportCard: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
            Button {
                Task { await viewModel.exportAll() }
            } label: {
                HStack(spacing: DesignSystem.Spacing.xs) {
                    if viewModel.isExporting {
                        ProgressView()
                    }
                    // 匯出備份
                    BackupButtonLabel(title: "backupExport", isEnabled: !viewModel.isExporting)
                }
            }
            .buttonStyle(.plain)
            .disabled(viewModel.isExporting)
            // 產生一個 .tilli 檔，可以用 AirDrop 傳送或存到「檔案」。
            Text("backupExportHint")
                .font(DesignSystem.Typography.caption)
                .foregroundColor(DesignSystem.ColorToken.muted)
        }
        .backupCard()
    }

    // MARK: - 換新手機（spec §9.6）

    private var transferCard: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
            Button {
                viewModel.showTransferConfirm = true
            } label: {
                // 換新手機
                BackupButtonLabel(title: "transferButton", kind: .secondary, isEnabled: !viewModel.isExporting)
            }
            .buttonStyle(.plain)
            .disabled(viewModel.isExporting)
            // 把所有資料和場次的管理交給新手機。交出後這台只能收銀。
            Text("transferHint")
                .font(DesignSystem.Typography.caption)
                .foregroundColor(DesignSystem.ColorToken.muted)
        }
        .backupCard()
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
                    BackupButtonLabel(title: "backupChooseFile", kind: .secondary,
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
        .backupCard()
    }
}
