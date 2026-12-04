//
//  InventoryLedger.swift
//  Tilli
//
//  庫存的唯一推導：商品庫存 = 該商品所有庫存異動加總，可以是負數（超賣）。
//

import Foundation

enum InventoryLedger {

    /// 依商品加總異動。
    ///
    /// `.voidRestock` 只有在 `voidId` 等於該交易「有效作廢」（`voidIndex.voidRecord(for:)`）的 id 時才計入，
    /// 所以兩台各作廢一次同一筆交易時只回補一次。`voidId` 為 nil 的回流照計（單機寫入）。
    static func stock(changes: [InventoryChangeModel], voidIndex: TransactionVoidIndex) -> [UUID: Int] {
        var result: [UUID: Int] = [:]
        for change in changes where isCounted(change, voidIndex: voidIndex) {
            result[change.productId, default: 0] += change.change
        }
        return result
    }

    /// 這筆異動有沒有計入庫存：作廢回流只有對應「有效作廢」的才算，其他異動都算。
    /// Excel 的庫存異動分頁也用它決定要列哪些回流。
    static func isCounted(_ change: InventoryChangeModel, voidIndex: TransactionVoidIndex) -> Bool {
        guard change.reason == .voidRestock,
              let voidId = change.voidId,
              let transactionId = change.transactionId else { return true }
        return voidIndex.voidRecord(for: transactionId)?.id == voidId
    }
}
