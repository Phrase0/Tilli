//
//  Ownership.swift
//  Tilli
//
//  場次與收款碼的擁有者：建立它的那台，管理權固定、不能轉移。不是擁有者的手機只能收銀、作廢、排序，不能改設定。
//  - `ownerDeviceId == nil`：沒有擁有者資料（只有測試資料），視為這台擁有。
//  - 整個 App 還原後這台的裝置 ID 換成備份裡的（`DeviceIdentity`），所以換手機後仍是同一個擁有者。
//  這台本機的紀錄（不進備份）：自己排過順序的場次。
//

import Foundation
import CoreData

struct Ownership: Codable, Hashable {
    var deviceId: UUID?
    var deviceName: String?
    var since: Date?

    /// 擁有者是 `device`，或沒有擁有者資料
    func isOwned(by device: UUID) -> Bool { deviceId == nil || deviceId == device }

    var isOwnedByThisDevice: Bool { isOwned(by: DeviceIdentity.current) }

    /// 這台成為擁有者（建立時）
    static func thisDevice(since: Date, deviceName: String) -> Ownership {
        Ownership(deviceId: DeviceIdentity.current, deviceName: deviceName, since: since)
    }
}

extension CDEventEntity {
    var ownership: Ownership {
        get { Ownership(deviceId: ownerDeviceId, deviceName: ownerDeviceName, since: ownerSince) }
        set {
            ownerDeviceId = newValue.deviceId
            ownerDeviceName = newValue.deviceName
            ownerSince = newValue.since
        }
    }
}

extension CDQRCodeEntity {
    var ownership: Ownership {
        get { Ownership(deviceId: ownerDeviceId, deviceName: ownerDeviceName, since: ownerSince) }
        set {
            ownerDeviceId = newValue.deviceId
            ownerDeviceName = newValue.deviceName
            ownerSince = newValue.since
        }
    }
}

/// 這台本機的擁有權相關紀錄（UserDefaults，不進備份）
enum OwnershipLocalState {
    static let locallyOrderedEventsKey = "ownershipLocallyOrderedEventIds"

    // MARK: 不是擁有者時自己排過順序的場次（擁有者傳新版來也保留這台的順序）

    static func isLocallyOrdered(_ eventId: UUID, defaults: UserDefaults = .standard) -> Bool {
        ids(locallyOrderedEventsKey, defaults).contains(eventId)
    }

    static func markLocallyOrdered(_ eventId: UUID, defaults: UserDefaults = .standard) {
        set(ids(locallyOrderedEventsKey, defaults).union([eventId]), locallyOrderedEventsKey, defaults)
    }

    /// 整個 App 覆蓋後清掉（舊的紀錄對不上新資料）
    static func reset(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: locallyOrderedEventsKey)
    }

    private static func ids(_ key: String, _ defaults: UserDefaults) -> Set<UUID> {
        Set((defaults.stringArray(forKey: key) ?? []).compactMap(UUID.init(uuidString:)))
    }

    private static func set(_ ids: Set<UUID>, _ key: String, _ defaults: UserDefaults) {
        defaults.set(ids.map(\.uuidString).sorted(), forKey: key)
    }
}
