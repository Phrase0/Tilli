//
//  MembershipAnalytics.swift
//  Tilli
//
//  會員的使用統計，只有兩個事件：看到付費牆、訂閱成功。不帶價格與任何識別資料。
//

import FirebaseAnalytics

enum MembershipAnalyticsEvent: Equatable {
    case paywallShown(source: String)
    case purchaseSuccess(plan: PaywallPlan)

    /// nil = 從「我的」頁打開，不是被功能擋住
    static func paywallShown(reason: MembershipFeature?) -> MembershipAnalyticsEvent {
        .paywallShown(source: reason?.analyticsSource ?? "my_page")
    }

    var name: String {
        switch self {
        case .paywallShown: return "paywall_shown"
        case .purchaseSuccess: return "purchase_success"
        }
    }

    var parameters: [String: String] {
        switch self {
        case .paywallShown(let source): return ["source": source]
        case .purchaseSuccess(let plan): return ["plan": plan.period == .year ? "yearly" : "monthly"]
        }
    }
}

extension MembershipFeature {
    var analyticsSource: String {
        switch self {
        case .backfill: return "backfill"
        case .voidTransaction: return "void"
        case .exportReport: return "export_report"
        case .productPerformance: return "product_performance"
        case .salesAnalytics: return "sales_analytics"
        }
    }
}

enum MembershipAnalytics {
    static func log(_ event: MembershipAnalyticsEvent) {
        Analytics.logEvent(event.name, parameters: event.parameters)
    }
}
