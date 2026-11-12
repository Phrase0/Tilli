//
//  QRCodeEditView.swift
//  Tilli
//
//  新增或編輯一個付款碼：名稱、圖片、「設為預設」（這台）。`code` 為 nil 表示新增。
//

import SwiftUI

struct QRCodeEditView: View {

    let code: QRCodeModel?
    @ObservedObject var viewModel: QRCodeListViewModel

    @EnvironmentObject var qrCodeDataManager: QRCodeRepository
    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var selectedImage: UIImage?
    @State private var showingImagePicker = false

    init(code: QRCodeModel?, viewModel: QRCodeListViewModel) {
        self.code = code
        self.viewModel = viewModel
        _name = State(initialValue: code?.name ?? "")
    }

    private var hasImage: Bool { selectedImage != nil || code?.imageData != nil }
    private var canSave: Bool {
        hasImage && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        ZStack {
            DesignSystem.ColorToken.paper
                .ignoresSafeArea()

            ScrollView {
                VStack(spacing: DesignSystem.Spacing.lg) {
                    // 名稱
                    // 例如 Line Pay、街口
                    TextField("qrCodeNamePlaceholder", text: $name)
                        .font(DesignSystem.Typography.body)
                        .padding(DesignSystem.Spacing.md)
                        .background(DesignSystem.ColorToken.cardSurface)
                        .clipShape(RoundedRectangle(cornerRadius: DesignSystem.Radius.sm))

                    Button {
                        showingImagePicker = true
                    } label: {
                        imageArea
                    }
                    .buttonStyle(.plain)

                    if let code {
                        Button {
                            viewModel.setDefault(code)
                        } label: {
                            // 設為預設
                            Text(viewModel.isDefault(code, in: qrCodeDataManager.qrCodes) ? "qrCodeDefaultTag" : "qrCodeSetDefault")
                                .font(DesignSystem.Typography.body)
                                .frame(maxWidth: .infinity)
                                .padding(DesignSystem.Spacing.md)
                                .background(DesignSystem.ColorToken.cardSurface)
                                .clipShape(RoundedRectangle(cornerRadius: DesignSystem.Radius.sm))
                        }
                        .disabled(viewModel.isDefault(code, in: qrCodeDataManager.qrCodes))
                    }
                }
                .padding(DesignSystem.Spacing.lg)
            }
        }
        .navigationTitle(code?.name ?? String.localized("qrCodeAddTitle"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("profileEditSave") {
                    viewModel.save(existing: code, name: name, image: selectedImage, repository: qrCodeDataManager)
                    viewModel.showingNewCode = false
                    dismiss()
                }
                .disabled(!canSave)
            }
            if code == nil {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("commonCancel") {
                        viewModel.showingNewCode = false
                    }
                }
            }
        }
        .sheet(isPresented: $showingImagePicker) {
            CustomImagePicker(image: $selectedImage, isPresented: $showingImagePicker)
        }
    }

    private var imageArea: some View {
        ZStack {
            RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                .fill(DesignSystem.ColorToken.cardSurface)
                .frame(width: 300, height: 300)

            if let selectedImage {
                Image(uiImage: selectedImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 280, height: 280)
            } else if let data = code?.imageData {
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
