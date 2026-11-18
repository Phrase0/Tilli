//
//  BackupView.swift
//  Tilli
//
//  「我的 → 備份與還原」：自動備份到 iCloud 開關（預設關）與狀態、匯出整個 App、
//  從備份還原（本機的還原前備份＋iCloud 備份，或從「檔案」選一個 .tilli）。
//

import SwiftUI

struct BackupView: View {
    @StateObject private var viewModel = BackupViewModel()

    @State private var shareItem: ShareFileItem?
    @State private var importRequest: ImportFileRequest?
    @State private var showFileImporter = false
    @State private var loadingEntryId: URL?
    @State private var errorMessage: String?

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
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.tilliBackup]) { result in
            switch result {
            case .success(let url):
                do {
                    importRequest = ImportFileRequest(data: try BackupFileIO.readExternal(url))
                } catch {
                    // 檔案無法讀取
                    errorMessage = String.localized("importErrorUnreadable")
                }
            case .failure:
                errorMessage = String.localized("importErrorUnreadable")
            }
        }
        .sheet(item: $importRequest, onDismiss: { Task { await viewModel.load() } }) { request in
            ImportFlowView(data: request.data)
        }
        .sheet(item: $shareItem) { item in
            ActivityViewController(activityItems: [item.url]) { _ in shareItem = nil }
        }
        .alert(
            errorMessage ?? "",
            isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
        ) {
            Button("commonOK", role: .cancel) { errorMessage = nil }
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
                do {
                    shareItem = ShareFileItem(url: try viewModel.makeExportFile())
                } catch {
                    // 匯出失敗，請再試一次
                    errorMessage = String.localized("backupExportFailed")
                }
            } label: {
                // 匯出備份
                BackupButtonLabel(title: "backupExport")
            }
            .buttonStyle(.plain)
            // 產生一個 .tilli 檔，可以用 AirDrop、LINE 傳送或存到「檔案」。
            Text("backupExportHint")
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

            if viewModel.entries.isEmpty {
                // 還沒有備份
                Text("backupRestoreEmpty")
                    .font(DesignSystem.Typography.body)
                    .foregroundColor(DesignSystem.ColorToken.muted)
                    .backupCard()
            } else {
                ForEach(viewModel.entries) { entry in
                    entryRow(entry)
                }
            }

            Button {
                showFileImporter = true
            } label: {
                // 從檔案選擇
                BackupButtonLabel(title: "backupChooseFile", kind: .secondary)
            }
            .buttonStyle(.plain)
        }
    }

    private func entryRow(_ entry: BackupViewModel.Entry) -> some View {
        Button {
            open(entry)
        } label: {
            HStack(spacing: DesignSystem.Spacing.sm) {
                VStack(alignment: .leading, spacing: DesignSystem.Spacing.xxs) {
                    Text(verbatim: DateFormatter.dateTime.string(from: entry.file.createdAt))
                        .font(DesignSystem.Typography.body)
                        .foregroundColor(DesignSystem.ColorToken.ink)
                    HStack(spacing: DesignSystem.Spacing.xs) {
                        // 這台手機／iCloud
                        Text(entry.source == .local ? "backupSourceLocal" : "backupSourceICloud")
                        if !entry.file.isDownloaded {
                            // 尚未下載
                            Text("backupNotDownloaded")
                        }
                    }
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.ColorToken.muted)
                }
                Spacer()
                if loadingEntryId == entry.id {
                    ProgressView()
                } else {
                    Image(systemName: "chevron.right")
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.ColorToken.muted)
                }
            }
            .backupCard()
        }
        .buttonStyle(.plain)
        .disabled(loadingEntryId != nil)
    }

    private func open(_ entry: BackupViewModel.Entry) {
        loadingEntryId = entry.id
        Task {
            defer { loadingEntryId = nil }
            do {
                importRequest = ImportFileRequest(data: try await viewModel.read(entry))
            } catch BackupStoreError.downloadTimedOut {
                // iCloud 下載逾時，請稍後再試
                errorMessage = String.localized("backupDownloadTimedOut")
            } catch {
                errorMessage = String.localized("importErrorUnreadable")
            }
        }
    }
}
