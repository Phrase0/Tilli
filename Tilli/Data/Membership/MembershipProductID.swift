//
//  MembershipProductID.swift
//  Tilli
//
//  訂閱產品的識別碼（要和 App Store Connect、`StoreKit/Tilli.storekit` 一致）與付費牆用的方案資料。
//

import Foundation

enum MembershipProductID {
    static let monthly = "tilli.membership.monthly"
    static let yearly = "tilli.membership.yearly"
}

/// 付費牆上的一個方案。價格文字由 App Store 提供（含當地幣別）；換算成每月時用 App Store 的格式
struct PaywallPlan: Equatable, Identifiable {
    enum Period: CaseIterable { case month, year }

    let id: String
    let period: Period
    let displayPrice: String
    let price: Decimal
    let priceFormat: Decimal.FormatStyle.Currency

    /// 年方案平均每月多少（取整到幣別最小單位，例如 NT$790 → $66）；月方案為 nil
    var monthlyEquivalent: String? {
        guard period == .year else { return nil }
        let month = MoneyHelper.divide(price, 12)
        guard let currency = Currency(rawValue: priceFormat.currencyCode) else { return month.formatted(priceFormat) }
        return MoneyHelper.rounded(month, currency: currency)
            .formatted(priceFormat.precision(.fractionLength(currency.decimalPlaces)))
    }
}
