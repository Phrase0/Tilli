//
//  PaymentQRCodePreference.swift
//  Tilli
//
//  收款碼的「這台」偏好：每個場次上次用的收款碼。沒有紀錄時用排序第一個（清單排序就是預設順序）。
//  只存 UserDefaults，不寫進 CoreData（不進備份）。
//

import Foundation

enum PaymentQRCodePreference {

    private static func lastUsedKey(_ eventId: UUID) -> String {
        "paymentQRCode.lastUsed.\(eventId.uuidString)"
    }

    static func lastUsedId(eventId: UUID, defaults: UserDefaults = .standard) -> UUID? {
        defaults.string(forKey: lastUsedKey(eventId)).flatMap(UUID.init(uuidString:))
    }

    static func setLastUsed(_ id: UUID, eventId: UUID, defaults: UserDefaults = .standard) {
        defaults.set(id.uuidString, forKey: lastUsedKey(eventId))
    }

    /// 場次永久刪除後清掉紀錄
    static func clear(eventId: UUID, defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: lastUsedKey(eventId))
    }

    /// 電子支付預設顯示哪一個：這個場次在這台上次用的 → 排序第一個（`codes.first`）。
    /// 上次用的已不在 `codes` 裡（例如已刪除）就用排序第一個。
    static func resolve(codes: [QRCodeModel], eventId: UUID, defaults: UserDefaults = .standard) -> QRCodeModel? {
        if let id = lastUsedId(eventId: eventId, defaults: defaults),
           let match = codes.first(where: { $0.id == id }) {
            return match
        }
        return codes.first
    }
}
