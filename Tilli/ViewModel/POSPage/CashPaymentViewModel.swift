//
//  CashPaymentViewModel.swift
//  Tilli
//
//  Created by Peiyun on 2025/7/30.
//

import Foundation
import SwiftUI

class CashPaymentViewModel: ObservableObject {

    let totalAmount: Decimal
    let event: EventModel
    let summaryItems: [SummaryItemModel]
    let appliedDiscounts: [AppliedDiscount]
    let bundleDeductions: [RevenueAllocator.BundleDeduction]
    let occurredAt: Date?  // 補記帳時的實際發生時間

    @Published var receivedAmountText: String = ""
    @Published var errorMessage: String? = nil
    @Published var showDateWarning: Bool = false
    @Published var showCheckoutFailed = false
    @Published var dateWarningMessage: String = ""
    
    var receivedAmount: Decimal {
        Decimal(string: receivedAmountText) ?? 0
    }

    /// 根據幣別四捨五入後的總額（用於驗證和找零計算）
    private var roundedTotalAmount: Decimal {
        let currency = Currency(rawValue: event.currency) ?? .twd
        let handler = NSDecimalNumberHandler(
            roundingMode: .plain,
            scale: Int16(currency.decimalPlaces),
            raiseOnExactness: false,
            raiseOnOverflow: false,
            raiseOnUnderflow: false,
            raiseOnDivideByZero: false
        )
        return NSDecimalNumber(decimal: totalAmount)
            .rounding(accordingToBehavior: handler)
            .decimalValue
    }

    var change: Decimal {
        // 使用四捨五入後的總額計算找零
        MoneyHelper.subtract(receivedAmount, roundedTotalAmount)
    }

    var isAmountValid: Bool {
        // 使用四捨五入後的總額來驗證
        // 如果找零 >= 0，表示收到的金額足夠
        change >= 0
    }

    var currencyPlaceholder: String {
        let currency = Currency(rawValue: event.currency) ?? .twd
        return currency.symbol
    }

    /// 當前幣別
    var currentCurrency: Currency {
        return Currency(rawValue: event.currency) ?? .twd
    }

    /// 當前幣別是否支持小數點
    var supportsDecimal: Bool {
        return currentCurrency.decimalPlaces > 0
    }

    /// 驗證並格式化金額輸入（共用 MoneyHelper.sanitizeInput）
    func validateAndFormatAmount(_ input: String) -> String {
        MoneyHelper.sanitizeInput(input, currency: currentCurrency)
    }

    // MARK: - 自訂數字鍵盤輸入

    /// 附加一個字元（數字或小數點），套用與輸入框相同的驗證規則
    func appendToReceivedAmount(_ character: String) {
        receivedAmountText = validateAndFormatAmount(receivedAmountText + character)
    }

    /// 退格
    func deleteLastDigit() {
        guard !receivedAmountText.isEmpty else { return }
        receivedAmountText.removeLast()
    }

    /// 免找零：直接把收到金額設為應付總額（四捨五入後），找零會是 0
    func setExactAmount() {
        receivedAmountText = MoneyHelper.toEditableString(roundedTotalAmount, currency: currentCurrency)
    }

    init(totalAmount: Decimal, event: EventModel, summaryItems: [SummaryItemModel], appliedDiscounts: [AppliedDiscount] = [], bundleDeductions: [RevenueAllocator.BundleDeduction] = [], occurredAt: Date? = nil) {
        self.totalAmount = totalAmount
        self.event = event
        self.summaryItems = summaryItems
        self.appliedDiscounts = appliedDiscounts
        self.bundleDeductions = bundleDeductions
        self.occurredAt = occurredAt
    }

    private var ledgerWriter: LedgerWriter?

    /// 由 View 的 onAppear 注入結帳寫入點
    func updateDataManagers(ledgerWriter: LedgerWriter) {
        self.ledgerWriter = ledgerWriter
    }

    /// 驗證交易日期是否在場次範圍內
    func validateTransactionDate() -> Bool {
        let validation = DateValidationHelper.validateTransactionDate(for: event)
        if !validation.isValid {
            // 交易日期不在場次範圍內
            dateWarningMessage = validation.errorMessage ?? String.localized("paymentDateOutOfRange")
            showDateWarning = true
            return false
        }
        return true
    }

    /// 結帳寫入：交易、銷售扣庫存異動、商品庫存一次存檔（`LedgerWriter.recordCheckout`）。
    /// 失敗時什麼都沒寫入，設定 `showCheckoutFailed` 並回傳 false，畫面留在付款頁讓使用者重試。
    func performCheckout(
        productRepository: ProductRepository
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
            paymentMethod: .cash,
            occurredAt: occurredAt,
            now: Date()
        )

        guard let ledgerWriter, ledgerWriter.recordCheckout(record, stockUpdates: stockUpdates) else {
            showCheckoutFailed = true
            return false
        }
        return true
    }
}
