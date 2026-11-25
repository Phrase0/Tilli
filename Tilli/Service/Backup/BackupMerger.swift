//
//  BackupMerger.swift
//  Tilli
//
//  單一場次檔合併的純規則（spec §9.3、§9.3b），不碰 CoreData；寫入由 `BackupImporter` 負責。
//  場次設定與收款碼整份跟著擁有者：要不要採用檔案的版本只看擁有者，不逐欄比較。
//

import Foundation

/// 合併結果畫面的提示（只提示，不擋）
enum MergeNotice: Equatable {
    /// 擁有權在這次合併換成別台：這台之後只能收銀、作廢
    case ownershipMovedAway(eventName: String, ownerName: String)
    /// 這台是擁有者，檔案來自以為自己還是擁有者的那台：它在交出管理之後改的設定沒有採用
    case staleSettingsIgnored(eventName: String)
    /// 這台已刪除這個場次：維持刪除，交易照樣併入
    case mergedIntoDeletedEvent(eventName: String)
}

enum BackupMerger {

    /// 合併時要不要採用檔案的設定與擁有者（場次、收款碼共用）：
    /// 1. 這台沒有 → 採用
    /// 2. 擁有者不同 → `since` 較晚的那邊（擁有權換過手，以最後一次為準）
    /// 3. 擁有者相同 → 檔案是擁有者匯出的、且擁有者不是這台才採用（幫手之間互傳不改設定）
    /// 沒有擁有者資料時：這台的視為 `thisDevice`，檔案的視為匯出那台（`fileDeviceId`）。
    static func adoptsIncoming(local: Ownership?, incoming: Ownership,
                               fileDeviceId: UUID?, thisDevice: UUID) -> Bool {
        guard let local else { return true }
        let localOwner = local.deviceId ?? thisDevice
        let incomingOwner = incoming.deviceId ?? fileDeviceId
        if localOwner != incomingOwner {
            return (incoming.since ?? .distantPast) > (local.since ?? .distantPast)
        }
        return fileDeviceId != nil && fileDeviceId == incomingOwner && incomingOwner != thisDevice
    }

    /// 這台沒有的收款碼排在這台的收款碼後面：依傳入（檔案裡）的順序，sortOrder 從這台最大值 + 1 起算。
    static func appendingNewQRCodes(_ newCodes: [QRCodeModel], after localSortOrders: [Int]) -> [QRCodeModel] {
        let start = (localSortOrders.max() ?? -1) + 1
        return newCodes.enumerated().map { offset, code in
            var placed = code
            placed.sortOrder = start + offset
            return placed
        }
    }
}
