//
//  CheckoutSubmitter.swift
//  Tilli
//
//  結帳送出：現金與電子支付共用的寫入邊界。
//  補記帳是會員功能，不能用就拒絕（沒有補記帳的結帳完全不查會員）；再檢查交易日期（補記帳用補記帳日期，否則用現在），再讀目前庫存、組交易（`CheckoutRecorder`），
//  最後經 `LedgerWriter.recordCheckout` 一次存檔，補記帳存檔成功才用掉看廣告得到的那一次。守衛只拒絕：不能補記帳、日期不在場次期間、沒有寫入點都不寫任何東西，也不會改用現在時間。
//  持有 Repository 實例，所以放在付款頁的 ViewModel 資料夾，不放 Service。
//

import Foundation

enum CheckoutOutcome: Equatable {
    /// 交易、銷售異動、商品庫存一次存檔成功
    case saved
    /// 交易日期不在場次期間，什麼都沒寫
    case dateRejected(EventDateViolation)
    /// 用了會員功能但現在不能用，什麼都沒寫
    case membershipRequired(MembershipFeature)
    /// 沒有寫入點或存檔失敗，什麼都沒寫
    case saveFailed
}

struct CheckoutSubmitter {
    let event: EventModel
    let ledgerWriter: LedgerWriter?
    let productRepository: ProductRepository?
    let access: FeatureAccess

    func submit(snapshot: PaymentSnapshot, method: PaymentMethod, qrCode: QRCodeModel?, now: Date) -> CheckoutOutcome {
        if snapshot.occurredAt != nil, !access.isAllowed(.backfill) { return .membershipRequired(.backfill) }
        if let violation = EventDateRules.validateTransactionDate(snapshot.occurredAt ?? now, in: event) {
            return .dateRejected(violation)
        }
        guard let ledgerWriter, let productRepository else { return .saveFailed }

        // 同一商品多列會累加扣除
        let currentStock = Dictionary(
            uniqueKeysWithValues: productRepository.fetchProducts(forEventId: event.id).map { ($0.id, $0.stock) }
        )
        let stockUpdates = CheckoutRecorder.stockUpdates(for: snapshot.items, currentStock: currentStock)

        let record = CheckoutRecorder.makeRecord(
            event: event,
            items: snapshot.items,
            bundleDeductions: snapshot.bundleDeductions,
            appliedDiscounts: snapshot.discounts,
            totalAmount: snapshot.total,
            paymentMethod: method,
            occurredAt: snapshot.occurredAt,
            paymentQRCode: qrCode,
            now: now
        )
        guard ledgerWriter.recordCheckout(record, stockUpdates: stockUpdates) else { return .saveFailed }
        if snapshot.occurredAt != nil { access.consume(.backfill) }
        return .saved
    }
}

/// 付款頁的提示（日期不在場次期間、結帳失敗、補記帳需要會員）；現金與電子支付共用
struct CheckoutAlerts {
    var showDateWarning = false
    var dateWarningMessage = ""
    var showCheckoutFailed = false
    /// 有值時開付費牆
    var requiredFeature: MembershipFeature?

    /// 依送出結果設定提示框；存檔成功回傳 true
    mutating func apply(_ outcome: CheckoutOutcome, event: EventModel) -> Bool {
        switch outcome {
        case .saved:
            return true
        case .dateRejected(let violation):
            dateWarningMessage = violation.message(for: event)
            showDateWarning = true
        case .membershipRequired(let feature):
            requiredFeature = feature
        case .saveFailed:
            showCheckoutFailed = true
        }
        return false
    }
}
