//
//  EPaymentView.swift
//  Tilli
//
//  Created by Peiyun on 2025/7/22.
//

import SwiftUI
import Foundation

struct EPaymentView: View {

    @EnvironmentObject var transactionDataManager: TransactionRepository
    @EnvironmentObject var ledgerWriter: LedgerWriter
    @EnvironmentObject var productRepository: ProductRepository
    @EnvironmentObject var qrCodeDataManager: QRCodeRepository

    let event: EventModel

    @Environment(\.closeCheckoutFlow) private var closeFlow

    @StateObject var viewModel: EPaymentViewModel

    init(
        totalAmount: Decimal,
        event: EventModel,
        summaryItems: [SummaryItemModel],
        appliedDiscounts: [AppliedDiscount] = [],
        bundleDeductions: [RevenueAllocator.BundleDeduction] = [],
        occurredAt: Date? = nil
    ) {
        self.event = event
        self._viewModel = StateObject(wrappedValue: EPaymentViewModel(
            totalAmount: totalAmount,
            event: event,
            summaryItems: summaryItems,
            appliedDiscounts: appliedDiscounts,
            bundleDeductions: bundleDeductions,
            occurredAt: occurredAt
        ))
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: DesignSystem.Spacing.xs) {
                // 總金額
                Text("checkoutAmountLabel")
                    .font(DesignSystem.Typography.body)
                    .foregroundColor(DesignSystem.ColorToken.muted)

                Text(viewModel.totalAmount.money(currency: event.currency))
                    .font(DesignSystem.Typography.display)
                    .foregroundColor(DesignSystem.ColorToken.ink)
            }
            .padding(.top, DesignSystem.Spacing.lg)
            .padding(.bottom, DesignSystem.Spacing.md)

            Divider()

            // QR Code Section
            VStack(spacing: DesignSystem.Spacing.lg) {
                // 收款碼 2 個以上才顯示切換
                if qrCodeDataManager.qrCodes.count >= 2 {
                    qrCodePicker
                        .padding(.top, DesignSystem.Spacing.md)
                }

                Spacer()

                ZStack {
                    RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                        .fill(DesignSystem.ColorToken.cardSurface)
                        .frame(width: 280, height: 280)
                        .shadow(
                            color: DesignSystem.Shadow.cardColor,
                            radius: DesignSystem.Shadow.cardRadius,
                            x: DesignSystem.Shadow.cardX,
                            y: DesignSystem.Shadow.cardY
                        )

                    if let qrImage = selectedQRImage {
                        Image(uiImage: qrImage)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 260, height: 260)
                            .clipShape(RoundedRectangle(cornerRadius: DesignSystem.Radius.md))
                    } else {
                        VStack(spacing: DesignSystem.Spacing.md) {
                            Image(systemName: "qrcode")
                                .font(.system(size: 80))
                                .foregroundColor(DesignSystem.ColorToken.muted.opacity(0.3))

                            VStack(spacing: DesignSystem.Spacing.xxs) {
                                // 尚未設定收款碼
                                Text("checkoutNoQRCode")
                                    .font(.system(size: 18, weight: .medium))
                                    .foregroundColor(DesignSystem.ColorToken.muted)
                                // 請至「我的收款碼」頁面新增
                                Text("checkoutNoQRCodeHint")
                                    .font(.system(size: 14))
                                    .foregroundColor(DesignSystem.ColorToken.muted.opacity(0.7))
                            }
                        }
                    }
                }

                Spacer()
            }

            // 完成付款按鈕
            VStack(spacing: DesignSystem.Spacing.sm) {
                Button {
                    completePayment()
                } label: {
                    // 完成付款
                    Text("checkoutCompleteButton")
                        .foregroundColor(DesignSystem.ColorToken.onButtonFilled)
                        .font(.system(size: 16, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, DesignSystem.Spacing.md)
                        .background(selectedQRImage != nil
                                    ? DesignSystem.ColorToken.buttonFilled
                                    : DesignSystem.ColorToken.muted)
                        .clipShape(RoundedRectangle(cornerRadius: DesignSystem.Radius.md))
                }
                .disabled(selectedQRImage == nil)
            }
        }
        .padding()
        .background(DesignSystem.ColorToken.paper)
        .navigationTitle("")
        .checkoutFailedAlert(isPresented: $viewModel.showCheckoutFailed)
        .onAppear {
            viewModel.updateDataManagers(ledgerWriter: ledgerWriter)
            qrCodeDataManager.load()
            viewModel.selectInitialQRCode(from: qrCodeDataManager.qrCodes)
        }
    }

    private var selectedQRCode: QRCodeModel? {
        viewModel.selectedQRCode(in: qrCodeDataManager.qrCodes)
    }

    /// 目前收款碼的圖片；沒有圖或解不開時為 nil（不能完成付款）
    private var selectedQRImage: UIImage? {
        selectedQRCode?.imageData.flatMap(UIImage.init(data:))
    }

    /// 收款碼切換列（名稱）
    private var qrCodePicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: DesignSystem.Spacing.xs) {
                ForEach(qrCodeDataManager.qrCodes) { code in
                    let isSelected = code.id == selectedQRCode?.id
                    Button {
                        viewModel.selectedQRCodeId = code.id
                    } label: {
                        Text(verbatim: code.name)
                            .font(DesignSystem.Typography.body)
                            .foregroundColor(isSelected ? DesignSystem.ColorToken.onButtonFilled : DesignSystem.ColorToken.ink)
                            .padding(.horizontal, DesignSystem.Spacing.md)
                            .padding(.vertical, DesignSystem.Spacing.xs)
                            .background(isSelected ? DesignSystem.ColorToken.buttonFilled : DesignSystem.ColorToken.cardSurface)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Helper Methods

    private func completePayment() {
        guard let code = selectedQRCode, selectedQRImage != nil else { return }

        // 寫入成功才關閉結帳流程；失敗時 ViewModel 會跳出「結帳失敗」，留在付款頁
        let saved = viewModel.performCheckout(
            productRepository: productRepository,
            paymentQRCode: code
        )
        if saved { closeFlow(viewModel.totalAmount) }
    }
}
