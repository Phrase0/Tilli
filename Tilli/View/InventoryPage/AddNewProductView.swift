//
//  AddNewProductView.swift
//  Tilli
//
//  Created by Peiyun on 2025/7/3.
//
import SwiftUI

struct AddNewProductView: View {

    @EnvironmentObject var productRepository: ProductRepository
    @Environment(\.dismiss) private var dismiss
    @StateObject private var viewModel: AddNewProductViewModel

    enum FocusField: Hashable {
        case name
        case price
        case quantity
    }

    @FocusState private var focusedField: FocusField?

    var onSave: (() -> Void)?
    /// 存檔成功且需要改價提醒時呼叫（表單隨即關閉，提醒由上一頁顯示）
    var onRepriceReminder: (() -> Void)?

    /// `event`、`categories`、`products`、`transactionIndex` 都由場次工作區從 `EventDataSource` 傳入
    init(event: EventModel,
         categories: [CategoryModel],
         products: [ProductModel],
         transactionIndex: TransactionIndex,
         productToEdit: ProductModel? = nil,
         onSave: (() -> Void)? = nil,
         onRepriceReminder: (() -> Void)? = nil) {

        _viewModel = StateObject(wrappedValue: AddNewProductViewModel(
            event: event,
            categories: categories,
            products: products,
            transactionIndex: transactionIndex,
            productToEdit: productToEdit
        ))
        self.onSave = onSave
        self.onRepriceReminder = onRepriceReminder
    }

