//
//  OwnershipTransfer.swift
//  Tilli
//
//  換新手機（spec §9.6）：舊手機的換機檔分享出去後，這台擁有的場次與收款碼交給換機代碼，
//  這台之後只能收銀；新手機覆蓋換機檔時由 `BackupImporter.overwrite` 改成新手機擁有。
//  交出去的場次與收款碼記為可「改由這台管理」，沒換成時可以拿回來。
//

import Foundation
import CoreData

enum OwnershipTransfer {

    /// 把這台擁有的場次與收款碼交給 `code`（`ownerSince` = now）。存檔失敗回傳 false 並撤回。
    @discardableResult
    static func handOver(to code: UUID, context: NSManagedObjectContext, now: Date,
                         defaults: UserDefaults = .standard) -> Bool {
        let me = DeviceIdentity.current
        let handedOver = Ownership(deviceId: code, deviceName: nil, since: now)
        var eventIds = Set<UUID>()
        var qrCodeIds = Set<UUID>()
        for event in (try? context.fetch(CDEventEntity.fetchRequest())) ?? [] where event.ownership.isOwned(by: me) {
            event.ownership = handedOver
            eventIds.insert(event.id)
        }
        for qrCode in (try? context.fetch(CDQRCodeEntity.fetchRequest())) ?? [] where qrCode.ownership.isOwned(by: me) {
            qrCode.ownership = handedOver
            qrCodeIds.insert(qrCode.id)
        }
        do {
            try context.save()
        } catch {
            context.rollback()
            print("OwnershipTransfer 存檔失敗: \(error)")
            return false
        }
        OwnershipLocalState.addClaimable(eventIds: eventIds, qrCodeIds: qrCodeIds, defaults: defaults)
        NotificationCenter.default.post(name: .localDataDidChange, object: nil)
        return true
    }
}
