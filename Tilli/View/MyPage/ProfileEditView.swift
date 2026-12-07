//
//  ProfileEditView.swift
//  Tilli
//
//  Created by Peiyun on 2025/1/21.
//

import SwiftUI

struct ProfileEditView: View {
    @Environment(\.dismiss) private var dismiss

    /// 「我的」頁建立、與「我的」頁共用（存好後「我的」頁直接顯示新資料）
    @ObservedObject var viewModel: ProfileEditViewModel
    @State private var showingImagePicker = false

    var body: some View {
        ZStack {
            DesignSystem.ColorToken.paper
                .ignoresSafeArea()

            ScrollView {
                VStack(spacing: DesignSystem.Spacing.lg) {
                    Button {
                        showingImagePicker = true
                    } label: {
                        ZStack {
                            if let image = viewModel.displayImage {
                                Image(uiImage: image)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 120, height: 120)
                                    .clipShape(Circle())
                            } else {
                                placeholderWithCamera
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: DesignSystem.Spacing.xs) {
                        Text("profileEditNameLabel")
                            .font(DesignSystem.Typography.caption)
                            .foregroundColor(DesignSystem.ColorToken.muted)

                        TextField(String.localized("profileEditNamePlaceholder"), text: $viewModel.name)
                            .font(DesignSystem.Typography.body)
                            .padding(DesignSystem.Spacing.md)
                            .background(DesignSystem.ColorToken.cardSurface)
                            .clipShape(RoundedRectangle(cornerRadius: DesignSystem.Radius.sm))

                        if !viewModel.isNameValid && !viewModel.name.isEmpty {
                            Text("profileEditNameEmpty")
                                .font(DesignSystem.Typography.caption)
                                .foregroundColor(DesignSystem.ColorToken.alertRed)
                        }
                    }
                    .padding(.horizontal, DesignSystem.Spacing.lg)

                    if let error = viewModel.errorMessage {
                        Text(error)
                            .font(DesignSystem.Typography.caption)
                            .foregroundColor(DesignSystem.ColorToken.alertRed)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, DesignSystem.Spacing.lg)
                    }

                    Spacer(minLength: 40)

                    Button {
                        if viewModel.saveProfile() {
                            dismiss()
                        }
                    } label: {
                        HStack {
                            if viewModel.isSaving {
                                ProgressView()
                                    .tint(DesignSystem.ColorToken.onButtonFilled)
                            }
                            Text("profileEditSave")
                                .font(.system(size: 16, weight: .semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, DesignSystem.Spacing.md)
                        .background(viewModel.canSave ? DesignSystem.ColorToken.buttonFilled : DesignSystem.ColorToken.muted)
                        .foregroundColor(viewModel.canSave ? DesignSystem.ColorToken.onButtonFilled : DesignSystem.ColorToken.cardSurface)
                        .clipShape(RoundedRectangle(cornerRadius: DesignSystem.Radius.md))
                    }
                    .disabled(!viewModel.canSave)
                    .padding(.horizontal, DesignSystem.Spacing.lg)
                    .padding(.bottom, DesignSystem.Spacing.lg)
                }
            }
        }
        .navigationTitle(String.localized("profileEditEditTitle"))
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button("commonCancel") {
                    dismiss()
                }
                .disabled(viewModel.isSaving)
            }
        }
        .sheet(isPresented: $showingImagePicker) {
            CustomImagePicker(image: $viewModel.selectedImage, isPresented: $showingImagePicker)
        }
        .onAppear { viewModel.load() }
        .interactiveDismissDisabled(viewModel.isSaving)
        // 無法儲存
        .alert("saveFailedTitle", isPresented: $viewModel.showingSaveFailed) {
            Button("commonConfirm") { }
        } message: {
            // 請再試一次。
            Text("saveFailedMessage")
        }
    }

    private var placeholderWithCamera: some View {
        Circle()
            .fill(DesignSystem.ColorToken.quietFill)
            .frame(width: 120, height: 120)
            .overlay(
                VStack(spacing: DesignSystem.Spacing.xxs) {
                    Image(systemName: "camera.fill")
                        .font(.system(size: 30))
                        .foregroundColor(DesignSystem.ColorToken.muted)
                    Text("profileEditAddPhoto")
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.ColorToken.muted)
                }
            )
    }
}
