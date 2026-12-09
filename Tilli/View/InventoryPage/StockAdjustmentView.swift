//
//  StockAdjustmentView.swift
//  Tilli
//
//  Created by Peiyun on 2026/12/7.
//
//  調整庫存頁（商品詳細頁按「調整庫存」打開，與結帳相同直接整頁、右上 ✕ 關閉）。
//  由上而下位置固定：商品與現有庫存、模式切換、輸入區（含預覽與提示行）、原因（一排 4 個）、
//  「其他調整」輸入框的位置（沒選時空著）；儲存釘在底部，有鍵盤時在鍵盤上方。
//  增減數量：＋／− 一次 1 件；點中間的數字跳數字鍵盤直接打件數（打開時全選），鍵盤上方 ± 切換正負。
//  七個原因全部列出，方向不符的灰掉不能按。
//

import SwiftUI

struct StockAdjustmentView: View {
    @StateObject private var viewModel: StockAdjustmentViewModel
    @EnvironmentObject private var productRepository: ProductRepository
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focusedField: Field?

    /// 存檔成功（頁面關閉前）呼叫，讓上一頁重新載入
    private let onSaved: () -> Void

    private enum Field { case delta, count, customReason }

    /// 兩種模式共用的輸入區高度（＋／− 按鈕 56 ＋ 預覽一行 ＋ 超賣提示一行）
    private let inputHeight: CGFloat = 104
    /// 「其他調整」輸入框的高度（沒選時保留同樣的空白）
    private let customReasonHeight: CGFloat = 44
    private let reasonColumns = Array(repeating: GridItem(.flexible(), spacing: DesignSystem.Spacing.xs), count: 4)

