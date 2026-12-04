//
//  AddEventView.swift
//  Tilli
//
//  Created by Peiyun on 2025/4/23.
//

import SwiftUI

struct AddEventView: View {

    @StateObject private var viewModel: AddEventViewModel
    /// 存檔：場次與編輯後的完整類別清單
    var onSave: (EventModel, [CategoryModel]) -> Void
    /// 存檔後需要改價提醒時呼叫（表單隨即關閉，提醒由場次列表顯示）
    var onRepriceReminder: ((EventModel) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var transactionDataManager: TransactionRepository
    @EnvironmentObject var productRepository: ProductRepository
    @EnvironmentObject var bundleRepository: BundleRepository

    enum FocusField: Hashable {
        case eventName
        case newCategory
        case editingCategory
        case newPercentageDiscount
        case newAmountDiscount
    }

    @FocusState private var focusedField: FocusField?

    init(eventToEdit: EventModel? = nil, categories: [CategoryModel] = [],
         onSave: @escaping (EventModel, [CategoryModel]) -> Void,
         onRepriceReminder: ((EventModel) -> Void)? = nil) {
        self.onRepriceReminder = onRepriceReminder
        self._viewModel = StateObject(wrappedValue: AddEventViewModel(eventToEdit: eventToEdit, categories: categories))
        self.onSave = onSave
    }

    var body: some View {
        Form {
            // 場次名稱
            Section(header: Text("addEventNameHeader")) {
                // 請輸入場次名稱
                TextField("addEventNamePlaceholder", text: $viewModel.eventName)
                    .focused($focusedField, equals: .eventName)
                    .submitLabel(.next)
                    .onSubmit { focusedField = .newCategory }
                    .onChange(of: viewModel.eventName) {
                        viewModel.enforceEventNameLimit()
                    }

                HStack {
                    Text("\(viewModel.eventName.count)/\(viewModel.eventNameMaxLength)")
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(viewModel.eventNameRemainingCharacters <= 5
                                         ? DesignSystem.ColorToken.alertRed : DesignSystem.ColorToken.muted)
                }
            }

            AddEventDateSection(
                dateType: $viewModel.dateType,
                startDate: $viewModel.eventDate,
                endDate: $viewModel.endDate,
                endDateRange: viewModel.endDateRange,
                showsEditNotes: viewModel.editingEvent != nil
                    && (viewModel.transactionCount > 0 || viewModel.datesOnlyExtend),
                transactionCount: viewModel.transactionCount,
                dateViolationMessage: viewModel.dateViolation?.message,
                datesOnlyExtend: viewModel.datesOnlyExtend
            )

            // 幣別
            Picker("addEventCurrencyLabel", selection: $viewModel.selectedCurrency) {
                ForEach(Currency.allCases, id: \.self) { currency in
                    Text(currency.displayName)
                        .tag(currency.rawValue)
                }
            }
            .disabled(viewModel.isEditingWithTransaction)

            if viewModel.isEditingWithTransaction {
                HStack {
                    Image(systemName: "info.circle")
                        .foregroundColor(DesignSystem.ColorToken.muted)
                    // 此場次已有交易記錄，無法更改幣別
                    Text("addEventCurrencyLocked")
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.ColorToken.muted)
                }
            }

            AddEventCategorySection(
                editor: $viewModel.categoryEditor,
                focusedField: $focusedField,
                showsEditWarning: viewModel.showCategoryEditWarning,
                canEditName: { viewModel.canEditCategoryName(for: $0) },
                canDelete: { viewModel.canDeleteCategory($0) },
                onTapCategory: { viewModel.tapCategory(id: $0) },
                onAdd: { viewModel.addCategory() },
                onDelete: { viewModel.handleDeleteAction(for: $0) },
                onDisable: { viewModel.handleDisableAction(for: $0) },
                onRestore: { viewModel.handleRestoreAction(for: $0) }
            )

            AddEventDiscountSection(
                editor: $viewModel.discountEditor,
                focusedField: $focusedField,
                currency: viewModel.selectedCurrency,
                onAdd: { viewModel.addDiscount(type: $0) }
            )
        }
        // 新增場次 / 編輯場次
        .navigationTitle(viewModel.editingEvent == nil
                         ? String.localized("addEventTitle")
                         : String.localized("addEventEditTitle"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                if focusedDiscountType != nil {
                    Spacer()
                    // 完成 —— 只收起鍵盤。要新增請按輸入列右邊的 +
                    //（沒按 + 的輸入會在儲存時自動補送，見 validateSave）
                    Button("commonDone") {
                        focusedField = nil
                    }
                }
            }
            ToolbarItem(placement: .navigationBarLeading) {
                // 取消
                Button("commonCancel") {
                    dismiss()
                }
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                // 儲存
                Button("addEventSave") {
                    guard let event = viewModel.attemptSave() else { return }
                    onSave(event, viewModel.categoryEditor.categories)
                    if viewModel.showsRepriceReminder { onRepriceReminder?(event) }
                    dismiss()
                }
                .disabled(viewModel.isSaveDisabled)
            }
        }
        .alert(item: $viewModel.alert) { alert(for: $0) }
        .onChange(of: focusedField) { oldValue, newValue in
            if oldValue == .editingCategory {
                viewModel.endCategoryNameEditing()
            }
            if newValue == .newCategory {
                viewModel.newCategoryFieldFocused()
            }
        }
        .onAppear {
            viewModel.updateDataManagers(
                transactionDataManager: transactionDataManager,
                productRepository: productRepository,
                bundleRepository: bundleRepository
            )
            if viewModel.editingEvent == nil {
                focusedField = .eventName
            }
        }
    }

    // MARK: - Alert

    private func alert(for kind: AddEventAlertKind) -> Alert {
        switch kind {
        case .confirmRestore:
            // 確認復原 / 確定要復原此類別嗎？ / 確認 / 取消
            return Alert(
                title: Text("addEventConfirmRestoreTitle"),
                message: Text("addEventConfirmRestoreMessage"),
                primaryButton: .default(Text("commonConfirm")) { viewModel.confirmAlert(kind) },
                secondaryButton: .cancel(Text("commonCancel"))
            )
        case .confirmDisable:
            // 確認停用 / 確認 / 取消
            return Alert(
                title: Text("addEventConfirmDisableTitle"),
                message: nil,
                primaryButton: .default(Text("commonConfirm")) { viewModel.confirmAlert(kind) },
                secondaryButton: .cancel(Text("commonCancel"))
            )
        case .confirmDelete(_, let title, let message):
            // 確認刪除 / 刪除 / 取消
            return Alert(
                title: title.map { Text($0) } ?? Text("addEventConfirmDeleteTitle"),
                message: Text(message),
                primaryButton: .destructive(Text("commonDelete")) { viewModel.confirmAlert(kind) },
                secondaryButton: .cancel(Text("commonCancel"))
            )
        case .reminder(let message):
            // 提醒 / 好
            return Alert(
                title: Text("commonReminder"),
                message: Text(message),
                dismissButton: .default(Text("commonOK"))
            )
        }
    }

    // MARK: - Helper Methods

    /// 目前游標在哪一區的折扣輸入欄
    private var focusedDiscountType: DiscountType? {
        switch focusedField {
        case .newPercentageDiscount: return .percentage
        case .newAmountDiscount: return .amount
        default: return nil
        }
    }
}
