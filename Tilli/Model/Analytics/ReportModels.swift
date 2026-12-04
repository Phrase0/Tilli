//
//  ReportModels.swift
//  Tilli
//
//  報表的輸入與輸出結構。`ReportCalculator` 算出這些，三個畫面與 Excel 都只讀它們。
//

import Foundation

/// 金額／數量切換：商品排行、類別銷售用「金額」或「數量」，付款方式用「金額」或「筆數」
enum ReportMetric: Hashable {
    case amount
    case count
}

/// 報表計算的輸入。`transactions` 是已套用時間範圍的全部交易（含作廢），作廢由 `voidIndex` 判斷。
struct ReportInput {
    let event: EventModel
    let products: [ProductModel]
    let categories: [CategoryModel]
    /// 場次未刪除的套餐與組合（套餐績效列出「沒賣出的」用）
    let bundles: [BundleModel]
    let transactions: [TransactionModel]
    let voidIndex: TransactionVoidIndex
    let qrCodes: [QRCodeModel]
    let range: ReportTimeRange
    /// 範圍的「今天」基準；VM 載入時傳入現在時間
    var now: Date = Date()
}

// MARK: - 銷售分析

struct PaymentRow: Identifiable, Equatable {
    let method: PaymentMethod
    /// 電子支付的收款碼 id；現金與沒記收款碼的為 nil
    let qrCodeId: UUID?
    /// 電子支付的收款碼目前名稱；現金為 nil
    let name: String?
    let count: Int
    let amount: Decimal

    var id: String { "\(method.rawValue)-\(qrCodeId?.uuidString ?? name ?? "")" }
}

struct DailyRow: Identifiable, Equatable {
    let date: Date
    let count: Int
    let cash: Decimal
    let ePayment: Decimal
    let net: Decimal
    let voidCount: Int
    let voidAmount: Decimal

    var id: Date { date }
}

struct MonthlyRow: Identifiable, Equatable {
    let year: Int
    let month: Int
    let count: Int
    let cash: Decimal
    let ePayment: Decimal
    let net: Decimal
    let voidCount: Int
    let voidAmount: Decimal

    var id: String { "\(year)-\(month)" }
}

/// 折線圖用：範圍內的每一天（沒交易的日子 net 為 0）
struct DayPoint: Identifiable, Equatable {
    let date: Date
    let net: Decimal
    let count: Int

    var id: Date { date }
}

struct HourRow: Identifiable, Equatable {
    let hour: Int
    let count: Int
    let amount: Decimal

    var id: Int { hour }
}

struct SalesReport: Equatable {
    let net: Decimal
    let count: Int
    let voidCount: Int
    let voidAmount: Decimal
    /// 現金一列、電子支付依收款碼各一列
    let payments: [PaymentRow]
    /// 有交易或有作廢的日子，由早到晚
    let daily: [DailyRow]
    let dailySeries: [DayPoint]
    let monthly: [MonthlyRow]
    /// 只含有交易的小時，由早到晚
    let hourly: [HourRow]
    let peakHour: HourRow?
    let bestDay: DailyRow?
}

// MARK: - 商品績效

struct ProductRow: Identifiable, Equatable {
    let productId: UUID
    let name: String
    let categoryName: String
    /// 商品目前的價格；商品已不在場次裡時是最近一次賣出的單價
    let price: Decimal
    let isDisabled: Bool
    let quantity: Int
    let single: Int
    let inBundle: Int
    let inCombo: Int
    let gross: Decimal
    let bundleDiscount: Decimal
    let orderDiscount: Decimal
    let net: Decimal

    var id: UUID { productId }
}

struct ReportMemberCount: Equatable {
    let name: String
    let quantity: Int
}

struct BundleRow: Identifiable, Equatable {
    let id: UUID
    let name: String
    let kind: BundleKind
    let price: Decimal
    /// 套餐是份數、組合是組數
    let count: Int
    let gross: Decimal
    let bundleDiscount: Decimal
    let orderDiscount: Decimal
    let net: Decimal
    let members: [ReportMemberCount]
}

struct UnsoldRow: Identifiable, Equatable {
    let id: UUID
    let name: String
    /// 商品的類別名稱；套餐、組合為 nil
    let categoryName: String?
    let isDisabled: Bool
    let bundleKind: BundleKind?

    var isBundle: Bool { bundleKind != nil }
}

struct CategoryRow: Identifiable, Equatable {
    let categoryId: UUID
    let name: String
    let quantity: Int
    let net: Decimal

    var id: UUID { categoryId }
}

struct ProductReport: Equatable {
    let net: Decimal
    let totalQuantity: Int
    /// 有賣出的商品，依實收由高到低
    let products: [ProductRow]
    /// 沒賣出的商品、套餐、組合
    let unsold: [UnsoldRow]
    /// 場次裡的套餐與組合（含沒賣出的，數量為 0）以及賣過但已刪除的；有賣出的在前
    let bundles: [BundleRow]
    let categories: [CategoryRow]
}
