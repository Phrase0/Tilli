//
//  ImportFlowView.swift
//  Tilli
//
//  匯入 .tilli 檔的流程視窗：選覆蓋或合併（整個 App 只能覆蓋）→（覆蓋）確認視窗 → 結果。
//  單一場次檔的場次在這台已永久刪除時，選覆蓋或合併都先問要不要重新匯入（「不要」就關閉、不寫入）。
//  從「我的 → 備份與還原」或其他 App 點開 .tilli 進來。寫入前任何一步取消都不寫入。
//  各步驟的畫面在 ImportFlowSteps.swift。
//

import SwiftUI

struct ImportFlowView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var viewModel: ImportFlowViewModel

    init(request: ImportFileRequest) {
        _viewModel = StateObject(wrappedValue: ImportFlowViewModel(decoded: request.decoded,
                                                                       sourceFileName: request.sourceFileName))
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
                } message: { _ in
                    Text(verbatim: viewModel.overwriteMessage ?? "")
                }
                .alert(
                    // 這個場次已永久刪除
                    "importPurgedTitle",
                    isPresented: $viewModel.showPurgedPrompt
                ) {
                    // 不要
                    Button("importPurgedSkip", role: .cancel) {
                        viewModel.declineReimport()
                        dismiss()
                    }
                    // 重新匯入
                    Button("importPurgedReimport") {
                        Task { await viewModel.confirmReimport() }
                    }
                } message: {
                    // 要用檔案內容重新匯入嗎？只會有檔案裡的資料。
                    Text("importPurgedMessage")
                }
                .modifier(ImportDeviceNamePrompt(viewModel: viewModel, onCancelImport: { dismiss() }))
        }
        .interactiveDismissDisabled(viewModel.isWorking)
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.step {
        case .chooseMode:
            ImportChooseModeStep(viewModel: viewModel)
        case .finished(let summary):
            ImportResultStep(summary: summary, priceRows: viewModel.priceRows,
                             noticeRows: viewModel.noticeRows) {
                dismiss()
            }
        case .failed(let error):
            ImportFailedStep(message: ImportFlowViewModel.failureMessage(error)) { dismiss() }
        }
    }

    private var isBeforeWrite: Bool {
        switch viewModel.step {
        case .chooseMode: return true
        case .finished, .failed: return false
        }
    }
}

/// 匯入前沒設定收銀裝置名稱：先填，取消就不匯入
private struct ImportDeviceNamePrompt: ViewModifier {
    @ObservedObject var viewModel: ImportFlowViewModel
    let onCancelImport: () -> Void

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $viewModel.showDeviceNamePrompt) {
                DeviceNameRequiredSheet(onSaved: { viewModel.deviceNameSaved() },
                                        onCancel: {
                                            viewModel.showDeviceNamePrompt = false
                                            viewModel.cancel()
                                            onCancelImport()
                                        })
            }
    }
}
