//
//  ImportFlowView.swift
//  Tilli
//
//  匯入 .tilli 檔的流程視窗：選覆蓋或合併 → （覆蓋）確認視窗／（合併）刪除確認清單、復原清單 → 結果。
//  從「我的 → 備份與還原」或其他 App 點開 .tilli 進來。寫入前任何一步取消都不寫入。
//  各步驟的畫面在 ImportFlowSteps.swift。
//

import SwiftUI

/// 要匯入的檔案內容（sheet(item:) 用）
struct ImportFileRequest: Identifiable {
    let id = UUID()
    let data: Data
}

struct ImportFlowView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var viewModel: ImportFlowViewModel

    init(data: Data) {
        _viewModel = StateObject(wrappedValue: ImportFlowViewModel(data: data))
    }

    var body: some View {
        NavigationStack {
            content
                .background(DesignSystem.ColorToken.paper.ignoresSafeArea())
                // 匯入備份
                .navigationTitle(String.localized("importTitle"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .navigationBarLeading) {
                        if isBeforeWrite && !viewModel.isWorking {
                            // 取消
                            Button("commonCancel") {
                                viewModel.cancel()
                                dismiss()
                            }
                        }
                    }
                }
                .overlay {
                    if viewModel.isWorking {
                        ProgressView()
                            .padding(DesignSystem.Spacing.lg)
                            .background(DesignSystem.ColorToken.cardSurface)
                            .clipShape(RoundedRectangle(cornerRadius: DesignSystem.Radius.md))
                    }
                }
                .alert(
                    // 確定要覆蓋嗎？
                    "importOverwriteConfirmTitle",
                    isPresented: Binding(
                        get: { viewModel.overwriteConfirmation != nil },
                        set: { if !$0 { viewModel.overwriteConfirmation = nil } }
                    ),
                    presenting: viewModel.overwriteConfirmation
                ) { _ in
                    // 取消
                    Button("commonCancel", role: .cancel) { viewModel.overwriteConfirmation = nil }
                    // 覆蓋
                    Button("importOverwrite", role: .destructive) {
                        Task { await viewModel.confirmOverwrite() }
                    }
                } message: { confirmation in
                    Text(verbatim: overwriteMessage(confirmation))
                }
        }
        .interactiveDismissDisabled(viewModel.isWorking)
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.step {
        case .chooseMode:
            ImportChooseModeStep(viewModel: viewModel)
        case .confirmDeletions:
            ImportDeletionsStep(viewModel: viewModel)
        case .confirmRestores:
            ImportRestoresStep(viewModel: viewModel)
        case .finished(let summary):
            ImportResultStep(summary: summary, showsDeviceNameHint: viewModel.shouldPromptDeviceName) {
                dismiss()
            }
        case .failed(let error):
            ImportFailedStep(error: error) { dismiss() }
        }
    }

    private var isBeforeWrite: Bool {
        switch viewModel.step {
        case .chooseMode, .confirmDeletions, .confirmRestores: return true
        case .finished, .failed: return false
        }
    }

    private func overwriteMessage(_ confirmation: ImportFlowViewModel.OverwriteConfirmation) -> String {
        switch confirmation {
        case .full:
            // 這台的所有場次、商品、交易、收款碼和個人資料都會換成備份的內容。
            return String.localized("importOverwriteConfirmFull")
        case let .event(title, count):
            // 這台的『%@』會換成檔案裡的版本。
            let message = String.localized("importOverwriteConfirmEvent \(title)")
            guard count > 0 else { return message }
            // 這台有 %lld 筆交易不在檔案裡，覆蓋後會消失。
            return message + "\n" + String.localized("importOverwriteLocalOnly \(count)")
        }
    }
}
