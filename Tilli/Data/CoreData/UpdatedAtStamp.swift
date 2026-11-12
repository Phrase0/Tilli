//
//  UpdatedAtStamp.swift
//  Tilli
//
//  統一的寫入時間戳入口：設定 `updatedAt`。
//

import CoreData

extension NSManagedObject {

    /// 設定 `updatedAt`。批次寫入時傳入同一個 `date`，讓同一批的 `updatedAt` 完全一致。
    func touch(at date: Date = Date()) {
        guard Self.hasUpdatedAt(entity) else {
            assertionFailure("\(entity.name ?? "?") 沒有 updatedAt 欄位")
            return
        }
        setValue(date, forKey: "updatedAt")
    }

    /// 判斷 entity 是否有 `updatedAt` 欄位（與 assertion 拆開，方便測試）。
    static func hasUpdatedAt(_ entity: NSEntityDescription) -> Bool {
        entity.attributesByName["updatedAt"] != nil
    }
}
