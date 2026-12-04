//
//  TransactionDataManager.swift
//  Tilli
//
//  Created by Peiyun on 2025/7/30.
//  Updated by Peiyun on 2025/9/3 - 簡化為查詢專用
//

import CoreData
import Combine
import os

/// TransactionDataManager: 專門用於查詢 Transaction 數據
/// 注意：Transaction 的 CRUD 操作已移至 EventDataManager
/// 這個 class 主要用於查詢和統計用途
class TransactionRepository: ObservableObject {
    private let context: NSManagedObjectContext
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Tilli", category: "TransactionRepository")

    init(container: NSPersistentContainer = PersistenceController.shared.container) {
        self.context = container.viewContext
    }

    // MARK: - Read Operations Only (Transaction CRUD moved to EventDataManager)

    /// 取得指定 Event 的交易記錄
    /// 按 displayDate（優先 occurredAt，否則 timestamp）排序
    func fetchTransactions(forEventId eventId: UUID) -> [TransactionModel] {
        let request: NSFetchRequest<CDTransactionEntity> = CDTransactionEntity.fetchRequest()
        request.predicate = NSPredicate(format: "eventId == %@", eventId as CVarArg)

        do {
            let result = try context.fetch(request)
            let transactions = result.compactMap { $0.toModel() }
            // 按 displayDate 排序
            return transactions.sorted { $0.displayDate > $1.displayDate }
        } catch {
            logger.error("fetch transactions for event failed: \(String(describing: error), privacy: .public)")
            return []
        }
    }

    /// 取得指定 Event 的作廢紀錄
    func fetchVoids(forEventId eventId: UUID) -> [TransactionVoidModel] {
        let request: NSFetchRequest<CDTransactionVoidEntity> = CDTransactionVoidEntity.fetchRequest()
        request.predicate = NSPredicate(format: "eventId == %@", eventId as CVarArg)

        do {
            return try context.fetch(request).map { $0.toModel() }
        } catch {
            logger.error("fetch voids for event failed: \(String(describing: error), privacy: .public)")
            return []
        }
    }

    /// 場次的有效交易摘要（排除已作廢交易的筆數與總金額）
    func effectiveSummary(forEventId eventId: UUID) -> (count: Int, total: Decimal) {
        let voidIndex = TransactionVoidIndex(voids: fetchVoids(forEventId: eventId))
        return voidIndex.effective(fetchTransactions(forEventId: eventId)).summary
    }

    /// 多個場次的有效交易摘要：交易與作廢紀錄各查一次，再依場次分組，
    /// 每個場次的結果與 `effectiveSummary(forEventId:)` 相同。沒有交易的場次是 (0, 0)；查詢失敗記錄後當成沒有交易。
    func effectiveSummaries(forEventIds eventIds: [UUID]) -> [UUID: (count: Int, total: Decimal)] {
        guard !eventIds.isEmpty else { return [:] }
        let transactionRequest: NSFetchRequest<CDTransactionEntity> = CDTransactionEntity.fetchRequest()
        transactionRequest.predicate = NSPredicate(format: "eventId IN %@", eventIds)
        let voidRequest: NSFetchRequest<CDTransactionVoidEntity> = CDTransactionVoidEntity.fetchRequest()
        voidRequest.predicate = NSPredicate(format: "eventId IN %@", eventIds)

        var transactions: [TransactionModel] = []
        var voids: [TransactionVoidModel] = []
        do {
            transactions = try context.fetch(transactionRequest).compactMap { $0.toModel() }
            voids = try context.fetch(voidRequest).map { $0.toModel() }
        } catch {
            logger.error("fetch summaries for events failed: \(String(describing: error), privacy: .public)")
            transactions = []
            voids = []
        }

        let transactionsByEvent = Dictionary(grouping: transactions, by: \.eventId)
        let voidsByEvent = Dictionary(grouping: voids, by: \.eventId)
        return Dictionary(eventIds.map { eventId in
            // 與單一場次版本相同：同場次的作廢紀錄建索引，交易依 displayDate 新到舊加總
            let voidIndex = TransactionVoidIndex(voids: voidsByEvent[eventId] ?? [])
            let sorted = (transactionsByEvent[eventId] ?? []).sorted { $0.displayDate > $1.displayDate }
            return (eventId, voidIndex.effective(sorted).summary)
        }, uniquingKeysWith: { first, _ in first })
    }

    /// 根據場次和日期範圍查詢交易記錄（用於多日場次報表）
    /// 使用 displayDate（優先 occurredAt，否則 timestamp）進行日期篩選
    func fetchTransactions(forEventId eventId: UUID, dateRange: DateInterval?) -> [TransactionModel] {
        let request: NSFetchRequest<CDTransactionEntity> = CDTransactionEntity.fetchRequest()

        // 建立 eventId 條件
        let eventPredicate = NSPredicate(format: "eventId == %@", eventId as CVarArg)

        // 如果有日期範圍，加入 OR 條件（timestamp 或 occurredAt 在範圍內）
        if let range = dateRange {
            let timestampPredicate = NSPredicate(
                format: "timestamp >= %@ AND timestamp < %@",
                range.start as NSDate,
                range.end as NSDate
            )
            let occurredAtPredicate = NSPredicate(
                format: "occurredAt >= %@ AND occurredAt < %@",
                range.start as NSDate,
                range.end as NSDate
            )
            let datePredicate = NSCompoundPredicate(orPredicateWithSubpredicates: [
                timestampPredicate,
                occurredAtPredicate
            ])

            // 組合：eventId AND (timestamp OR occurredAt)
            request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
                eventPredicate,
                datePredicate
            ])
        } else {
            request.predicate = eventPredicate
        }

        do {
            let result = try context.fetch(request)
            var transactions = result.compactMap { $0.toModel() }

            // 如果有指定日期範圍，使用 displayDate 進行精確篩選（半開區間 [start, end)，與 `TransactionIndex` 一致）
            if let range = dateRange {
                transactions = transactions.filter { transaction in
                    transaction.displayDate >= range.start && transaction.displayDate < range.end
                }
            }

            // 按 displayDate 排序
            return transactions.sorted { $0.displayDate > $1.displayDate }
        } catch {
            logger.error("fetch transactions in date range failed: \(String(describing: error), privacy: .public)")
            return []
        }
    }
}
