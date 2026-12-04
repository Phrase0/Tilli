//
//  LedgerWriter.swift
//  Tilli
//
//  流水帳的唯一寫入點：結帳、作廢、庫存重算。
//  交易／作廢紀錄、庫存異動、商品庫存在同一次存檔完成，失敗時全部撤回。
//

import CoreData
import os

final class LedgerWriter: ObservableObject {
    private let context: NSManagedObjectContext
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Tilli", category: "LedgerWriter")

    init(container: NSPersistentContainer = PersistenceController.shared.container) {
        self.context = container.viewContext
    }

    /// 結帳寫入：交易、銷售扣庫存異動、商品庫存在**同一次存檔**完成。
    /// 找不到場次或存檔失敗回傳 false，失敗時全部撤回（交易、異動、庫存都不留）。
    /// `stockUpdates` 是各商品結帳後的庫存（`CheckoutRecorder.stockUpdates`），可以是負數（超賣）。
    func recordCheckout(
        _ record: CheckoutRecorder.Record,
        stockUpdates: [UUID: Int],
        deviceName: String = DeviceName.current()
    ) -> Bool {
        guard let eventEntity = context.fetchOne(CDEventEntity.self, id: record.transaction.eventId) else {
            logger.error("recordCheckout: event not found")
            return false
        }
        let now = Date()

        let transaction = CDTransactionEntity.make(from: record.transaction, in: context)
        transaction.deviceName = deviceName

        insertLedgerChanges(record.inventoryChanges, stockUpdates: stockUpdates,
                            eventId: eventEntity.id, deviceName: deviceName, at: now)

        return context.saveOrRollback("LedgerWriter.recordCheckout")
    }

    /// 作廢寫入：作廢紀錄、（回流時）作廢回流異動、商品庫存在**同一次存檔**完成。
    /// 同一筆交易已有作廢紀錄、有回流異動卻找不到場次、或存檔失敗時回傳 false，什麼都不留。
    /// `stockUpdates` 是各商品回流後的庫存（`VoidRecorder.stockUpdates`）。
    func recordVoid(
        _ record: VoidRecorder.Record,
        stockUpdates: [UUID: Int],
        deviceName: String = DeviceName.current()
    ) -> Bool {
        let existing: NSFetchRequest<CDTransactionVoidEntity> = CDTransactionVoidEntity.fetchRequest()
        existing.predicate = NSPredicate(format: "transactionId == %@", record.void.transactionId as CVarArg)
        existing.fetchLimit = 1
        guard (try? context.count(for: existing)) == 0 else {
            logger.error("recordVoid: transaction already voided or check failed")
            return false
        }
        let now = Date()

        if !record.inventoryChanges.isEmpty {
            guard let eventEntity = context.fetchOne(CDEventEntity.self, id: record.void.eventId) else {
                logger.error("recordVoid: event not found for restock")
                return false
            }
            insertLedgerChanges(record.inventoryChanges, stockUpdates: stockUpdates,
                                eventId: eventEntity.id, deviceName: deviceName, at: now)
        }

        let void = CDTransactionVoidEntity.make(from: record.void, in: context)
        void.deviceName = deviceName

        return context.saveOrRollback("LedgerWriter.recordVoid")
    }

    /// 依庫存異動重算指定商品的 `stock` 並存檔（推導規則在 `InventoryLedger`）。存檔失敗回傳 false 並撤回。
    func recomputeStock(productIds: Set<UUID>) -> Bool {
        StockRecalculator.recompute(productIds: productIds, in: context)
        return context.saveOrRollback("LedgerWriter.recomputeStock")
    }

    /// 建立異動 entity 並套用庫存，不存檔（給 recordCheckout／recordVoid 共用）
    private func insertLedgerChanges(
        _ changes: [InventoryChangeModel],
        stockUpdates: [UUID: Int],
        eventId: UUID,
        deviceName: String,
        at date: Date
    ) {
        let productIds = Set(changes.map(\.productId)).union(stockUpdates.keys)
        let products = fetchProductEntities(by: productIds)

        for change in changes {
            InventoryChangeRepository.insertChange(
                change, eventId: eventId, deviceName: deviceName, at: date, in: context
            )
        }
        for (productId, newStock) in stockUpdates {
            guard let product = products[productId] else { continue }
            product.stock = Int32(clamping: newStock)
        }
    }

    private func fetchProductEntities(by productIds: Set<UUID>) -> [UUID: CDProductEntity] {
        guard !productIds.isEmpty else { return [:] }
        let request: NSFetchRequest<CDProductEntity> = CDProductEntity.fetchRequest()
        request.predicate = NSPredicate(format: "id IN %@", Array(productIds))
        let entities = (try? context.fetch(request)) ?? []
        return Dictionary(entities.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }
}
