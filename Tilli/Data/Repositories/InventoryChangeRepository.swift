//
//  InventoryChangeRepository.swift
//  Tilli
//
//  Created by Peiyun on 2025/1/12.
//

import CoreData
import Combine
import os

class InventoryChangeRepository: ObservableObject {
    private let context: NSManagedObjectContext
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Tilli", category: "InventoryChangeRepository")

    init(container: NSPersistentContainer = PersistenceController.shared.container) {
        self.context = container.viewContext
    }

    // MARK: - Create

    /// 在 context 建立一筆庫存異動 entity，**不存檔**。
    /// 異動一律跟著結帳、作廢或商品存檔一起寫入，由呼叫端的 Repository 和其他變更在同一次 save 完成。
    static func insertChange(
        _ change: InventoryChangeModel,
        eventId: UUID,
        deviceName: String = DeviceName.current(),
        at date: Date,
        in context: NSManagedObjectContext
    ) {
        let entity = CDInventoryChangeEntity.make(from: change, in: context)
        entity.deviceName = deviceName
        entity.eventId = eventId
    }

    // MARK: - Read

    /// 取得指定場次的所有異動紀錄
    func fetchChanges(forEventId eventId: UUID) -> [InventoryChangeModel] {
        let request: NSFetchRequest<CDInventoryChangeEntity> = CDInventoryChangeEntity.fetchRequest()
        request.predicate = NSPredicate(format: "eventId == %@", eventId as CVarArg)
        request.sortDescriptors = [NSSortDescriptor(key: "timestamp", ascending: false)]

        do {
            let result = try context.fetch(request)
            return result.map { $0.toModel() }
        } catch {
            logger.error("fetch inventory changes for event failed: \(String(describing: error), privacy: .public)")
            return []
        }
    }
}