    init(product: ProductModel, onSaved: @escaping () -> Void) {
        _viewModel = StateObject(wrappedValue: StockAdjustmentViewModel(product: product))
        self.onSaved = onSaved
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                    productHeader
                    modePicker
                    inputArea
                        .frame(height: inputHeight, alignment: .top)
                    reasonSection
                }
                .padding(DesignSystem.Spacing.md)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) { saveBar }
            .background(DesignSystem.ColorToken.cardSurface)
            .navigationTitle(Text("stockAdjustTitle"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .foregroundColor(DesignSystem.ColorToken.muted)
                    }
                    // 關閉
                    .accessibilityLabel(Text("commonClose"))
                }
                ToolbarItemGroup(placement: .keyboard) {
                    if focusedField == .delta {
                        Button { viewModel.editor.toggleSign() } label: {
                            Text(verbatim: "±")
                                .font(.system(size: 20, weight: .semibold))
                        }
                        .disabled(!viewModel.editor.canToggleSign)
                        // 切換正負
                        .accessibilityLabel(Text("stockAdjustToggleSign"))
                    }
                    Spacer()
                    // 完成 —— 收起鍵盤（數字鍵盤沒有 Return）
                    Button("commonDone") { focusedField = nil }
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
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

    // MARK: - 商品與現有庫存（整頁蓋住詳細頁，這裡再顯示一次）

    private var productHeader: some View {
        HStack(spacing: DesignSystem.Spacing.sm) {
            InventoryRowThumbnail(image: viewModel.thumbnail, isDisabled: false)
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.xxs) {
                Text(verbatim: viewModel.productName)
                    .font(DesignSystem.Typography.body)
                    .fontWeight(.semibold)
                    .lineLimit(1)
                // 現有庫存
                Text("inventoryChangeCurrentStock")
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.ColorToken.muted)
            }
            Spacer()
            HStack(alignment: .firstTextBaseline, spacing: DesignSystem.Spacing.xxs) {
                Text(verbatim: viewModel.currentStockText)
                    .font(DesignSystem.Typography.title1)
                    .monospacedDigit()
                    .foregroundColor(viewModel.isCurrentStockNegative ? DesignSystem.ColorToken.alertRed : DesignSystem.ColorToken.ink)
                // 件
                Text("inventoryChangeUnit")
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.ColorToken.muted)
            }
        }
        .padding(DesignSystem.Spacing.sm)
        .background(DesignSystem.ColorToken.paper)
        .clipShape(RoundedRectangle(cornerRadius: DesignSystem.Radius.md))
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

    /// 輸入（＋／− 或實際數量）＋預覽＋超賣提示；提示沒有時保留一行空白
    private var inputArea: some View {
        VStack(spacing: DesignSystem.Spacing.xs) {
            switch viewModel.editor.mode {
            case .delta:
                HStack(spacing: DesignSystem.Spacing.sm) {
                    // 減少一件
                    stepButton(systemImage: "minus", label: "stockAdjustDecrease",
                               isEnabled: viewModel.editor.canDecrement) { viewModel.editor.decrement() }
                    deltaField
                    // 增加一件
                    stepButton(systemImage: "plus", label: "stockAdjustIncrease",
                               isEnabled: viewModel.editor.canIncrement) { viewModel.editor.increment() }
                }
            case .count:
                HStack {
                    // 實際剩下
                    Text("stockAdjustCountLabel")
                        .font(DesignSystem.Typography.body)
                    Spacer()
                    TextField(text: Binding(
                        get: { viewModel.editor.countText },
                        set: { viewModel.editor.setCount($0) }
                    ), prompt: Text(verbatim: "0")) {
                        // 實際剩下
                        Text("stockAdjustCountLabel")
                    }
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
            }
            previewLine
            Text(verbatim: viewModel.hintText ?? " ")
                .font(DesignSystem.Typography.caption)
                .foregroundColor(DesignSystem.ColorToken.alertRed)
                .frame(maxWidth: .infinity, alignment: .leading)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    /// 增減的數字：正負號＋可直接輸入的件數
    private var deltaField: some View {
        HStack(spacing: 2) {
            Text(verbatim: viewModel.editor.isDeltaNegative ? "−" : "+")
            TextField(text: Binding(
                get: { viewModel.editor.deltaMagnitudeText },
                set: { viewModel.editor.setDeltaMagnitude($0) }
            ), prompt: Text(verbatim: "0")) {
                // 增減數量
                Text("stockAdjustModeDelta")
            }
            .keyboardType(.numberPad)
            .focused($focusedField, equals: .delta)
            .fixedSize()
        }
        .font(DesignSystem.Typography.display)
        .monospacedDigit()
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { focusedField = .delta }
        // 數字鍵盤的欄位開始編輯時全選，直接打就取代原本的數字
        .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { note in
            guard let field = note.object as? UITextField, field.keyboardType == .numberPad else { return }
            DispatchQueue.main.async { field.selectAll(nil) }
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
            // 「其他調整」的輸入框：位置一直保留，沒選時空著
            Group {
                if viewModel.editor.reason == .adjustment && viewModel.editor.isReasonEnabled(.adjustment) {
                    // 請輸入調整原因
                    TextField("stockAdjustCustomReasonPlaceholder", text: $viewModel.editor.customReason)
                        .font(DesignSystem.Typography.body)
                        .padding(.horizontal, DesignSystem.Spacing.sm)
                        .frame(maxHeight: .infinity)
                        .background(DesignSystem.ColorToken.quietFill)
                        .clipShape(RoundedRectangle(cornerRadius: DesignSystem.Radius.sm))
                        .focused($focusedField, equals: .customReason)
                } else {
                    Color.clear
                }
            }
            .frame(height: customReasonHeight)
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
                .minimumScaleFactor(0.8)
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

    // MARK: - 儲存（釘在底部）

    private var saveBar: some View {
        VStack(spacing: 0) {
            Divider()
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
            .padding(DesignSystem.Spacing.md)
        }
        .background(DesignSystem.ColorToken.cardSurface)
    }
}
