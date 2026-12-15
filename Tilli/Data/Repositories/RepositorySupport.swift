//
//  RepositorySupport.swift
//  Tilli
//
//  各 Repository 共用的 CoreData 操作（唯一一份）：依 id 取一筆、存檔失敗撤回、建立場次的交易索引。
//

import CoreData
import os

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Tilli", category: "RepositorySupport")

extension NSManagedObjectContext {

    /// 依 `id` 取一筆（不排除已軟刪除的）。找不到回傳 nil；查詢失敗記錄後回傳 nil。
    func fetchOne<T: NSManagedObject>(_ type: T.Type, id: UUID) -> T? {
        guard let entityName = type.entity().name else {
            logger.error("fetchOne failed: no entity name for \(String(describing: type), privacy: .public)")
            return nil
        }
        let request = NSFetchRequest<T>(entityName: entityName)
        request.predicate = NSPredicate(format: "id == %@", id as CVarArg)
        request.fetchLimit = 1
        do {
            return try fetch(request).first
        } catch {
            logger.error("fetchOne failed: \(entityName, privacy: .public) error=\(String(describing: error), privacy: .public)")
            return nil
        }
    }

    /// 存檔。成功回傳 true；失敗記錄 `label`、`rollback()` 撤回所有未存的變更並回傳 false。
    func saveOrRollback(_ label: String) -> Bool {
        do {
            try save()
            return true
        } catch {
            logger.error("save failed: \(label, privacy: .public) error=\(String(describing: error), privacy: .public)")
            rollback()
            return false
        }
    }

    /// 場次全部交易（含已作廢）建立的索引，給刪除守衛用。查詢失敗記錄後回傳 nil，呼叫端保守拒絕。
    func transactionIndex(forEventId eventId: UUID) -> TransactionIndex? {
        let request: NSFetchRequest<CDTransactionEntity> = CDTransactionEntity.fetchRequest()
        request.predicate = NSPredicate(format: "eventId == %@", eventId as CVarArg)
        do {
            return TransactionIndex(transactions: try fetch(request).map { $0.toModel() })
        } catch {
            logger.error("transactionIndex failed: error=\(String(describing: error), privacy: .public)")
            return nil
        }
    }
}
