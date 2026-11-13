//
//  QRCodeEditView.swift
//  Tilli
//
//  新增或編輯一個收款碼：名稱、圖片、「設為預設」（這台）。`code` 為 nil 表示新增。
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
                        .padding(DesignSystem.Spacing.md)
                        .background(DesignSystem.ColorToken.cardSurface)
                        .clipShape(RoundedRectangle(cornerRadius: DesignSystem.Radius.sm))

                    Button {
                        viewModel.showingImagePicker = true
                    } label: {
                        imageArea
                    }
                    .buttonStyle(.plain)

                    if viewModel.code != nil {
                        Button {
                            viewModel.setDefault(in: qrCodeDataManager.qrCodes)
                        } label: {
                            // 預設／設為預設
                            Text(viewModel.isDefault ? "qrCodeDefaultTag" : "qrCodeSetDefault")
                                .font(DesignSystem.Typography.body)
                                .frame(maxWidth: .infinity)
                                .padding(DesignSystem.Spacing.md)
                                .background(DesignSystem.ColorToken.cardSurface)
                                .clipShape(RoundedRectangle(cornerRadius: DesignSystem.Radius.sm))
                        }
                        .disabled(viewModel.isDefault)
                    }
                }
                .padding(DesignSystem.Spacing.lg)
            }
        }
        // 加入收款 QR Code（新增時）／收款碼名稱（編輯時）
        .navigationTitle(viewModel.code?.name ?? String.localized("qrCodeAddTitle"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("profileEditSave") {
                    if viewModel.save(repository: qrCodeDataManager) { dismiss() }
                }
                .disabled(!viewModel.canSave)
            }
            if viewModel.code == nil {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("commonCancel") { dismiss() }
                }
            }
        }
        .onAppear { viewModel.refreshIsDefault(in: qrCodeDataManager.qrCodes) }
        .sheet(isPresented: $viewModel.showingImagePicker) {
            CustomImagePicker(image: $viewModel.selectedImage, isPresented: $viewModel.showingImagePicker)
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
