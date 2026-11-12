//
//  PaymentQRCodePreference.swift
//  Tilli
//
//  付款碼的「這台」偏好：預設付款碼、每個場次上次用的付款碼。
//  只存 UserDefaults，不寫進 CoreData（不進備份、不改場次的 updatedAt）。
//

import Foundation

enum PaymentQRCodePreference {

    private static let defaultKey = "paymentQRCode.defaultId"
    private static func lastUsedKey(_ eventId: UUID) -> String {
        "paymentQRCode.lastUsed.\(eventId.uuidString)"
    }

    static func defaultId(defaults: UserDefaults = .standard) -> UUID? {
        defaults.string(forKey: defaultKey).flatMap(UUID.init(uuidString:))
    }

    static func setDefault(_ id: UUID?, defaults: UserDefaults = .standard) {
        if let id {
            defaults.set(id.uuidString, forKey: defaultKey)
        } else {
            defaults.removeObject(forKey: defaultKey)
        }
    }

    static func lastUsedId(eventId: UUID, defaults: UserDefaults = .standard) -> UUID? {
        defaults.string(forKey: lastUsedKey(eventId)).flatMap(UUID.init(uuidString:))
    }

    static func setLastUsed(_ id: UUID, eventId: UUID, defaults: UserDefaults = .standard) {
        defaults.set(id.uuidString, forKey: lastUsedKey(eventId))
    }

    /// 電子支付預設顯示哪一個：這個場次上次用的 → 這台預設 → `codes.first`。
    /// 指到不在 `codes` 裡（例如已刪除）的 id 就往下退。
    static func resolve(codes: [QRCodeModel], eventId: UUID, defaults: UserDefaults = .standard) -> QRCodeModel? {
        for id in [lastUsedId(eventId: eventId, defaults: defaults), defaultId(defaults: defaults)] {
            if let id, let match = codes.first(where: { $0.id == id }) { return match }
        }
        return codes.first
    }
}
