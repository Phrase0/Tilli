//
//  EPaymentViewModel.swift
//  Tilli
//
//  Created by Peiyun on 2025/10/9.
//

import Foundation
import SwiftUI
import Combine

class EPaymentViewModel: ObservableObject {

    let totalAmount: Decimal
    let event: EventModel
    let summaryItems: [SummaryItemModel]
    let appliedDiscounts: [AppliedDiscount]
    let bundleDeductions: [RevenueAllocator.BundleDeduction]
    let occurredAt: Date?  // 補記帳時的實際發生時間

    @Published var showDateWarning: Bool = false
    @Published var showCheckoutFailed = false
    @Published var dateWarningMessage: String = ""
    /// 目前顯示的收款碼 id；進頁面時由 `PaymentQRCodePreference.resolve` 決定
    @Published var selectedQRCodeId: UUID?
    /// 可選的收款碼（排序後）
    @Published private(set) var qrCodes: [QRCodeModel] = []

    private var qrCodeRepository: QRCodeRepository?
    /// 匯入寫入後（`localDataDidChange`）重新讀取收款碼，選取不變
    private var localDataObserver: AnyCancellable?

    init(totalAmount: Decimal, event: EventModel, summaryItems: [SummaryItemModel], appliedDiscounts: [AppliedDiscount] = [], bundleDeductions: [RevenueAllocator.BundleDeduction] = [], occurredAt: Date? = nil) {
        self.totalAmount = totalAmount
        self.event = event
        self.summaryItems = summaryItems
        self.appliedDiscounts = appliedDiscounts
        self.bundleDeductions = bundleDeductions
        self.occurredAt = occurredAt
        localDataObserver = NotificationCenter.default.publisher(for: .localDataDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.reloadQRCodes() }
    }

    /// 進頁面時：重新讀取收款碼，選出預設收款碼（場次上次用的 → 這台預設 → 排序第一個）
    func loadQRCodes(defaults: UserDefaults = .standard) {
        reloadQRCodes()
        selectedQRCodeId = PaymentQRCodePreference.resolve(codes: qrCodes, eventId: event.id, defaults: defaults)?.id
    }

    private func reloadQRCodes() {
        guard let qrCodeRepository else { return }
        qrCodeRepository.load()
        qrCodes = qrCodeRepository.qrCodes
    }

    /// 收款碼 2 個以上才顯示切換列
    var showsQRCodePicker: Bool { qrCodes.count >= 2 }

    /// 目前選中的收款碼；選中的已不在清單裡就退回排序第一個
    var selectedQRCode: QRCodeModel? {
        qrCodes.first { $0.id == selectedQRCodeId } ?? qrCodes.first
    }

    /// 目前收款碼的圖片；沒有圖或解不開時為 nil（不能完成付款）
    var selectedQRImage: UIImage? {
        selectedQRCode?.imageData.flatMap(UIImage.init(data:))
    }

    private var ledgerWriter: LedgerWriter?

    /// 由 View 的 onAppear 注入結帳寫入點與收款碼來源
    func updateDataManagers(ledgerWriter: LedgerWriter, qrCodeRepository: QRCodeRepository) {
        self.ledgerWriter = ledgerWriter
        self.qrCodeRepository = qrCodeRepository
    }

    /// 驗證交易日期是否在場次範圍內
    func validateTransactionDate() -> Bool {
        if let violation = EventDateRules.validateTransactionDate(Date(), in: event) {
            dateWarningMessage = violation.message(for: event)
            showDateWarning = true
            return false
        }
        return true
    }

    /// 結帳寫入：交易、銷售扣庫存異動、商品庫存一次存檔（`LedgerWriter.recordCheckout`）。
    /// 失敗時什麼都沒寫入，設定 `showCheckoutFailed` 並回傳 false，畫面留在付款頁讓使用者重試。
    func performCheckout(
        productRepository: ProductRepository,
        paymentQRCode: QRCodeModel?,
        defaults: UserDefaults = .standard
    ) -> Bool {
        // 同一商品多列會累加扣除
        let currentStock = Dictionary(
            uniqueKeysWithValues: productRepository.fetchProducts(forEventId: event.id).map { ($0.id, $0.stock) }
        )
        let stockUpdates = CheckoutRecorder.stockUpdates(for: summaryItems, currentStock: currentStock)

        let record = CheckoutRecorder.makeRecord(
            event: event,
            items: summaryItems,
            bundleDeductions: bundleDeductions,
            appliedDiscounts: appliedDiscounts,
            totalAmount: totalAmount,
            paymentMethod: .ePayment,
            occurredAt: occurredAt,
            paymentQRCode: paymentQRCode,
            now: Date()
        )

        guard let ledgerWriter, ledgerWriter.recordCheckout(record, stockUpdates: stockUpdates) else {
            showCheckoutFailed = true
            return false
        }
        if let paymentQRCode {
            PaymentQRCodePreference.setLastUsed(paymentQRCode.id, eventId: event.id, defaults: defaults)
        }
        return true
    }
}
