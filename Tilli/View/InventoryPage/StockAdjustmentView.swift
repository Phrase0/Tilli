//
//  StockAdjustmentView.swift
//  Tilli
//
//  Created by Peiyun on 2026/12/7.
//
//  調整庫存頁（商品詳細頁按「調整庫存」打開，與結帳相同直接整頁、右上 ✕ 關閉）。
//  由上而下：商品與現有庫存、模式切換、輸入欄位、預覽與提示行、原因（一排 4 個）、「其他調整」輸入框的位置
//  （沒選時空著）；上面這些放不下時可以捲動。數字鍵盤（`NumericKeypad`）一直顯示，儲存在最底下。
//  輸入欄位只是顯示文字，游標一直在數字後面：增減數量「增加／減少　N 件」（鍵盤左下 ± 切換），
//  盤點「實際剩下　N 件」（鍵盤 0 佔兩格）。七個原因全部列出，方向不符的灰掉不能按。
//  「其他調整」的輸入框用系統鍵盤（會蓋住數字鍵盤與儲存，Return 收起）。
//

import SwiftUI

struct StockAdjustmentView: View {
    @StateObject private var viewModel: StockAdjustmentViewModel
    @EnvironmentObject private var productRepository: ProductRepository
    @Environment(\.dismiss) private var dismiss
    @FocusState private var isCustomReasonFocused: Bool

    /// 存檔成功（頁面關閉前）呼叫，讓上一頁重新載入
    private let onSaved: () -> Void

    /// 輸入欄位高度（兩種模式相同）
    private let fieldHeight: CGFloat = 56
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
                    reasonSection
                }
                .padding(DesignSystem.Spacing.md)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) { keypadAndSave }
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
            set: { viewModel.editor.setMode($0) }
        )) {
            // 增減數量
            Text("stockAdjustModeDelta").tag(StockAdjustmentEditor.Mode.delta)
            // 盤點實際數量
            Text("stockAdjustModeCount").tag(StockAdjustmentEditor.Mode.count)
        }
        .pickerStyle(.segmented)
    }

    /// 輸入欄位＋預覽＋提示行（提示沒有時保留一行空白）
    private var inputArea: some View {
        VStack(spacing: DesignSystem.Spacing.xs) {
            inputField
            previewLine
            Text(verbatim: viewModel.hintText ?? " ")
                .font(DesignSystem.Typography.caption)
                .foregroundColor(DesignSystem.ColorToken.alertRed)
                .frame(maxWidth: .infinity, alignment: .leading)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    /// 兩種模式同一個欄位：左邊標籤，右邊數字＋游標＋「件」
    private var inputField: some View {
        HStack(spacing: DesignSystem.Spacing.xxs) {
            Text(verbatim: viewModel.fieldLabel)
                .font(DesignSystem.Typography.body)
            Spacer()
            Group {
                if viewModel.fieldValueText.isEmpty {
                    Text(verbatim: "0")
                        .foregroundColor(DesignSystem.ColorToken.muted)
                } else {
                    Text(verbatim: viewModel.fieldValueText)
                }
            }
            .font(.system(size: 24, weight: .bold))
            .monospacedDigit()
            BlinkingCaret(isActive: !isCustomReasonFocused)
            // 件
            Text("inventoryChangeUnit")
                .font(DesignSystem.Typography.body)
                .padding(.leading, DesignSystem.Spacing.xxs)
        }
        .padding(.horizontal, DesignSystem.Spacing.sm)
        .frame(height: fieldHeight)
        .background(DesignSystem.ColorToken.quietFill)
        .clipShape(RoundedRectangle(cornerRadius: DesignSystem.Radius.sm))
        .accessibilityElement(children: .combine)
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
                        .submitLabel(.done)
                        .padding(.horizontal, DesignSystem.Spacing.sm)
                        .frame(maxHeight: .infinity)
                        .background(DesignSystem.ColorToken.quietFill)
                        .clipShape(RoundedRectangle(cornerRadius: DesignSystem.Radius.sm))
                        .focused($isCustomReasonFocused)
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
            if reason == .adjustment { isCustomReasonFocused = true }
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

    // MARK: - 數字鍵盤＋儲存（固定在最底下）

    private var keypadAndSave: some View {
        VStack(spacing: DesignSystem.Spacing.sm) {
            Divider()
            NumericKeypad(
                leadingKey: viewModel.editor.mode == .delta
                    ? .toggleSign(isEnabled: viewModel.editor.canToggleSign) : .none,
                onDigit: { digit in digit.forEach { viewModel.editor.appendDigit($0) } },
                onLeadingKey: { viewModel.editor.toggleSign() },
                onDelete: { viewModel.editor.deleteLastDigit() }
            )
            .padding(.horizontal, DesignSystem.Spacing.md)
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
            .padding(.horizontal, DesignSystem.Spacing.md)
            .padding(.bottom, DesignSystem.Spacing.sm)
        }
        .background(DesignSystem.ColorToken.cardSurface)
    }
}

/// 輸入欄位的游標：數字鍵盤輸入時閃爍；在打「其他調整」時隱藏
private struct BlinkingCaret: View {
    let isActive: Bool
    @State private var isVisible = true

    var body: some View {
        Rectangle()
            .fill(Color.accentColor)
            .frame(width: 2, height: 26)
            .opacity(isActive && isVisible ? 1 : 0)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.5).repeatForever()) { isVisible = false }
            }
            .accessibilityHidden(true)
    }
}
