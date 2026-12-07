//
//  AddEventCategorySection.swift
//  Tilli
//
//  Created by Peiyun on 2026/12/5.
//

import SwiftUI

/// 場次表單的類別區：啟用中的類別（改名、拖曳排序、滑動停用或刪除）、新增類別輸入列，
/// 以及已停用類別（滑動復原或刪除；沒有停用類別時不顯示）
struct AddEventCategorySection: View {
    @Binding var editor: CategoryEditor
    var focusedField: FocusState<AddEventView.FocusField?>.Binding
    /// 點了有交易的類別：顯示「無法更改名稱」說明
    let showsEditWarning: Bool
    let canEditName: (UUID) -> Bool
    let canDelete: (UUID) -> Bool
    /// 點類別：回傳 true 時進入改名
    let onTapCategory: (UUID) -> Bool
    /// 按 +：回傳 true 表示新增成功
    let onAdd: () -> Bool
    let onDelete: (CategoryModel) -> Void
    let onDisable: (UUID) -> Void
    let onRestore: (UUID) -> Void

    var body: some View {
        // 類別
        Section(header: Text("addEventCategoryHeader")) {
            ForEach(editor.activeSortedCategories, id: \.id) { category in
                categoryRow(for: category)
                    .id(category.id)
                    .swipeActions(edge: .trailing) {
                        swipeActionsContent(for: category)
                    }
            }
            .onMove { from, to in
                editor.moveCategory(from: from, to: to)
            }

            // 新增類別：與折扣輸入列同一套規則
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.xxs) {
                HStack {
                    // 新增類別
                    TextField("addEventNewCategoryPlaceholder", text: $editor.newCategory)
                        .focused(focusedField, equals: .newCategory)
                        .submitLabel(.done)
                        // 鍵盤的完成只收起鍵盤，文字留在這一行；要新增請按旁邊的 +（儲存時也會自動補送）
                        .onSubmit { focusedField.wrappedValue = nil }

                    // + 固定在最右方，沒輸入或名稱重複時變灰且不可按
                    Button {
                        addCategoryAction()
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.title2)
                            .foregroundColor(editor.canAddCategory
                                             ? DesignSystem.ColorToken.ink
                                             : DesignSystem.ColorToken.muted)
                    }
                    .disabled(!editor.canAddCategory)
                }
                .frame(height: 36)

                // 名稱重複直接顯示在輸入欄下方，不跳提醒視窗
                if let error = editor.validateCategoryValue() {
                    Text(error)
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.ColorToken.alertRed)
                }
            }

            if showsEditWarning {
                HStack {
                    Image(systemName: "info.circle")
                        .foregroundColor(DesignSystem.ColorToken.muted)
                    // 此類別已有交易紀錄，無法更改名稱
                    Text("addEventCategoryEditWarning")
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.ColorToken.muted)
                }
            }
        }

        // 已停用類別（接在類別下方；沒有停用類別時整個 Section 不顯示）
        if !editor.disabledSortedCategories.isEmpty {
            Section(header: Text("addEventDisabledCategoryHeader")) {
                ForEach(editor.disabledSortedCategories, id: \.id) { category in
                    Text(category.name)
                        .foregroundColor(DesignSystem.ColorToken.muted)
                        .swipeActions(edge: .trailing) {
                            if canDelete(category.id) {
                                // 刪除（不用 `.destructive`：那會先播移除動畫，要確認時列會先消失再跳回）
                                Button("commonDelete") {
                                    onDelete(category)
                                }
                                .tint(DesignSystem.ColorToken.alertRed)
                            }
                            // 復原
                            Button("addEventRestore") {
                                onRestore(category.id)
                            }
                            .tint(DesignSystem.ColorToken.marketGreen)
                        }
                }
            }
        }
    }

    /// 按 + 新增：成功後游標移到下一行的新增欄並打開鍵盤，方便連續輸入
    private func addCategoryAction() {
        if onAdd() {
            focusedField.wrappedValue = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                focusedField.wrappedValue = .newCategory
            }
        }
    }

    @ViewBuilder
    private func categoryRow(for category: CategoryModel) -> some View {
        let canEdit = canEditName(category.id)
        if editor.editingCategoryID == category.id && canEdit {
            HStack {
                Image(systemName: "line.3.horizontal")
                    .foregroundColor(DesignSystem.ColorToken.muted)
                // 類別名稱
                TextField("addEventCategoryNamePlaceholder", text: Binding(
                    get: { editor.categoryName(id: category.id) },
                    set: { newValue in
                        editor.updateCategoryName(id: category.id, newName: newValue)
                    }
                ))
                .focused(focusedField, equals: .editingCategory)
                .onSubmit {
                    focusedField.wrappedValue = nil
                }
            }
        } else {
            HStack {
                Image(systemName: "line.3.horizontal")
                    .foregroundColor(DesignSystem.ColorToken.muted)
                Text(category.name)
                    .foregroundColor(canEdit ? DesignSystem.ColorToken.ink : DesignSystem.ColorToken.muted)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                if onTapCategory(category.id) {
                    focusedField.wrappedValue = .editingCategory
                }
            }
        }
    }

    /// 底下還在的商品都沒賣過：刪除、停用並列；否則只有停用
    @ViewBuilder
    private func swipeActionsContent(for category: CategoryModel) -> some View {
        if canDelete(category.id) {
            // 刪除（不用 `.destructive`：那會先播移除動畫，要確認時列會先消失再跳回）
            Button("commonDelete") {
                onDelete(category)
            }
            .tint(DesignSystem.ColorToken.alertRed)
        }
        // 停用
        Button("addEventDisable") {
            onDisable(category.id)
        }
        .tint(DesignSystem.ColorToken.muted)
    }
}
