//
//  MembershipStatus.swift
//  Tilli
//
//  會員狀態與它的唯一推導。輸入是一份單純的訂閱資料（`EntitlementSnapshot`），不碰 StoreKit；
//  讀 StoreKit、組出這份資料的是 `StoreKitSubscriptionSource`。
//

import Foundation

enum MembershipStatus: Equatable {
    /// 還沒讀到（啟動後極短時間）
    case unknown
    /// 這個 Apple ID 從沒訂閱過
    case none
    case trial(until: Date)
    case member(renewsAt: Date)
    /// 到期日已過、還讀不到續訂（例如續訂日整天離線）；日期是緩衝結束
    case confirmingRenewal(until: Date)
    /// 已取消續訂、還沒到期
    case cancelledActive(until: Date)
    /// 扣款失敗、Apple 寬限期內；日期是寬限期結束（讀不到時是原本的到期日）
    case gracePeriod(until: Date)
    case expired

    /// 現在能不能用會員功能
    var isEntitled: Bool {
        switch self {
        case .trial, .member, .confirmingRenewal, .cancelledActive, .gracePeriod: return true
        case .unknown, .none, .expired: return false
        }
    }

    /// 能用到什麼時候；不能用時為 nil
    var validUntil: Date? {
        switch self {
        case .trial(let date), .member(let date), .confirmingRenewal(let date), .cancelledActive(let date),
             .gracePeriod(let date): return date
        case .unknown, .none, .expired: return nil
        }
    }
}

/// 訂閱的續訂階段（對應 StoreKit 的 `RenewalState`）
enum RenewalPhase: Equatable {
    case subscribed, inGracePeriod, inBillingRetry, expired, revoked
}

/// 推導會員狀態需要的訂閱資料
struct EntitlementSnapshot: Equatable {
    var expiration: Date
    var isInTrial: Bool
    var willAutoRenew: Bool
    var phase: RenewalPhase
}

extension MembershipStatus {
    /// 到期日過了還讀不到續訂時，多放行多久
    static let renewalBuffer: TimeInterval = 86_400

    /// nil = 這個 Apple ID 從沒訂閱過。到期時間等於現在就算已到期。
    static func derive(from snapshot: EntitlementSnapshot?, now: Date) -> MembershipStatus {
        guard let snapshot else { return .none }
        switch snapshot.phase {
        case .expired, .revoked, .inBillingRetry:
            return .expired
        case .inGracePeriod:
            return .gracePeriod(until: snapshot.expiration)
        case .subscribed:
            guard snapshot.expiration > now else { return .expired }
            if !snapshot.willAutoRenew { return .cancelledActive(until: snapshot.expiration) }
            return snapshot.isInTrial ? .trial(until: snapshot.expiration) : .member(renewsAt: snapshot.expiration)
        }
    }
}
