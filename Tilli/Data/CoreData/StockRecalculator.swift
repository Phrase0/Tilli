//
//  StockRecalculator.swift
//  Tilli
//
//  依庫存異動重算商品 `stock`（推導規則在 `InventoryLedger`）。不存檔，由呼叫端與其他寫入同一次存檔。
//

import CoreData

enum StockRecalculator {

    /// 重算指定商品所屬場次的庫存並寫回 `stock`（數值有變才 `touch`）。
    /// 場次內沒有任何異動的商品庫存為 0。
    static func recompute(productIds: Set<UUID>, in context: NSManagedObjectContext) {
        guard !productIds.isEmpty else { return }

        let productRequest: NSFetchRequest<CDProductEntity> = CDProductEntity.fetchRequest()
        productRequest.predicate = NSPredicate(format: "id IN %@", Array(productIds))
        guard let products = try? context.fetch(productRequest), !products.isEmpty else { return }

        let eventIds = Set(products.map(\.eventId))
        let changeRequest: NSFetchRequest<CDInventoryChangeEntity> = CDInventoryChangeEntity.fetchRequest()
        changeRequest.predicate = NSPredicate(format: "productId IN %@", Array(productIds))
        let changes = ((try? context.fetch(changeRequest)) ?? []).map { $0.toModel() }

        let voidRequest: NSFetchRequest<CDTransactionVoidEntity> = CDTransactionVoidEntity.fetchRequest()
        voidRequest.predicate = NSPredicate(format: "eventId IN %@", Array(eventIds))
        let voids = ((try? context.fetch(voidRequest)) ?? []).map { $0.toModel() }

        let stocks = InventoryLedger.stock(changes: changes, voidIndex: TransactionVoidIndex(voids: voids))
        let now = Date()
        for product in products {
            let derived = Int32(clamping: stocks[product.id] ?? 0)
            guard product.stock != derived else { continue }
            product.stock = derived
            product.touch(at: now)
        }
    }
}
