//
//  QRCodeListView.swift
//  Tilli
//
//  收款碼清單：新增、拖曳排序、滑動刪除、點進編輯；★ 標示這台的預設。
//

import SwiftUI

struct QRCodeListView: View {

    @EnvironmentObject var qrCodeDataManager: QRCodeRepository
    @StateObject private var viewModel = QRCodeListViewModel()
    /// 排序模式（只影響畫面：顯示拖曳把手）
    @State private var editMode: EditMode = .inactive

    var body: some View {
        ZStack {
            DesignSystem.ColorToken.paper
                .ignoresSafeArea()

            if qrCodeDataManager.qrCodes.isEmpty {
                VStack(spacing: DesignSystem.Spacing.sm) {
                    Image(systemName: "qrcode")
                        .font(.system(size: 60))
                        .foregroundColor(DesignSystem.ColorToken.muted.opacity(0.4))
                    // 加入收款 QR Code
                    Text("qrCodeAddTitle")
                        .font(DesignSystem.Typography.body)
                        .foregroundColor(DesignSystem.ColorToken.muted)
                }
            } else {
                List {
                    ForEach(qrCodeDataManager.qrCodes) { code in
                        NavigationLink {
                            QRCodeEditView(code: code)
                        } label: {
                            row(code)
                        }
                        .listRowBackground(DesignSystem.ColorToken.cardSurface)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                viewModel.pendingDelete = code
                            } label: {
                                // 刪除
                                Text("commonDelete")
                            }
                        }
                    }
                    .onMove { source, destination in
                        viewModel.move(from: source, to: destination, repository: qrCodeDataManager)
                    }
                }
                .scrollContentBackground(.hidden)
                .environment(\.editMode, $editMode)
            }
        }
        // 我的收款碼
        .navigationTitle("qrCodeListTitle")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                HStack {
                    if qrCodeDataManager.qrCodes.count >= 2 {
                        // 排序（與管理商品的排序按鈕同一個 icon）；排序中再按一次結束
                        Button {
                            editMode = editMode.isEditing ? .inactive : .active
                        } label: {
                            Image(systemName: editMode.isEditing ? "checkmark" : "arrow.up.arrow.down")
                        }
                        .accessibilityLabel(Text("inventoryReorderButton"))
                    }
                    Button {
                        viewModel.showingNewCode = true
                    } label: {
                        // 新增收款碼
                        Image(systemName: "plus")
                            .accessibilityLabel(Text("qrCodeAdd"))
                    }
                }
            }
        }
        .sheet(isPresented: $viewModel.showingNewCode) {
            NavigationStack {
                QRCodeEditView(code: nil)
            }
        }
        .onAppear {
            qrCodeDataManager.load()
            viewModel.refreshDefault()
        }
        // 確定要刪除此收款碼嗎？
        .alert("qrCodeDeleteAlert", isPresented: Binding(
            get: { viewModel.pendingDelete != nil },
            set: { if !$0 { viewModel.pendingDelete = nil } }
        )) {
            // 取消
            Button("commonCancel", role: .cancel) { viewModel.pendingDelete = nil }
            // 刪除
            Button("commonDelete", role: .destructive) {
                viewModel.confirmDelete(repository: qrCodeDataManager)
            }
        } message: {
            // 刪除後將無法復原
            Text("qrCodeDeleteMessage")
        }
    }

    private func row(_ code: QRCodeModel) -> some View {
        HStack(spacing: DesignSystem.Spacing.md) {
            EntityImageView(imageData: code.imageData, contentMode: .fit)
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: DesignSystem.Radius.sm))

            Text(verbatim: code.name)
                .font(DesignSystem.Typography.body)
                .foregroundColor(DesignSystem.ColorToken.ink)

            Spacer()

            if viewModel.isDefault(code, in: qrCodeDataManager.qrCodes) {
                // 預設
                Label {
                    Text("qrCodeDefaultTag")
                } icon: {
                    Image(systemName: "star.fill")
                }
                .font(DesignSystem.Typography.caption)
                .foregroundColor(DesignSystem.ColorToken.muted)
            }
        }
    }
}
