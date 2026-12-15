//
//  QRCodeEditView.swift
//  Tilli
//
//  新增或編輯一個收款碼：名稱、圖片。`code` 為 nil 表示新增。
//

import SwiftUI

struct QRCodeEditView: View {

    @EnvironmentObject var qrCodeDataManager: QRCodeRepository
    @Environment(\.dismiss) private var dismiss
    @StateObject private var viewModel: QRCodeEditViewModel

    init(code: QRCodeModel?) {
        _viewModel = StateObject(wrappedValue: QRCodeEditViewModel(code: code))
    }

    var body: some View {
        ZStack {
            DesignSystem.ColorToken.paper
                .ignoresSafeArea()

            ScrollView {
                VStack(spacing: DesignSystem.Spacing.lg) {
                    // 名稱，例如 Line Pay、街口
                    TextField("qrCodeNamePlaceholder", text: $viewModel.name)
                        .font(DesignSystem.Typography.body)
                        // 別台的收款碼不能改名：文字灰色，跟其他鎖住的欄位一樣
                        .foregroundColor(viewModel.isEditable ? DesignSystem.ColorToken.ink : DesignSystem.ColorToken.muted)
                        .padding(DesignSystem.Spacing.md)
                        .background(DesignSystem.ColorToken.cardSurface)
                        .clipShape(RoundedRectangle(cornerRadius: DesignSystem.Radius.sm))
                        .disabled(!viewModel.isEditable)

                    Button {
                        viewModel.showingImagePicker = true
                    } label: {
                        imageArea
                    }
                    .buttonStyle(.plain)
                    .disabled(!viewModel.isEditable)

                    if let label = viewModel.code?.ownerLabel {
                        // 來自 %@。別台的收款碼只能使用或刪除，要修改請在那台改完再傳過來。
                        Text("ownershipQRCodeReadOnlyHint \(label)")
                            .font(DesignSystem.Typography.caption)
                            .foregroundColor(DesignSystem.ColorToken.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(DesignSystem.Spacing.lg)
            }
        }
        // 加入收款 QR Code（新增時）／收款碼名稱（編輯時）
        .navigationTitle(viewModel.code?.name ?? String.localized("qrCodeAddTitle"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if viewModel.isEditable {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("profileEditSave") {
                        if viewModel.save() { dismiss() }
                    }
                    .disabled(!viewModel.canSave)
                }
            }
            if viewModel.code == nil {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("commonCancel") { dismiss() }
                }
            }
        }
        .sheet(isPresented: $viewModel.showingImagePicker) {
            CustomImagePicker(image: $viewModel.selectedImage, isPresented: $viewModel.showingImagePicker)
        }
        .onAppear { viewModel.updateDataManagers(qrCodeRepository: qrCodeDataManager) }
        // 無法儲存
        .alert("saveFailedTitle", isPresented: $viewModel.showingSaveFailed) {
            Button("commonConfirm") { }
        } message: {
            // 請再試一次。
            Text("saveFailedMessage")
        }
    }

    private var imageArea: some View {
        ZStack {
            RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                .fill(DesignSystem.ColorToken.cardSurface)
                .frame(width: 300, height: 300)

            if let selectedImage = viewModel.selectedImage {
                Image(uiImage: selectedImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 280, height: 280)
            } else if let data = viewModel.code?.imageData {
                EntityImageView(imageData: data, contentMode: .fit)
                    .frame(width: 280, height: 280)
            } else {
                VStack(spacing: DesignSystem.Spacing.sm) {
                    Image(systemName: "plus")
                        .font(.system(size: 40))
                        .foregroundColor(DesignSystem.ColorToken.muted.opacity(0.6))
                    // 點擊選擇照片
                    Text("qrCodeAddHint")
                        .font(DesignSystem.Typography.body)
                        .foregroundColor(DesignSystem.ColorToken.muted)
                }
            }
        }
    }
}
