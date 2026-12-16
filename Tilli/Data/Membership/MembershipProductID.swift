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

/// 付費牆上的一個方案。價格文字由 App Store 提供（含當地幣別），不自己格式化
struct PaywallPlan: Equatable, Identifiable {
    enum Period: CaseIterable { case month, year }

    let id: String
    let period: Period
    let displayPrice: String
    let price: Decimal
}
