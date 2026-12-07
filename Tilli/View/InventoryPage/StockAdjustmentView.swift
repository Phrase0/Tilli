//
//  StockAdjustmentView.swift
//  Tilli
//
//  Created by Peiyun on 2026/12/7.
//
//  調整庫存面板（商品詳細頁按「調整庫存」打開的 sheet）。
//  兩種模式切換時內容區高度固定，面板不跳動；七個原因全部列出，方向不符的灰掉不能按。
//

import SwiftUI

struct StockAdjustmentView: View {
    @StateObject private var viewModel: StockAdjustmentViewModel
    @EnvironmentObject private var productRepository: ProductRepository
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focusedField: Field?

    /// 存檔成功（面板關閉前）呼叫，讓上一頁重新載入
    private let onSaved: () -> Void

    private enum Field { case count, customReason }

    /// 兩種模式共用的內容區高度（＋／− 按鈕 56 ＋ 預覽一行）
    private let inputHeight: CGFloat = 96
    private let reasonColumns = [GridItem(.adaptive(minimum: 88), spacing: DesignSystem.Spacing.xs)]

    init(product: ProductModel, onSaved: @escaping () -> Void) {
        _viewModel = StateObject(wrappedValue: StockAdjustmentViewModel(product: product))
        self.onSaved = onSaved
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                    modePicker
                    inputArea
                        .frame(height: inputHeight)
                    if let hint = viewModel.oversoldHint {
                        Text(hint)
                            .font(DesignSystem.Typography.caption)
                            .foregroundColor(DesignSystem.ColorToken.alertRed)
                    }
                    reasonSection
                    saveButton
                }
                .padding(DesignSystem.Spacing.md)
            }
            .background(DesignSystem.ColorToken.cardSurface)
            .navigationTitle(Text("stockAdjustTitle"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    // 取消
                    Button("commonCancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        // 提醒 / 儲存失敗的訊息 / 好
        .alert("commonReminder", isPresented: Binding(
            get: { viewModel.saveFailedMessage != nil },
            set: { if !$0 { viewModel.saveFailedMessage = nil } }
        )) {
            Button("commonOK", role: .cancel) { }
        } message: {
            Text(viewModel.saveFailedMessage ?? "")
        }
    }

    // MARK: - 模式

    private var modePicker: some View {
        Picker("stockAdjustTitle", selection: Binding(
            get: { viewModel.editor.mode },
            set: { mode in
                viewModel.editor.setMode(mode)
                focusedField = mode == .count ? .count : nil
            }
        )) {
            // 增減數量
            Text("stockAdjustModeDelta").tag(StockAdjustmentEditor.Mode.delta)
            // 盤點實際數量
            Text("stockAdjustModeCount").tag(StockAdjustmentEditor.Mode.count)
        }
        .pickerStyle(.segmented)
    }

    @ViewBuilder
    private var inputArea: some View {
        switch viewModel.editor.mode {
        case .delta:
            VStack(spacing: DesignSystem.Spacing.xs) {
                HStack(spacing: DesignSystem.Spacing.sm) {
                    // 減少一件
                    stepButton(systemImage: "minus", label: "stockAdjustDecrease",
                               isEnabled: viewModel.editor.canDecrement) { viewModel.editor.decrement() }
                    Text(verbatim: viewModel.deltaText)
                        .font(DesignSystem.Typography.display)
                        .monospacedDigit()
                        .frame(maxWidth: .infinity)
                    // 增加一件
                    stepButton(systemImage: "plus", label: "stockAdjustIncrease",
                               isEnabled: viewModel.editor.canIncrement) { viewModel.editor.increment() }
                }
                previewLine
            }
        case .count:
            VStack(spacing: DesignSystem.Spacing.xs) {
                HStack {
                    // 實際剩下
                    Text("stockAdjustCountLabel")
                        .font(DesignSystem.Typography.body)
                    Spacer()
                    TextField("0", text: Binding(
                        get: { viewModel.editor.countText },
                        set: { viewModel.editor.setCount($0) }
                    ))
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .font(.system(size: 22, weight: .semibold))
                    .focused($focusedField, equals: .count)
                    // 件
                    Text("inventoryChangeUnit")
                        .font(DesignSystem.Typography.body)
                }
                .padding(.horizontal, DesignSystem.Spacing.sm)
                .frame(height: 56)
                .background(DesignSystem.ColorToken.quietFill)
                .clipShape(RoundedRectangle(cornerRadius: DesignSystem.Radius.sm))
                previewLine
            }
        }
    }

    private var previewLine: some View {
        HStack(spacing: DesignSystem.Spacing.xs) {
            Text(verbatim: viewModel.previewText)
            if let difference = viewModel.differenceText {
                Text(verbatim: "（\(difference)）")
            }
        }
        .font(DesignSystem.Typography.caption)
        .foregroundColor(DesignSystem.ColorToken.muted)
        .frame(maxWidth: .infinity)
    }

    private func stepButton(systemImage: String, label: LocalizedStringKey, isEnabled: Bool,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 22, weight: .semibold))
                .frame(width: 56, height: 56)
                .foregroundColor(isEnabled ? DesignSystem.ColorToken.ink : DesignSystem.ColorToken.muted)
                .background(DesignSystem.ColorToken.quietFill)
                .clipShape(RoundedRectangle(cornerRadius: DesignSystem.Radius.md))
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityLabel(Text(label))
    }

    // MARK: - 原因

    private var reasonSection: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.xs) {
            // 原因
            Text("stockAdjustReasonLabel")
                .font(DesignSystem.Typography.caption)
                .foregroundColor(DesignSystem.ColorToken.muted)
            LazyVGrid(columns: reasonColumns, alignment: .leading, spacing: DesignSystem.Spacing.xs) {
                ForEach(StockAdjustmentEditor.reasonOrder, id: \.self) { reason in
                    reasonChip(reason)
                }
            }
            if viewModel.editor.reason == .adjustment && viewModel.editor.isReasonEnabled(.adjustment) {
                // 請輸入調整原因
                TextField("stockAdjustCustomReasonPlaceholder", text: $viewModel.editor.customReason)
                    .font(DesignSystem.Typography.body)
                    .padding(DesignSystem.Spacing.sm)
                    .background(DesignSystem.ColorToken.quietFill)
                    .clipShape(RoundedRectangle(cornerRadius: DesignSystem.Radius.sm))
                    .focused($focusedField, equals: .customReason)
            }
        }
    }

    private func reasonChip(_ reason: InventoryChangeReason) -> some View {
        let isEnabled = viewModel.editor.isReasonEnabled(reason)
        let isSelected = isEnabled && viewModel.editor.reason == reason
        return Button {
            viewModel.editor.selectReason(reason)
            if reason == .adjustment { focusedField = .customReason }
        } label: {
            Text(verbatim: reason.displayName)
                .font(DesignSystem.Typography.caption)
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .padding(.vertical, DesignSystem.Spacing.xs)
                .foregroundColor(isSelected ? DesignSystem.ColorToken.onButtonFilled : DesignSystem.ColorToken.ink)
                .background(isSelected ? DesignSystem.ColorToken.buttonFilled : DesignSystem.ColorToken.quietFill)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.3)
    }

    // MARK: - 儲存

    private var saveButton: some View {
        Button {
            if viewModel.save(using: productRepository) {
                onSaved()
                dismiss()
            }
        } label: {
            // 儲存
            BackupButtonLabel(title: "stockAdjustSave", isEnabled: viewModel.editor.canSave)
        }
        .buttonStyle(.plain)
        .disabled(!viewModel.editor.canSave)
    }
}
