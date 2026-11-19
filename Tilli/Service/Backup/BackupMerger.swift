//
//  BackupMerger.swift
//  Tilli
//
//  備份檔合併規則（spec §9）：純函式，不碰 CoreData。
//  B = local（這台），A = incoming（備份檔）。
//  `propose` 套用不需詢問的部分並列出待確認清單；`resolve` 依使用者的選擇產生要寫入的結果，
//  由 Importer 寫進 CoreData（刪除、復原走 SoftDeleteOps，庫存走 StockRecalculator）。
//

import Foundation

// MARK: - 型別

/// 合併清單裡的一筆資料
enum MergeItemRef: Hashable {
    case event(UUID)
    case category(UUID)
    case product(UUID)
    case bundle(eventId: UUID, id: UUID)
    case discount(eventId: UUID, id: UUID)
    case qrCode(UUID)
}

/// 「另一台刪除了這些資料」清單的一列
struct DeletionCandidate: Equatable {
    let ref: MergeItemRef
    let name: String
    let eventId: UUID?
    let eventName: String?
    /// 場次在這台的交易筆數（其他種類為 0）
    let localTransactionCount: Int
    /// 場次在這台有交易時預設不勾，其餘預設勾選
    let defaultSelected: Bool
}

/// 另一台刪除、但這台有交易使用的商品／類別：不能刪，只提示
struct BlockedDeletion: Equatable {
    let ref: MergeItemRef
    let name: String
    let eventName: String
}

/// 「這些場次在這台已刪除，要復原嗎？」清單的一列；兩個原因可同時成立
struct RestoreCandidate: Equatable {
    let eventId: UUID
    let eventName: String
    /// 另一台在這台刪除之後復原或修改過
    let restoredElsewhere: Bool
    /// 另一台帶來、這台沒有的這個場次的交易筆數
    let newTransactionCount: Int
}

struct MergeProposal: Equatable {
    /// 套用 §9.1、§9.2 不需詢問的部分後的「B 的完整新狀態」；待確認的項目維持 B 的版本
    let merged: BackupSnapshot
    let deletions: [DeletionCandidate]
    let blocked: [BlockedDeletion]
    let restores: [RestoreCandidate]
    let newTransactionCount: Int
    let newProductCount: Int
    /// 列在刪除清單的場次底下、A 跟著場次一起刪掉（`deletedWithEvent`）的類別與商品。
    /// 場次沒勾刪除時，這些子項跟場次一起保留（`updatedAt = now`），下次合併不再問。
    var keptWithEvent: [UUID: [MergeItemRef]] = [:]
    /// 復原清單上、A 的版本比 B 新的場次：勾選復原時採用 A 的欄位（套餐、折扣仍逐筆合併）
    var newerIncomingEvents: [UUID: EventRecord] = [:]
    /// 刪除清單上、A 已永久刪除（`purgedAt`）的場次：勾選刪除時帶上 A 的 `purgedAt`
    var purgedIncomingEvents: [UUID: Date] = [:]
}

struct MergeDecision: Equatable {
    var delete: Set<MergeItemRef>
    var restoreEventIds: Set<UUID>
}

struct MergeResult: Equatable {
    /// 已套用「保留」（`updatedAt = now`）與套餐、折扣、收款碼的刪除。
    /// 勾選刪除、A 已永久刪除的場次在這裡帶 `purgedAt`、`deletedAt` 仍為 nil（由 Importer 的 SoftDeleteOps 標記）
    let snapshot: BackupSnapshot
    /// 只含 event／category／product，由 Importer 用 SoftDeleteOps 套用
    let deletions: [MergeItemRef]
    /// Importer 存檔成功後刪這些套餐照片檔
    let deletedBundleImageIds: [UUID]
    /// 由 Importer 用 `SoftDeleteOps.restoreEvent` 復原
    let restoreEventIds: [UUID]
    /// 要由 StockRecalculator 重算庫存的商品
    let affectedProductIds: Set<UUID>
}

