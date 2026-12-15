//
//  QRCodeListView.swift
//  Tilli
//
//  收款碼清單：新增、拖曳排序、滑動刪除、點進編輯。排在最上面的是新場次電子支付預設顯示的收款碼。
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

            if viewModel.qrCodes.isEmpty {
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
                    ForEach(viewModel.qrCodes) { code in
                        NavigationLink {
                            QRCodeEditView(code: code)
                        } label: {
                            row(code)
                        }
                        .listRowBackground(DesignSystem.ColorToken.cardSurface)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            // 不用 `.destructive`：那會先播移除動畫，列會先消失再跳回，才跳出確認視窗
                            Button {
                                viewModel.pendingDelete = code
                            } label: {
                                // 刪除
                                Text("commonDelete")
                            }
                            .tint(DesignSystem.ColorToken.alertRed)
                        }
                    }
                    .onMove { source, destination in
                        viewModel.move(from: source, to: destination)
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
                    if viewModel.canReorder {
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
        .sheet(isPresented: $viewModel.showingNewCode, onDismiss: viewModel.load) {
            NavigationStack {
                QRCodeEditView(code: nil)
            }
        }
        .onAppear {
            viewModel.updateDataManagers(qrCodeRepository: qrCodeDataManager)
            viewModel.load()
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
                viewModel.confirmDelete()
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

            VStack(alignment: .leading, spacing: DesignSystem.Spacing.xxs) {
                Text(verbatim: code.name)
                    .font(DesignSystem.Typography.body)
                    .foregroundColor(DesignSystem.ColorToken.ink)
                if let label = code.ownerLabel {
                    TagLabel(verbatim: label)
                }
            }

            Spacer()
        }
    }
}