    var body: some View {
        Form {
            // MARK: - 商品圖片（最上方）
            Section(header: Text("addProductSectionImage")) {
                ZStack {
                    RoundedRectangle(cornerRadius: DesignSystem.Radius.sm)
                        .stroke(style: StrokeStyle(lineWidth: 1, dash: [5]))
                        .foregroundColor(DesignSystem.ColorToken.muted.opacity(0.4))
                        .aspectRatio(1, contentMode: .fit)

                    if let image = viewModel.image {
                        Image(uiImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .clipped()
                            .cornerRadius(DesignSystem.Radius.sm)
                            .overlay(
                                RoundedRectangle(cornerRadius: DesignSystem.Radius.sm)
                                    .stroke(DesignSystem.Border.cardColor, lineWidth: DesignSystem.Border.cardWidth)
                            )
                            .overlay(
                                VStack {
                                    Spacer()
                                    HStack {
                                        Spacer()
                                        Image(systemName: "camera.fill")
                                            .foregroundColor(DesignSystem.ColorToken.onButtonFilled)
                                            .background(Circle().fill(DesignSystem.ColorToken.buttonFilled))
                                            .font(DesignSystem.Typography.caption)
                                            .padding(DesignSystem.Spacing.xxs)
                                            .padding(.trailing, DesignSystem.Spacing.xs)
                                            .padding(.bottom, DesignSystem.Spacing.xs)
                                    }
                                }
                            )
                    } else {
                        VStack(spacing: DesignSystem.Spacing.xxs) {
                            Image(systemName: "camera")
                                .font(.title2)
                                .foregroundColor(DesignSystem.ColorToken.muted)
                            Text("addProductUploadImage")
                                .foregroundColor(DesignSystem.ColorToken.muted)
                                .font(DesignSystem.Typography.caption)
                        }
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    viewModel.selectImage()
                }
            }

            // MARK: - 產品名稱
            Section(header: Text("addProductSectionName")) {
                TextField("addProductNamePlaceholder", text: $viewModel.name)
                    .focused($focusedField, equals: .name)
                    .submitLabel(.next)
                    .onSubmit { focusedField = .price }
                    .disabled(viewModel.isNameAndCategoryLocked)
                    .foregroundColor(viewModel.isNameAndCategoryLocked ? DesignSystem.ColorToken.muted : DesignSystem.ColorToken.ink)
                    .onChange(of: viewModel.name) {
                        viewModel.enforceProductNameLimit()
                    }

                if !viewModel.isNameAndCategoryLocked {
                    HStack {
                        Text("\(viewModel.name.count)/\(viewModel.productNameMaxLength)")
                            .font(DesignSystem.Typography.caption)
                            .foregroundColor(viewModel.productNameRemainingCharacters <= 5 ? DesignSystem.ColorToken.alertRed : DesignSystem.ColorToken.muted)
                    }
                }
            }

            // MARK: - 價格
            Section(header: Text("addProductSectionPrice")) {
                TextField(viewModel.pricePlaceholder, text: $viewModel.price)
                    .keyboardType(viewModel.supportsDecimal ? .decimalPad : .numberPad)
                    .focused($focusedField, equals: .price)
                    .onChange(of: viewModel.price) {
                        let validatedPrice = viewModel.validateAndFormatPrice(viewModel.price)
                        if validatedPrice != viewModel.price {
                            viewModel.price = validatedPrice
                        }
                    }

                if viewModel.shouldShowPriceHint {
                    Text(viewModel.priceHintText)
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.ColorToken.alertRed)
                }
            }

            // MARK: - 庫存數量
            Section(header: Text("addProductSectionStock")) {
                TextField("addProductStockPlaceholder", text: $viewModel.stockEditor.quantity)
                    .keyboardType(.numberPad)
                    .focused($focusedField, equals: .quantity)
                    .onChange(of: viewModel.stockEditor.quantity) {
                        let validatedQuantity = viewModel.stockEditor.formatQuantity(viewModel.stockEditor.quantity)
                        if validatedQuantity != viewModel.stockEditor.quantity {
                            viewModel.stockEditor.quantity = validatedQuantity
                        }
                        viewModel.stockEditor.updateDefaultReasonIfNeeded()
                    }

                if viewModel.stockEditor.shouldShowOversoldHint {
                    Text("addProductOversoldStockHint \(-viewModel.stockEditor.originalStock)")
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.ColorToken.alertRed)
                }

                if viewModel.stockEditor.shouldShowStockHint {
                    // 最多可輸入 9 位數
                    Text("addProductStockHint")
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.ColorToken.alertRed)
                }

                if viewModel.stockEditor.shouldShowReasonPicker {
                    Picker("addProductReasonLabel", selection: $viewModel.stockEditor.reason) {
                        ForEach(viewModel.stockEditor.availableReasons, id: \.self) { reason in
                            Text(reason.displayName).tag(reason)
                        }
                    }

                    if viewModel.stockEditor.reason == .adjustment {
                        TextField("addProductCustomReasonPlaceholder", text: $viewModel.stockEditor.customReason)
                    }

                    HStack {
                        Image(systemName: "info.circle")
                            .foregroundColor(DesignSystem.ColorToken.muted)
                        Text("addProductStockChangeInfo \(viewModel.stockEditor.originalStock) \(Int(viewModel.stockEditor.quantity) ?? 0) \(viewModel.stockEditor.stockDeltaText)")
                            .font(DesignSystem.Typography.caption)
                            .foregroundColor(DesignSystem.ColorToken.muted)
                    }
                }
            }

            // MARK: - 類別
            Section(header: Text("addProductSectionCategory")) {
                Menu {
                    ForEach(viewModel.sortedCategories, id: \.id) { category in
                        Button {
                            viewModel.selectedCategoryID = category.id
                        } label: {
                            HStack {
                                Text(category.name)
                                if viewModel.selectedCategoryID == category.id {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                }
                label: {
                    HStack {
                        Text(viewModel.selectedCategoryLabel)
                            .foregroundColor(viewModel.isNameAndCategoryLocked ? DesignSystem.ColorToken.muted : DesignSystem.ColorToken.ink)
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down")
                            .font(DesignSystem.Typography.caption)
                            .foregroundColor(DesignSystem.ColorToken.muted)
                    }
                }
                .disabled(viewModel.isNameAndCategoryLocked)

                if viewModel.isNameAndCategoryLocked {
                    HStack {
                        Image(systemName: "info.circle")
                            .foregroundColor(DesignSystem.ColorToken.alertRed)
                        Text("addProductTransactionRestriction")
                            .font(DesignSystem.Typography.caption)
                            .foregroundColor(DesignSystem.ColorToken.alertRed)
                    }
                }
            }
        }
        .navigationTitle(viewModel.editingProduct == nil
            ? String.localized("addProductNavTitleNew")
            : String.localized("addProductNavTitleEdit"))
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                if focusedField == .price || focusedField == .quantity {
                    Spacer()
                    Button("commonDone") {
                        if focusedField == .price {
                            focusedField = .quantity
                        } else {
                            focusedField = nil
                        }
                    }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("addProductSave") {
                    if viewModel.save(using: productRepository) {
                        onSave?()
                        if viewModel.showsRepriceReminder { onRepriceReminder?() }
                        dismiss()
                    }
                }
                .disabled(!viewModel.isValid || viewModel.sortedCategories.isEmpty)
            }
        }
        .alert("addProductValidationError", isPresented: $viewModel.showValidationError) {
            Button("commonConfirm", role: .cancel) { }
        }
        .alert("addProductDuplicateNameTitle", isPresented: $viewModel.showDuplicateNameAlert) {
            Button("commonConfirm", role: .cancel) { }
        } message: {
            Text(viewModel.duplicateNameMessage)
        }
        .alert("commonReminder", isPresented: $viewModel.showSaveFailedAlert) {
            Button("commonConfirm", role: .cancel) { }
        } message: {
            Text(viewModel.saveFailedMessage)
        }
        .sheet(isPresented: $viewModel.showImagePicker) {
            CustomImagePicker(image: $viewModel.image, isPresented: $viewModel.showImagePicker)
        }
        .onAppear {
            viewModel.ensureValidCategorySelection()
            viewModel.clearImageTempState()

            if viewModel.editingProduct == nil {
                focusedField = .name
            }
        }
    }
}
