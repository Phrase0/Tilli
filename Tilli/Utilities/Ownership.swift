//
//  Ownership.swift
//  Tilli
//
//  場次與收款碼的擁有者（spec §9.2）：建立它的那台。不是擁有者的手機只能用，不能改設定（§9.7）。
//  - `ownerDeviceId == nil`：沒有擁有者資料（舊紀錄、舊格式檔案），視為這台擁有。
//  - 換新手機交出去後，擁有者是換機代碼（一個新的 UUID），這台就不是擁有者了（§9.6）。
//  這台本機的紀錄（不進備份）：可以「改由這台管理」的場次與收款碼、自己排過順序的場次。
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

    /// 這台成為擁有者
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
    static let claimableEventsKey = "ownershipClaimableEventIds"
    static let claimableQRCodesKey = "ownershipClaimableQRCodeIds"
    static let locallyOrderedEventsKey = "ownershipLocallyOrderedEventIds"

    // MARK: 可以「改由這台管理」（§9.6：整個 App 覆蓋來的、這台換機交出去的）

    static func claimableEventIds(defaults: UserDefaults = .standard) -> Set<UUID> { ids(claimableEventsKey, defaults) }
    static func claimableQRCodeIds(defaults: UserDefaults = .standard) -> Set<UUID> { ids(claimableQRCodesKey, defaults) }

    static func setClaimable(eventIds: Set<UUID>, qrCodeIds: Set<UUID>, defaults: UserDefaults = .standard) {
        set(eventIds, claimableEventsKey, defaults)
        set(qrCodeIds, claimableQRCodesKey, defaults)
    }

    static func addClaimable(eventIds: Set<UUID>, qrCodeIds: Set<UUID>, defaults: UserDefaults = .standard) {
        set(claimableEventIds(defaults: defaults).union(eventIds), claimableEventsKey, defaults)
        set(claimableQRCodeIds(defaults: defaults).union(qrCodeIds), claimableQRCodesKey, defaults)
    }

    static func removeClaimable(eventIds: Set<UUID>, qrCodeIds: Set<UUID>, defaults: UserDefaults = .standard) {
        set(claimableEventIds(defaults: defaults).subtracting(eventIds), claimableEventsKey, defaults)
        set(claimableQRCodeIds(defaults: defaults).subtracting(qrCodeIds), claimableQRCodesKey, defaults)
    }

    // MARK: 不是擁有者時自己排過順序的場次（§9.7：擁有者傳新版來也保留這台的順序）

    static func isLocallyOrdered(_ eventId: UUID, defaults: UserDefaults = .standard) -> Bool {
        ids(locallyOrderedEventsKey, defaults).contains(eventId)
    }

    static func markLocallyOrdered(_ eventId: UUID, defaults: UserDefaults = .standard) {
        set(ids(locallyOrderedEventsKey, defaults).union([eventId]), locallyOrderedEventsKey, defaults)
    }

    /// 整個 App 覆蓋後清掉（舊的紀錄對不上新資料）
    static func reset(defaults: UserDefaults = .standard) {
        for key in [claimableEventsKey, claimableQRCodesKey, locallyOrderedEventsKey] {
            defaults.removeObject(forKey: key)
        }
    }

    private static func ids(_ key: String, _ defaults: UserDefaults) -> Set<UUID> {
        Set((defaults.stringArray(forKey: key) ?? []).compactMap(UUID.init(uuidString:)))
    }

    private static func set(_ ids: Set<UUID>, _ key: String, _ defaults: UserDefaults) {
        defaults.set(ids.map(\.uuidString).sorted(), forKey: key)
    }
}
