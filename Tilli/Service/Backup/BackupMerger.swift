//
//  BackupMerger.swift
//  Tilli
//
//  單一場次檔合併的純規則（場次設定、收款碼要不要採用檔案的版本），不碰 CoreData；寫入由 `BackupImporter` 負責。
//  場次設定與收款碼整份跟著擁有者：要不要採用檔案的版本只看擁有者，不逐欄比較。
//

import Foundation

/// 合併結果畫面的提示（只提示，不擋）
enum MergeNotice: Equatable {
    /// 這台已刪除這個場次：維持刪除，交易照樣併入
    case mergedIntoDeletedEvent(eventName: String)
}

enum BackupMerger {

    /// 合併時要不要採用檔案的設定（場次、收款碼共用）。管理權固定，擁有者不會因為合併改變：
    /// 1. 這台沒有 → 採用（擁有者照檔案）
    /// 2. 這台是擁有者 → 不採用
    /// 3. 這台不是擁有者 → 檔案的擁有者跟這台記的相同、而且檔案就是擁有者匯出的，才採用
    /// 沒有擁有者資料時：這台的視為 `thisDevice`，檔案的視為匯出那台（`fileDeviceId`）。
    static func adoptsIncoming(local: Ownership?, incoming: Ownership,
                               fileDeviceId: UUID?, thisDevice: UUID) -> Bool {
        guard let local else { return true }
        let localOwner = local.deviceId ?? thisDevice
        guard localOwner != thisDevice else { return false }
        let incomingOwner = incoming.deviceId ?? fileDeviceId
        return incomingOwner == localOwner && fileDeviceId == localOwner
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
