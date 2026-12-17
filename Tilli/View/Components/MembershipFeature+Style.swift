//
//  MembershipFeature+Style.swift
//  Tilli
//
//  會員功能的名稱、說明、圖示，以及看廣告的文字（付費牆、提示頁與被擋住的畫面共用）。
//

import SwiftUI

extension MembershipFeature {
    /// 付費牆上的順序
    static let paywallOrder: [MembershipFeature] = [.productPerformance, .salesAnalytics, .exportReport, .voidTransaction, .backfill]

    var title: String {
        switch self {
        case .productPerformance: return String.localized("membershipFeaturePerformance") // 商品績效
        case .salesAnalytics: return String.localized("membershipFeatureAnalytics") // 銷售分析
        case .exportReport: return String.localized("membershipFeatureExport") // 匯出 Excel 報表
        case .voidTransaction: return String.localized("membershipFeatureVoid") // 作廢交易
        case .backfill: return String.localized("membershipFeatureBackfill") // 補記帳
        }
    }

    var detailKey: LocalizedStringKey {
        switch self {
        case .productPerformance: return "membershipFeaturePerformanceDetail" // 每個商品、套餐賣了多少
        case .salesAnalytics: return "membershipFeatureAnalyticsDetail" // 營收、時間分布、付款方式
        case .exportReport: return "membershipFeatureExportDetail" // 交易明細、商品績效、銷售分析、庫存
        case .voidTransaction: return "membershipFeatureVoidDetail" // 記錯的單可以作廢，不限次數
        case .backfill: return "membershipFeatureBackfillDetail" // 忘了記的單，事後補上
        }
    }

    /// 看廣告得到什麼
    var adOfferKey: LocalizedStringKey {
        switch adReward {
        case .once: return "adOfferOnce" // 觀看廣告免費解鎖一次
        case .timed: return "adOfferTimed" // 觀看廣告免費解鎖五分鐘
        }
    }

    /// 看不了廣告時付費牆上的說明
    var adOfflineHintKey: LocalizedStringKey {
        switch adReward {
        case .once: return "adOfflineOnce" // 開啟網路，觀看廣告免費解鎖一次
        case .timed: return "adOfflineTimed" // 開啟網路，觀看廣告免費解鎖五分鐘
        }
    }

    var icon: String {
        switch self {
        case .productPerformance: return "list.bullet.rectangle"
        case .salesAnalytics: return "chart.bar"
        case .exportReport: return "square.and.arrow.up"
        case .voidTransaction: return "arrow.uturn.backward"
        case .backfill: return "square.and.pencil"
        }
    }
}
