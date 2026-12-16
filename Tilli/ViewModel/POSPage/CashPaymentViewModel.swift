//
//  CashPaymentViewModel.swift
//  Tilli
//
//  Created by Peiyun on 2025/7/30.
//

import Foundation
import SwiftUI

class CashPaymentViewModel: ObservableObject {

    let event: EventModel
    /// 進付款頁當下的定價快照（含補記帳日期）
    let snapshot: PaymentSnapshot

    @Published var receivedAmountText: String = ""
    /// 日期不在場次期間、結帳失敗兩個提示框
    @Published var alerts = CheckoutAlerts()

    /// 「現在」的基準，測試時注入
    var now: () -> Date = Date.init

    var totalAmount: Decimal { snapshot.total }

    var receivedAmount: Decimal {
        Decimal(string: receivedAmountText) ?? 0
    }

    /// 根據幣別四捨五入後的總額（用於驗證和找零計算）
    private var roundedTotalAmount: Decimal {
        MoneyHelper.rounded(totalAmount, currency: event.currencyValue)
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
        let currency = event.currencyValue
        return currency.symbol
    }

    /// 當前幣別
    var currentCurrency: Currency {
        return event.currencyValue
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

    init(event: EventModel, snapshot: PaymentSnapshot) {
        self.event = event
        self.snapshot = snapshot
        self.submitter = CheckoutSubmitter(event: event, ledgerWriter: nil, productRepository: nil, access: .denied)
    }

    /// 注入前沒有寫入點，送出一律失敗
    private var submitter: CheckoutSubmitter

    /// 由 View 的 onAppear 注入結帳寫入點、庫存來源與會員權限
    func updateDataManagers(ledgerWriter: LedgerWriter, productRepository: ProductRepository,
                            access: FeatureAccess) {
        submitter = CheckoutSubmitter(event: event, ledgerWriter: ledgerWriter, productRepository: productRepository,
                                      access: access)
    }

    /// 結帳寫入（`CheckoutSubmitter`）：交易、銷售扣庫存異動、商品庫存一次存檔。
    /// 日期不在場次期間或寫入失敗時什麼都沒寫入，設定對應的提示框並回傳 false，畫面留在付款頁。
    func performCheckout() -> Bool {
        let outcome = submitter.submit(snapshot: snapshot, method: .cash, qrCode: nil, now: now())
        return alerts.apply(outcome, event: event)
    }
}
