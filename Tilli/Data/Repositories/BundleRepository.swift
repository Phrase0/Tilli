//
//  BundleRepository.swift
//  Tilli
//
//  套餐／組合（`CDBundleEntity`）的讀寫。依 `eventId` 查場次底下的套餐；刪除一律軟刪除（標 `deletedAt`、清照片）。
//  不是場次擁有者時只能改排序，內容變更、新增、刪除都拒絕。
//

import CoreData
import Combine
import os

final class BundleRepository: ObservableObject {
    private let context: NSManagedObjectContext
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Tilli", category: "BundleRepository")

    init(container: NSPersistentContainer = PersistenceController.shared.container) {
        self.context = container.viewContext
    }

    // MARK: - Query

    /// 場次的套餐／組合，依顯示順序（`sortedForDisplay`）。`includeDeleted` 為 false 時排除已軟刪除的。
    /// 查詢失敗記錄後回傳空陣列（只給顯示用；守衛不可用這個判斷「沒有套餐」）。
    func fetchBundles(forEventId eventId: UUID, includeDeleted: Bool = false) -> [BundleModel] {
        guard let entities = try? context.fetchBundleEntities(forEventId: eventId, includeDeleted: includeDeleted) else {
            return []
        }
        return entities.map { $0.toModel() }.sortedForDisplay()
    }

    // MARK: - Write

    /// 新增或更新場次的套餐／組合（以 id 對應；`sortOrder` 照 model 寫）。不在清單內的套餐不動，刪除走 `softDelete`。
    /// 已軟刪除的套餐只更新欄位、維持刪除（照片不寫）。
    /// 不是擁有者時只能改排序：送來的必須正好是場次目前全部未刪除的套餐，且排序以外的內容不變。
    /// 找不到場次（含已刪除）、任一 id 屬於別的場次、不是擁有者卻改了排序以外的內容、查詢或存檔失敗回傳 false，整次不寫。
    func save(_ bundles: [BundleModel], forEventId eventId: UUID) -> Bool {
        let eventRequest: NSFetchRequest<CDEventEntity> = CDEventEntity.fetchRequest()
        eventRequest.predicate = SoftDelete.and(NSPredicate(format: "id == %@", eventId as CVarArg))
        eventRequest.fetchLimit = 1
        guard let event = try? context.fetch(eventRequest).first else {
            logger.error("save: event not found")
            return false
        }
        guard !bundles.isEmpty else { return true }

        let request: NSFetchRequest<CDBundleEntity> = CDBundleEntity.fetchRequest()
        request.predicate = NSPredicate(format: "id IN %@", bundles.map(\.id))
        let existing: [UUID: CDBundleEntity]
        do {
            existing = Dictionary(try context.fetch(request).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        } catch {
            logger.error("save fetch failed: \(String(describing: error), privacy: .public)")
            return false
        }
        guard existing.values.allSatisfy({ $0.eventId == eventId }) else {
            logger.error("save: bundle belongs to another event")
            return false
        }

        let ownedHere = event.ownership.isOwnedByThisDevice
        if !ownedHere {
            guard let stored = try? context.fetchBundleEntities(forEventId: eventId) else { return false }
            let storedById = Dictionary(stored.map { ($0.id, Self.ignoringOrder($0.toModel())) },
                                        uniquingKeysWith: { a, _ in a })
            let submittedById = Dictionary(bundles.map { ($0.id, Self.ignoringOrder($0)) },
                                           uniquingKeysWith: { a, _ in a })
            guard submittedById.count == bundles.count, storedById == submittedById else {
                logger.error("save: not owner, bundle content change rejected")
                return false
            }
        }

        for bundle in bundles {
            if let entity = existing[bundle.id] {
                entity.update(from: bundle)
            } else {
                _ = CDBundleEntity.make(from: bundle, eventId: eventId, in: context)
            }
        }
        guard context.saveOrRollback("BundleRepository.save") else { return false }
        if !ownedHere { OwnershipLocalState.markLocallyOrdered(eventId) }
        return true
    }

    /// 軟刪除套餐／組合：標 `deletedAt`、清掉照片（`deletedWithEvent` 維持 false）。
    /// 找不到（含已刪除）、場次不存在或已刪除、不是擁有者或存檔失敗回傳 false。
    func softDelete(_ id: UUID, now: Date = Date()) -> Bool {
        let request: NSFetchRequest<CDBundleEntity> = CDBundleEntity.fetchRequest()
        request.predicate = SoftDelete.and(NSPredicate(format: "id == %@", id as CVarArg))
        request.fetchLimit = 1
        do {
            guard let entity = try context.fetch(request).first,
                  let event = activeEvent(entity.eventId), event.ownership.isOwnedByThisDevice else {
                return false
            }
            entity.deletedAt = now
            entity.imageData = nil
            return context.saveOrRollback("BundleRepository.softDelete")
        } catch {
            logger.error("softDelete fetch failed: \(String(describing: error), privacy: .public)")
            return false
        }
    }

    /// 依排序畫面拖曳後的順序，把 sortOrder 重新編號 0…n-1（已刪除或找不到的 id 略過）。
    /// 不是擁有者時排序只存這台（記為這台排過）。查詢或存檔失敗回傳 false
    func updateOrder(_ ids: [UUID]) -> Bool {
        guard !ids.isEmpty else { return true }
        let request: NSFetchRequest<CDBundleEntity> = CDBundleEntity.fetchRequest()
        request.predicate = SoftDelete.and(NSPredicate(format: "id IN %@", ids))
        do {
            let entities = try context.fetch(request)
            let byId = Dictionary(entities.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for (index, id) in ids.enumerated() {
                byId[id]?.sortOrder = Int16(clamping: index)
            }
            guard context.saveOrRollback("BundleRepository.updateOrder") else { return false }
            for eventId in Set(entities.map(\.eventId)) where !isEditable(eventId: eventId) {
                OwnershipLocalState.markLocallyOrdered(eventId)
            }
            return true
        } catch {
            logger.error("updateOrder fetch failed: \(String(describing: error), privacy: .public)")
            return false
        }
    }

    // MARK: - Helpers

    /// 比較內容時忽略的欄位：排序（不是擁有者也能改）
    private static func ignoringOrder(_ bundle: BundleModel) -> BundleModel {
        var copy = bundle
        copy.sortOrder = 0
        return copy
    }

    /// 未刪除的場次（找不到或已刪除為 nil）
    private func activeEvent(_ eventId: UUID) -> CDEventEntity? {
        let request: NSFetchRequest<CDEventEntity> = CDEventEntity.fetchRequest()
        request.predicate = SoftDelete.and(NSPredicate(format: "id == %@", eventId as CVarArg))
        request.fetchLimit = 1
        return try? context.fetch(request).first
    }

    /// 這台是不是這個場次的擁有者（找不到場次資料時視為這台）
    private func isEditable(eventId: UUID) -> Bool {
        context.fetchOne(CDEventEntity.self, id: eventId)?.ownership.isOwnedByThisDevice ?? true
    }
}