/// 合併時的時間比較一律到毫秒：備份檔存到毫秒、CoreData 存到微秒，
/// 不這樣比，合併自己匯出的檔會把同一份資料誤判成「另一份比較新」。
enum BackupTimestamp {
    /// 四捨五入到毫秒（與備份檔的 ISO 8601 寫法一致）
    static func milliseconds(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1000).rounded())
    }

    static func isNewer(_ a: Date, than b: Date) -> Bool {
        milliseconds(a) > milliseconds(b)
    }
}

// MARK: - 合併

enum BackupMerger {

    /// 這台沒有的收款碼排在這台的收款碼後面：依傳入（檔案裡）的順序，sortOrder 從這台最大值 + 1 起算。
    /// 合併與單一場次覆蓋共用。
    static func appendingNewQRCodes(_ newCodes: [QRCodeModel], after localSortOrders: [Int]) -> [QRCodeModel] {
        let start = (localSortOrders.max() ?? -1) + 1
        return newCodes.enumerated().map { offset, code in
            var placed = code
            placed.sortOrder = start + offset
            return placed
        }
    }

    static func propose(local: BackupSnapshot, incoming: BackupSnapshot) -> MergeProposal {
        var merged = local

        // §9.1 流水帳：以 id 聯集，B 已有的不覆蓋
        let newTransactions = appendingNew(incoming.transactions, to: &merged.transactions)
        appendingNew(incoming.voids, to: &merged.voids)
        appendingNew(incoming.inventoryChanges, to: &merged.inventoryChanges)

        let index = TransactionIndex(transactions: local.transactions)
        let localTransactionCount = Dictionary(grouping: local.transactions, by: \.eventId).mapValues(\.count)
        let newTransactionCount = Dictionary(grouping: newTransactions, by: \.eventId).mapValues(\.count)

        var askDelete: [AskDelete] = []
        var blocked: [(group: UUID?, item: BlockedDeletion)] = []
        var restores: [RestoreCandidate] = []

        // 場次（含 JSON 內每一筆套餐、折扣）
        let events = mergeDocuments(local: local.events, incoming: incoming.events)
        let incomingEvents = Dictionary(incoming.events.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let localEvents = Dictionary(local.events.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        merged.events = events.merged.map { record in
            var record = record
            if let localRecord = localEvents[record.id], let incomingRecord = incomingEvents[record.id] {
                record.bundles = mergeDocuments(local: localRecord.bundles, incoming: incomingRecord.bundles).merged
                record.discounts = mergeDocuments(local: localRecord.discounts,
                                                  incoming: incomingRecord.discounts).merged
                // 永久刪除不會被另一份「只是刪除」的版本救回
                if record.deletedAt != nil, record.purgedAt == nil {
                    record.purgedAt = localRecord.purgedAt ?? incomingRecord.purgedAt
                }
            }
            return record
        }
        let eventNames = Dictionary(merged.events.map { ($0.id, $0.title) }, uniquingKeysWith: { a, _ in a })

        var listedEventIds = Set<UUID>()
        var newerIncomingEvents: [UUID: EventRecord] = [:]
        var purgedIncomingEvents: [UUID: Date] = [:]
        for pair in events.askDelete {
            listedEventIds.insert(pair.local.id)
            if let purgedAt = pair.incoming.purgedAt { purgedIncomingEvents[pair.local.id] = purgedAt }
            let count = localTransactionCount[pair.local.id] ?? 0
            askDelete.append(AskDelete(group: pair.local.id, kind: .event, candidate: DeletionCandidate(
                ref: .event(pair.local.id), name: pair.local.title, eventId: pair.local.id,
                eventName: pair.local.title, localTransactionCount: count, defaultSelected: count == 0)))
        }
        for pair in events.localDeletedIncomingAlive where pair.local.purgedAt == nil {
            let elsewhere = BackupTimestamp.isNewer(pair.incoming.updatedAt, than: pair.local.deletedAt ?? .distantPast)
            let count = newTransactionCount[pair.local.id] ?? 0
            guard elsewhere || count > 0 else { continue }
            restores.append(RestoreCandidate(eventId: pair.local.id, eventName: pair.local.title,
                                             restoredElsewhere: elsewhere, newTransactionCount: count))
            if BackupTimestamp.isNewer(pair.incoming.updatedAt, than: pair.local.updatedAt) {
                newerIncomingEvents[pair.local.id] = pair.incoming
            }
        }

        // A 刪了場次、B 在那之後改過而不問就保留的場次：A 跟著場次一起刪的子項也一起保留
        let keptEventIds = Set(local.events.filter {
            $0.deletedAt == nil && incomingEvents[$0.id]?.deletedAt != nil && !listedEventIds.contains($0.id)
        }.map(\.id))
        var keptWithEvent: [UUID: [MergeItemRef]] = [:]

        // 類別、商品
        let categories = mergeDocuments(local: local.categories, incoming: incoming.categories)
        merged.categories = categories.merged
        for pair in categories.askDelete {
            let ref = MergeItemRef.category(pair.local.id)
            let eventId = pair.local.eventId
            if let eventId, listedEventIds.contains(eventId) {
                if pair.incoming.deletedWithEvent { keptWithEvent[eventId, default: []].append(ref) }
                continue
            }
            if let eventId, keptEventIds.contains(eventId), pair.incoming.deletedWithEvent { continue }
            let eventName = eventId.flatMap { eventNames[$0] }
            if index.hasTransaction(categoryId: pair.local.id) {
                blocked.append((eventId, BlockedDeletion(ref: ref, name: pair.local.name, eventName: eventName ?? "")))
            } else {
                askDelete.append(AskDelete(group: eventId, kind: .category, candidate: DeletionCandidate(
                    ref: ref, name: pair.local.name, eventId: eventId, eventName: eventName,
                    localTransactionCount: 0, defaultSelected: true)))
            }
        }

        let products = mergeDocuments(local: local.products, incoming: incoming.products)
        merged.products = products.merged
        for pair in products.askDelete {
            let ref = MergeItemRef.product(pair.local.id)
            let eventId = pair.local.eventId
            if listedEventIds.contains(eventId) {
                if pair.incoming.deletedWithEvent { keptWithEvent[eventId, default: []].append(ref) }
                continue
            }
            if keptEventIds.contains(eventId), pair.incoming.deletedWithEvent { continue }
            if index.hasTransaction(productId: pair.local.id) {
                blocked.append((eventId, BlockedDeletion(ref: ref, name: pair.local.name,
                                                         eventName: eventNames[eventId] ?? "")))
            } else {
                askDelete.append(AskDelete(group: eventId, kind: .product, candidate: DeletionCandidate(
                    ref: ref, name: pair.local.name, eventId: eventId, eventName: eventNames[eventId],
                    localTransactionCount: 0, defaultSelected: true)))
            }
        }

        // 套餐、折扣：場次列在清單上、或這台已刪除場次時不另外列
        for localEvent in local.events where !listedEventIds.contains(localEvent.id) && localEvent.deletedAt == nil {
            guard let incomingEvent = incomingEvents[localEvent.id] else { continue }
            let eventName = eventNames[localEvent.id]
            for pair in mergeDocuments(local: localEvent.bundles, incoming: incomingEvent.bundles).askDelete {
                askDelete.append(AskDelete(group: localEvent.id, kind: .bundle, candidate: DeletionCandidate(
                    ref: .bundle(eventId: localEvent.id, id: pair.local.id), name: pair.local.name,
                    eventId: localEvent.id, eventName: eventName, localTransactionCount: 0, defaultSelected: true)))
            }
            for pair in mergeDocuments(local: localEvent.discounts, incoming: incomingEvent.discounts).askDelete {
                askDelete.append(AskDelete(group: localEvent.id, kind: .discount, candidate: DeletionCandidate(
                    ref: .discount(eventId: localEvent.id, id: pair.local.id),
                    name: pair.local.displayText(currency: localEvent.currency),
                    eventId: localEvent.id, eventName: eventName, localTransactionCount: 0, defaultSelected: true)))
            }
        }

        // 套餐照片跟著勝出的套餐；A 勝出但檔案沒有照片時保留 B 的（合併不靜默刪除）
        for record in merged.events {
            guard let localRecord = localEvents[record.id] else { continue }
            let localBundles = Dictionary(localRecord.bundles.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for bundle in record.bundles where localBundles[bundle.id] != bundle {
                if let image = incoming.bundleImages[bundle.id] { merged.bundleImages[bundle.id] = image }
            }
        }
        for record in merged.events where localEvents[record.id] == nil {
            for bundle in record.bundles {
                if let image = incoming.bundleImages[bundle.id] { merged.bundleImages[bundle.id] = image }
            }
        }

        // 收款碼：以 id 合併，只新增不取代；這台沒有的接在這台的收款碼後面
        let qrCodes = mergeDocuments(local: local.qrCodes, incoming: incoming.qrCodes)
        let localQRCodeIds = Set(local.qrCodes.map(\.id))
        let placed = Dictionary(
            appendingNewQRCodes(incoming.qrCodes.filter { !localQRCodeIds.contains($0.id) },
                                after: local.qrCodes.map(\.sortOrder)).map { ($0.id, $0) },
            uniquingKeysWith: { a, _ in a })
        merged.qrCodes = qrCodes.merged.map { placed[$0.id] ?? $0 }
        for pair in qrCodes.askDelete {
            askDelete.append(AskDelete(group: nil, kind: .qrCode, candidate: DeletionCandidate(
                ref: .qrCode(pair.local.id), name: pair.local.name, eventId: nil, eventName: nil,
                localTransactionCount: 0, defaultSelected: true)))
        }

        // 個人資料：較新者勝；單一場次檔沒有個人資料
        if let incomingProfile = incoming.profile {
            if let localProfile = local.profile {
                if BackupTimestamp.isNewer(incomingProfile.updatedAt, than: localProfile.updatedAt) {
                    merged.profile = incomingProfile
                }
            } else {
                merged.profile = incomingProfile
            }
        }

        // 清單依場次分組（照這台的場次順序），收款碼放最後
        let eventOrder = Dictionary(merged.events.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        func groupRank(_ group: UUID?) -> Int {
            group.flatMap { eventOrder[$0] } ?? Int.max
        }
        let sortedDeletions = askDelete.enumerated().sorted { lhs, rhs in
            let l = (groupRank(lhs.element.group), lhs.element.kind.rawValue, lhs.offset)
            let r = (groupRank(rhs.element.group), rhs.element.kind.rawValue, rhs.offset)
            return l < r
        }.map(\.element.candidate)
        let sortedBlocked = blocked.enumerated().sorted { lhs, rhs in
            (groupRank(lhs.element.group), lhs.offset) < (groupRank(rhs.element.group), rhs.offset)
        }.map(\.element.item)

        let localProductIds = Set(local.products.map(\.id))
        let newProductCount = incoming.products.filter { !localProductIds.contains($0.id) && $0.deletedAt == nil }.count

        return MergeProposal(merged: merged, deletions: sortedDeletions, blocked: sortedBlocked, restores: restores,
                             newTransactionCount: newTransactions.count, newProductCount: newProductCount,
                             keptWithEvent: keptWithEvent, newerIncomingEvents: newerIncomingEvents,
                             purgedIncomingEvents: purgedIncomingEvents)
    }

    static func resolve(_ p: MergeProposal, local: BackupSnapshot, decision: MergeDecision, now: Date) -> MergeResult {
        var snapshot = p.merged
        var deletions: [MergeItemRef] = []
        var deletedBundleImageIds: [UUID] = []

        for candidate in p.deletions {
            let selected = decision.delete.contains(candidate.ref)
            switch candidate.ref {
            case .event(let id):
                if selected {
                    deletions.append(candidate.ref)
                    if let purgedAt = p.purgedIncomingEvents[id] {
                        updateEvent(id, in: &snapshot) { $0.purgedAt = purgedAt }
                    }
                } else {
                    updateEvent(id, in: &snapshot) { $0.updatedAt = now }
                    for child in p.keptWithEvent[id] ?? [] { touch(child, in: &snapshot, now: now) }
                }
            case .category, .product:
                if selected { deletions.append(candidate.ref) } else { touch(candidate.ref, in: &snapshot, now: now) }
            case .bundle(let eventId, let id):
                updateEvent(eventId, in: &snapshot) { event in
                    guard let i = event.bundles.firstIndex(where: { $0.id == id }) else { return }
                    if selected { event.bundles[i].deletedAt = now }
                    event.bundles[i].updatedAt = now
                    event.updatedAt = now
                }
                if selected {
                    snapshot.bundleImages[id] = nil
                    deletedBundleImageIds.append(id)
                }
            case .discount(let eventId, let id):
                updateEvent(eventId, in: &snapshot) { event in
                    guard let i = event.discounts.firstIndex(where: { $0.id == id }) else { return }
                    if selected { event.discounts[i].deletedAt = now }
                    event.discounts[i].updatedAt = now
                    event.updatedAt = now
                }
            case .qrCode(let id):
                guard let i = snapshot.qrCodes.firstIndex(where: { $0.id == id }) else { continue }
                if selected {
                    snapshot.qrCodes[i].deletedAt = now
                    snapshot.qrCodes[i].imageData = nil
                }
                snapshot.qrCodes[i].updatedAt = now
            }
        }

        let restoreEventIds = p.restores.map(\.eventId).filter { decision.restoreEventIds.contains($0) }
        // 勾選復原、A 的版本較新：採用 A 的欄位；deletedAt 由 Importer 的 SoftDeleteOps.restoreEvent 清掉
        for id in restoreEventIds {
            guard let newer = p.newerIncomingEvents[id] else { continue }
            updateEvent(id, in: &snapshot) { event in
                var replaced = newer
                replaced.deletedAt = event.deletedAt
                replaced.purgedAt = event.purgedAt
                replaced.bundles = event.bundles
                replaced.discounts = event.discounts
                event = replaced
            }
        }

        return MergeResult(snapshot: snapshot, deletions: deletions, deletedBundleImageIds: deletedBundleImageIds,
                           restoreEventIds: restoreEventIds,
                           affectedProductIds: affectedProductIds(merged: p.merged, local: local,
                                                                  deletions: deletions,
                                                                  restoreEventIds: restoreEventIds))
    }

    /// 刪除清單依 `defaultSelected`，復原清單全勾
    static func defaultDecision(for p: MergeProposal) -> MergeDecision {
        MergeDecision(delete: Set(p.deletions.filter(\.defaultSelected).map(\.ref)),
                      restoreEventIds: Set(p.restores.map(\.eventId)))
    }

    // MARK: - 文件類的共用規則（§9.2）

    private struct Pair<T> {
        let local: T
        let incoming: T
    }

    private struct DocumentMerge<T> {
        /// B 的順序，後面接只在 A 的
        var merged: [T] = []
        /// A 已刪、B 還在，且 B 沒有在 A 刪除之後改過或保留過
        var askDelete: [Pair<T>] = []
        /// A 還在、B 已刪（維持刪除；場次看要不要列入復原清單）
        var localDeletedIncomingAlive: [Pair<T>] = []
    }

    private static func mergeDocuments<T: MergeableDocument>(local: [T], incoming: [T]) -> DocumentMerge<T> {
        var result = DocumentMerge<T>()
        let incomingById = Dictionary(incoming.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let localIds = Set(local.map(\.id))

        for localItem in local {
            guard let incomingItem = incomingById[localItem.id] else {
                result.merged.append(localItem)
                continue
            }
            switch (localItem.deletedAt, incomingItem.deletedAt) {
            case (nil, nil), (.some, .some):
                // 兩邊都在或都刪：updatedAt 較新者勝，同時間留 B 的
                let incomingWins = BackupTimestamp.isNewer(incomingItem.updatedAt, than: localItem.updatedAt)
                result.merged.append(incomingWins ? incomingItem : localItem)
            case (nil, .some(let deletedAt)):
                result.merged.append(localItem)
                // B 在 A 刪除之後改過或選過保留：不再問
                if !BackupTimestamp.isNewer(localItem.updatedAt, than: deletedAt) {
                    result.askDelete.append(Pair(local: localItem, incoming: incomingItem))
                }
            case (.some, nil):
                result.merged.append(localItem)
                result.localDeletedIncomingAlive.append(Pair(local: localItem, incoming: incomingItem))
            }
        }
        // 只在 A：加入（tombstone 也加入）
        result.merged += incoming.filter { !localIds.contains($0.id) }
        return result
    }

    /// 流水帳：把 B 沒有的 id 接在後面，回傳新併入的
    @discardableResult
    private static func appendingNew<T: Identifiable>(_ incoming: [T], to local: inout [T]) -> [T] where T.ID == UUID {
        let existing = Set(local.map(\.id))
        let new = incoming.filter { !existing.contains($0.id) }
        local += new
        return new
    }

    // MARK: - 清單排序

    private enum CandidateKind: Int {
        case event, category, product, bundle, discount, qrCode
    }

    private struct AskDelete {
        let group: UUID?
        let kind: CandidateKind
        let candidate: DeletionCandidate
    }

    // MARK: - resolve 的寫入

    private static func updateEvent(_ id: UUID, in snapshot: inout BackupSnapshot, _ change: (inout EventRecord) -> Void) {
        guard let i = snapshot.events.firstIndex(where: { $0.id == id }) else { return }
        change(&snapshot.events[i])
    }

    /// 保留的類別／商品：`updatedAt = now`，下次合併不再問
    private static func touch(_ ref: MergeItemRef, in snapshot: inout BackupSnapshot, now: Date) {
        switch ref {
        case .category(let id):
            if let i = snapshot.categories.firstIndex(where: { $0.id == id }) { snapshot.categories[i].updatedAt = now }
        case .product(let id):
            if let i = snapshot.products.firstIndex(where: { $0.id == id }) { snapshot.products[i].updatedAt = now }
        case .event, .bundle, .discount, .qrCode:
            break
        }
    }

    /// 要重算庫存的商品：有新異動、新作廢（生效的作廢可能換一筆）、紀錄採用 A 的版本、被刪除或復原的
    private static func affectedProductIds(merged: BackupSnapshot, local: BackupSnapshot,
                                           deletions: [MergeItemRef], restoreEventIds: [UUID]) -> Set<UUID> {
        var ids = Set<UUID>()

        let localChangeIds = Set(local.inventoryChanges.map(\.id))
        ids.formUnion(merged.inventoryChanges.filter { !localChangeIds.contains($0.id) }.map(\.productId))

        let localVoidIds = Set(local.voids.map(\.id))
        let newlyVoided = Set(merged.voids.filter { !localVoidIds.contains($0.id) }.map(\.transactionId))
        for transaction in merged.transactions where newlyVoided.contains(transaction.id) {
            ids.formUnion(transaction.items.map(\.productId))
        }

        let localProducts = Dictionary(local.products.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        ids.formUnion(merged.products.filter { localProducts[$0.id] != $0 }.map(\.id))

        var deletedEvents = Set<UUID>(), deletedCategories = Set<UUID>()
        for ref in deletions {
            switch ref {
            case .event(let id): deletedEvents.insert(id)
            case .category(let id): deletedCategories.insert(id)
            case .product(let id): ids.insert(id)
            case .bundle, .discount, .qrCode: break
            }
        }
        let touchedEvents = deletedEvents.union(restoreEventIds)
        ids.formUnion(merged.products.filter {
            touchedEvents.contains($0.eventId) || deletedCategories.contains($0.categoryId)
        }.map(\.id))
        return ids
    }
}

// MARK: - 文件類共通欄位

private protocol MergeableDocument: Equatable {
    var id: UUID { get }
    var updatedAt: Date { get }
    var deletedAt: Date? { get }
}

extension EventRecord: MergeableDocument {}
extension CategoryRecord: MergeableDocument {}
extension ProductRecord: MergeableDocument {}
extension BundleModel: MergeableDocument {}
extension DiscountModel: MergeableDocument {}
extension QRCodeModel: MergeableDocument {}
