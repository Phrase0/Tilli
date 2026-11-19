//
//  BackupMergerTests.swift
//  TilliTests
//
//  合併規則（spec §9）：純函式，兩份快照進、合併結果與待確認清單出。
//  測試名稱的編號對應 spec §12.1。B = local（這台），A = incoming（備份檔）。
//

import XCTest
@testable import Tilli

final class BackupMergerTests: XCTestCase {

    private let base: TimeInterval = 1_800_000_000
    private func t(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: base + seconds) }

    private let eventId = UUID()
    private let categoryId = UUID()
    private let productId = UUID()

    // MARK: - Fixtures

    private func snapshot(events: [EventRecord] = [], categories: [CategoryRecord] = [],
                          products: [ProductRecord] = [], transactions: [TransactionModel] = [],
                          voids: [TransactionVoidModel] = [], changes: [InventoryChangeModel] = [],
                          qrCodes: [QRCodeModel] = [], profile: UserProfileModel? = nil,
                          bundleImages: [UUID: Data] = [:]) -> BackupSnapshot {
        BackupSnapshot(manifest: BackupManifest(createdAt: t(0)), events: events, categories: categories,
                       products: products, transactions: transactions, voids: voids,
                       inventoryChanges: changes, qrCodes: qrCodes, profile: profile,
                       bundleImages: bundleImages)
    }

    private func event(_ id: UUID? = nil, title: String = "南港", updatedAt: Date, deletedAt: Date? = nil,
                       purgedAt: Date? = nil, bundles: [BundleModel] = [],
                       discounts: [DiscountModel] = []) -> EventRecord {
        EventRecord(id: id ?? eventId, updatedAt: updatedAt, title: title, currency: "TWD", dateType: "single",
                    startDate: t(0), createdAt: t(0), deletedAt: deletedAt, purgedAt: purgedAt,
                    bundles: bundles, discounts: discounts)
    }

    private func category(_ id: UUID? = nil, name: String = "甜點", eventId: UUID? = nil, updatedAt: Date,
                          deletedAt: Date? = nil, deletedWithEvent: Bool = false) -> CategoryRecord {
        CategoryRecord(id: id ?? categoryId, updatedAt: updatedAt, name: name, eventId: eventId ?? self.eventId,
                       createdAt: t(0), deletedAt: deletedAt, deletedWithEvent: deletedWithEvent)
    }

    private func product(_ id: UUID? = nil, name: String = "抹茶大福", price: Decimal = 70, updatedAt: Date,
                         deletedAt: Date? = nil, deletedWithEvent: Bool = false,
                         eventId: UUID? = nil) -> ProductRecord {
        ProductRecord(id: id ?? productId, updatedAt: updatedAt, name: name, categoryId: categoryId,
                      eventId: eventId ?? self.eventId, price: price, stock: 10, createdAt: t(0),
                      deletedAt: deletedAt, deletedWithEvent: deletedWithEvent)
    }

    private func transaction(_ id: UUID = UUID(), eventId: UUID? = nil, productId: UUID? = nil,
                             price: Decimal = 70, quantity: Int = 1, total: Decimal = 70) -> TransactionModel {
        let item = SummaryItemModel.mock(productId: productId ?? self.productId, name: "抹茶大福", price: price,
                                         categoryId: categoryId, quantity: quantity, timestamp: t(5))
        return TransactionModel.mock(id: id, eventId: eventId ?? self.eventId, eventTitle: "南港", items: [item],
                                     totalAmount: total, timestamp: t(5))
    }

    private func change(_ id: UUID = UUID(), productId: UUID? = nil, delta: Int = -1,
                        transactionId: UUID? = nil) -> InventoryChangeModel {
        InventoryChangeModel(id: id, productId: productId ?? self.productId, change: delta, reason: .salesOut,
                             transactionId: transactionId, timestamp: t(5), eventId: eventId)
    }

    private func void(_ id: UUID = UUID(), transactionId: UUID) -> TransactionVoidModel {
        TransactionVoidModel(id: id, transactionId: transactionId, eventId: eventId, voidedAt: t(6),
                             reason: .other, note: nil, restocked: false)
    }

    private func bundle(_ id: UUID = UUID(), name: String = "套餐", price: Decimal = 100,
                        updatedAt: Date, deletedAt: Date? = nil) -> BundleModel {
        var b = BundleModel(id: id, name: name, price: price, mode: .fixed, productIds: [productId],
                            createdAt: t(0), updatedAt: updatedAt)
        b.deletedAt = deletedAt
        return b
    }

    private func discount(_ id: UUID = UUID(), value: Decimal = 10, updatedAt: Date,
                          deletedAt: Date? = nil) -> DiscountModel {
        DiscountModel(id: id, type: .amount, value: value, updatedAt: updatedAt, deletedAt: deletedAt)
    }

    private func qr(_ id: UUID = UUID(), name: String, updatedAt: Date, deletedAt: Date? = nil) -> QRCodeModel {
        QRCodeModel(id: id, name: name, imageData: Data([1, 2]), sortOrder: 0, createdAt: t(0),
                    updatedAt: updatedAt, deletedAt: deletedAt)
    }

    private func keepAll(_ p: MergeProposal) -> MergeDecision {
        MergeDecision(delete: [], restoreEventIds: [])
    }

    // MARK: - H. 流水帳

    func testLedgerUnion_53_54_55() {
        let shared = UUID(), sharedVoid = UUID(), sharedChange = UUID()
        let localOnly = transaction()
        let incomingOnly = transaction()
        let localShared = transaction(shared, total: 70)
        let incomingShared = transaction(shared, total: 999)
        let local = snapshot(
            transactions: [localOnly, localShared],
            voids: [void(sharedVoid, transactionId: shared)],
            changes: [change(sharedChange, delta: -1)])
        let incomingVoid = void(transactionId: incomingOnly.id)
        let incomingChange = change(delta: -2)
        let incoming = snapshot(
            transactions: [incomingShared, incomingOnly],
            voids: [void(sharedVoid, transactionId: incomingOnly.id), incomingVoid],
            changes: [change(sharedChange, delta: -9), incomingChange])

        let p = BackupMerger.propose(local: local, incoming: incoming)

        XCTAssertEqual(p.merged.transactions.map(\.id), [localOnly.id, shared, incomingOnly.id])
        XCTAssertEqual(p.merged.transactions.first { $0.id == shared }?.totalAmount, 70, "B 已有的不覆蓋")
        XCTAssertEqual(p.merged.voids.map(\.id), [sharedVoid, incomingVoid.id])
        XCTAssertEqual(p.merged.voids.first?.transactionId, shared)
        XCTAssertEqual(p.merged.inventoryChanges.map(\.id), [sharedChange, incomingChange.id])
        XCTAssertEqual(p.merged.inventoryChanges.first?.change, -1)
        XCTAssertEqual(p.newTransactionCount, 1)
    }

    // MARK: - I. 文件類

    func testOnlyInIncomingIsAdded_58() {
        let local = snapshot(events: [event(updatedAt: t(10))])
        let incoming = snapshot(events: [event(updatedAt: t(10))],
                                categories: [category(updatedAt: t(10))],
                                products: [product(updatedAt: t(10))])

        let p = BackupMerger.propose(local: local, incoming: incoming)

        XCTAssertEqual(p.merged.categories, incoming.categories)
        XCTAssertEqual(p.merged.products, incoming.products)
        XCTAssertEqual(p.newProductCount, 1)
        XCTAssertTrue(p.deletions.isEmpty)
    }

    func testIncomingTombstoneAddedHidden_59() {
        let tombstone = product(updatedAt: t(20), deletedAt: t(20))
        let local = snapshot(events: [event(updatedAt: t(10))])
        let incoming = snapshot(events: [event(updatedAt: t(10))], products: [tombstone])

        let p = BackupMerger.propose(local: local, incoming: incoming)

        XCTAssertEqual(p.merged.products, [tombstone])
        XCTAssertEqual(p.newProductCount, 0, "tombstone 不算新增商品")
        XCTAssertTrue(p.deletions.isEmpty)
        XCTAssertTrue(p.blocked.isEmpty)
    }

    func testNewerUpdatedAtWinsBothDirections_60() {
        let otherId = UUID()
        let local = snapshot(products: [product(name: "B 新", updatedAt: t(20)),
                                        product(otherId, name: "B 舊", updatedAt: t(10))])
        let incoming = snapshot(products: [product(name: "A 舊", updatedAt: t(10)),
                                           product(otherId, name: "A 新", updatedAt: t(20))])

        let p = BackupMerger.propose(local: local, incoming: incoming)

        XCTAssertEqual(p.merged.products.map(\.name), ["B 新", "A 新"])
    }

    func testDeletedElsewhereListedWhenNoLocalTransactions_61() {
        let local = snapshot(events: [event(updatedAt: t(10))],
                             categories: [category(updatedAt: t(10))],
                             products: [product(updatedAt: t(10))])
        let incoming = snapshot(events: [event(updatedAt: t(10))],
                                categories: [category(updatedAt: t(10))],
                                products: [product(updatedAt: t(20), deletedAt: t(20))])

        let p = BackupMerger.propose(local: local, incoming: incoming)

        XCTAssertEqual(p.deletions, [DeletionCandidate(ref: .product(productId), name: "抹茶大福", eventId: eventId,
                                                       eventName: "南港", localTransactionCount: 0,
                                                       defaultSelected: true)])
        XCTAssertNil(p.merged.products.first?.deletedAt, "不自動刪")
        XCTAssertTrue(p.blocked.isEmpty)
    }

    func testDeletedProductWithLocalTransactionsIsBlocked_62() {
        let local = snapshot(events: [event(updatedAt: t(10))],
                             categories: [category(updatedAt: t(10))],
                             products: [product(updatedAt: t(10))],
                             transactions: [transaction()])
        let incoming = snapshot(events: [event(updatedAt: t(10))],
                                categories: [category(updatedAt: t(20), deletedAt: t(20))],
                                products: [product(updatedAt: t(20), deletedAt: t(20))])

        let p = BackupMerger.propose(local: local, incoming: incoming)

        XCTAssertTrue(p.deletions.isEmpty)
        XCTAssertEqual(p.blocked, [BlockedDeletion(ref: .category(categoryId), name: "甜點", eventName: "南港"),
                                   BlockedDeletion(ref: .product(productId), name: "抹茶大福", eventName: "南港")])
        XCTAssertNil(p.merged.products.first?.deletedAt)
        XCTAssertEqual(p.merged.products.first?.isDisabled, false, "不自動下架")
    }

    func testDeletedEventWithLocalTransactionsDefaultUnchecked_63() {
        let local = snapshot(events: [event(updatedAt: t(10))],
                             transactions: [transaction(), transaction()])
        let incoming = snapshot(events: [event(updatedAt: t(20), deletedAt: t(20))])

        let p = BackupMerger.propose(local: local, incoming: incoming)

        XCTAssertEqual(p.deletions, [DeletionCandidate(ref: .event(eventId), name: "南港", eventId: eventId,
                                                       eventName: "南港", localTransactionCount: 2,
                                                       defaultSelected: false)])
        XCTAssertEqual(BackupMerger.defaultDecision(for: p).delete, [])
    }

    func testDeletedEventWithoutTransactionsDefaultChecked_64() {
        let local = snapshot(events: [event(updatedAt: t(10))])
        let incoming = snapshot(events: [event(updatedAt: t(20), deletedAt: t(20))])

        let p = BackupMerger.propose(local: local, incoming: incoming)

        XCTAssertEqual(p.deletions.map(\.ref), [.event(eventId)])
        XCTAssertEqual(p.deletions.first?.defaultSelected, true)
        XCTAssertEqual(p.deletions.first?.localTransactionCount, 0)
        XCTAssertEqual(BackupMerger.defaultDecision(for: p).delete, [.event(eventId)])
    }

    /// R10：A 已永久刪除的場次，勾選刪除後帶上 A 的 purgedAt（交給 Importer 寫入）；保留則不帶
    func testSelectedEventDeletionCarriesIncomingPurgedAt() {
        let local = snapshot(events: [event(updatedAt: t(10))])
        let incoming = snapshot(events: [event(updatedAt: t(20), deletedAt: t(20), purgedAt: t(30))])

        let p = BackupMerger.propose(local: local, incoming: incoming)
        let deleted = BackupMerger.resolve(p, local: local, decision: BackupMerger.defaultDecision(for: p), now: t(40))
        let kept = BackupMerger.resolve(p, local: local, decision: MergeDecision(delete: [], restoreEventIds: []),
                                        now: t(40))

        XCTAssertEqual(deleted.deletions, [.event(eventId)])
        XCTAssertEqual(deleted.snapshot.events.first?.purgedAt, t(30))
        XCTAssertNil(deleted.snapshot.events.first?.deletedAt, "deletedAt 由 Importer 的 SoftDeleteOps 標記")
        XCTAssertNil(kept.snapshot.events.first?.purgedAt)
    }

    func testChildrenNotListedWhenEventListed_65() {
        let bundleId = UUID(), discountId = UUID()
        let local = snapshot(
            events: [event(updatedAt: t(10), bundles: [bundle(bundleId, updatedAt: t(10))],
                           discounts: [discount(discountId, updatedAt: t(10))])],
            categories: [category(updatedAt: t(10))],
            products: [product(updatedAt: t(10))],
            transactions: [transaction()])
        let incoming = snapshot(
            events: [event(updatedAt: t(20), deletedAt: t(20),
                           bundles: [bundle(bundleId, updatedAt: t(15), deletedAt: t(15))],
                           discounts: [discount(discountId, updatedAt: t(15), deletedAt: t(15))])],
            categories: [category(updatedAt: t(20), deletedAt: t(20), deletedWithEvent: true)],
            products: [product(updatedAt: t(20), deletedAt: t(20), deletedWithEvent: true)])

        let p = BackupMerger.propose(local: local, incoming: incoming)

        XCTAssertEqual(p.deletions.map(\.ref), [.event(eventId)])
        XCTAssertTrue(p.blocked.isEmpty, "有交易的子項也不另外提示")
    }

    func testLocalDeletionKeptWhenIncomingIsOlder_66() {
        let local = snapshot(events: [event(updatedAt: t(20), deletedAt: t(20))],
                             products: [product(updatedAt: t(20), deletedAt: t(20), deletedWithEvent: true)])
        let incoming = snapshot(events: [event(updatedAt: t(10))],
                                products: [product(updatedAt: t(10))])

        let p = BackupMerger.propose(local: local, incoming: incoming)

        XCTAssertEqual(p.merged.events, local.events)
        XCTAssertEqual(p.merged.products, local.products)
        XCTAssertTrue(p.deletions.isEmpty)
        XCTAssertTrue(p.blocked.isEmpty)
        XCTAssertTrue(p.restores.isEmpty)
    }

    func testRestoreCandidateWhenRestoredElsewhere_66b() {
        let local = snapshot(events: [event(updatedAt: t(10), deletedAt: t(10))])
        let incoming = snapshot(events: [event(title: "南港改", updatedAt: t(20))])

        let p = BackupMerger.propose(local: local, incoming: incoming)

        XCTAssertEqual(p.restores, [RestoreCandidate(eventId: eventId, eventName: "南港", restoredElsewhere: true,
                                                     newTransactionCount: 0)])
        XCTAssertEqual(p.merged.events.first?.deletedAt, t(10), "復原前維持刪除")
        XCTAssertEqual(BackupMerger.defaultDecision(for: p).restoreEventIds, [eventId])
    }

    /// R11：勾選復原、A 的版本較新 → 採用 A 的欄位；沒勾則維持 B 的版本
    func testRestoredEventTakesNewerIncomingFields_66b() {
        let bundleId = UUID()
        let local = snapshot(events: [event(updatedAt: t(10), deletedAt: t(10),
                                            bundles: [bundle(bundleId, name: "B 套餐", updatedAt: t(30))])])
        let incoming = snapshot(events: [event(title: "南港改", updatedAt: t(20),
                                               bundles: [bundle(bundleId, name: "A 套餐", updatedAt: t(15))])])
        let p = BackupMerger.propose(local: local, incoming: incoming)

        let restored = BackupMerger.resolve(p, local: local, decision: BackupMerger.defaultDecision(for: p), now: t(40))
        let record = restored.snapshot.events.first
        XCTAssertEqual(restored.restoreEventIds, [eventId])
        XCTAssertEqual(record?.title, "南港改")
        XCTAssertEqual(record?.updatedAt, t(20))
        XCTAssertEqual(record?.deletedAt, t(10), "deletedAt 由 Importer 的 restoreEvent 清掉")
        XCTAssertEqual(record?.bundles.map(\.name), ["B 套餐"], "套餐仍逐筆合併")

        let notRestored = BackupMerger.resolve(p, local: local, decision: keepAll(p), now: t(40))
        XCTAssertEqual(notRestored.snapshot.events.first?.title, "南港")
    }

    func testRestoredEventKeepsLocalFieldsWhenIncomingIsOlder_71() {
        let local = snapshot(events: [event(title: "B 版", updatedAt: t(20), deletedAt: t(20))])
        let incoming = snapshot(events: [event(title: "A 舊版", updatedAt: t(10))], transactions: [transaction()])
        let p = BackupMerger.propose(local: local, incoming: incoming)

        let r = BackupMerger.resolve(p, local: local, decision: BackupMerger.defaultDecision(for: p), now: t(40))

        XCTAssertEqual(r.restoreEventIds, [eventId])
        XCTAssertEqual(r.snapshot.events.first?.title, "B 版")
    }

    /// A 刪了場次、B 在那之後改過場次 → 場次不問就保留，A 跟著場次一起刪的子項也不列、不提示
    func testChildrenDeletedWithEventNotListedWhenEventKeptSilently() {
        let soloId = UUID()
        let local = snapshot(events: [event(title: "南港改", updatedAt: t(25))],
                             categories: [category(updatedAt: t(10))],
                             products: [product(updatedAt: t(10)), product(soloId, name: "單獨刪", updatedAt: t(5))],
                             transactions: [transaction()])
        let incoming = snapshot(events: [event(updatedAt: t(20), deletedAt: t(20))],
                                categories: [category(updatedAt: t(20), deletedAt: t(20), deletedWithEvent: true)],
                                products: [product(updatedAt: t(20), deletedAt: t(20), deletedWithEvent: true),
                                           product(soloId, name: "單獨刪", updatedAt: t(8), deletedAt: t(8))])

        let p = BackupMerger.propose(local: local, incoming: incoming)

        XCTAssertEqual(p.deletions.map(\.ref), [.product(soloId)], "只有 A 單獨刪的照一般規則列出")
        XCTAssertTrue(p.blocked.isEmpty)
        XCTAssertNil(p.merged.events.first?.deletedAt)
    }

    /// B 已刪除的場次：A 刪掉其中的套餐、折扣不列入刪除清單
    func testBundleInLocallyDeletedEventNotListed() {
        let bundleId = UUID(), discountId = UUID()
        let local = snapshot(events: [event(updatedAt: t(10), deletedAt: t(10),
                                            bundles: [bundle(bundleId, updatedAt: t(5))],
                                            discounts: [discount(discountId, updatedAt: t(5))])])
        let incoming = snapshot(events: [event(updatedAt: t(8),
                                               bundles: [bundle(bundleId, updatedAt: t(8), deletedAt: t(8))],
                                               discounts: [discount(discountId, updatedAt: t(8), deletedAt: t(8))])])

        let p = BackupMerger.propose(local: local, incoming: incoming)

        XCTAssertTrue(p.deletions.isEmpty)
        XCTAssertTrue(p.restores.isEmpty)
    }

    func testPurgedEventNeverRestoreCandidateButLedgerMerged() {
        let local = snapshot(events: [event(updatedAt: t(15), deletedAt: t(10), purgedAt: t(15))])
        let newTransaction = transaction()
        let incoming = snapshot(events: [event(updatedAt: t(20))], transactions: [newTransaction])

        let p = BackupMerger.propose(local: local, incoming: incoming)

        XCTAssertTrue(p.restores.isEmpty)
        XCTAssertEqual(p.merged.transactions.map(\.id), [newTransaction.id])
        XCTAssertEqual(p.merged.events.first?.purgedAt, t(15))
    }

    func testProductEditedAfterLocalDeleteStaysDeleted_66c() {
        let local = snapshot(categories: [category(updatedAt: t(10), deletedAt: t(10))],
                             products: [product(updatedAt: t(10), deletedAt: t(10))])
        let incoming = snapshot(categories: [category(name: "改", updatedAt: t(20))],
                                products: [product(name: "改", updatedAt: t(20))])

        let p = BackupMerger.propose(local: local, incoming: incoming)

        XCTAssertEqual(p.merged.categories, local.categories)
        XCTAssertEqual(p.merged.products, local.products)
        XCTAssertTrue(p.deletions.isEmpty)
        XCTAssertTrue(p.restores.isEmpty)
    }

    func testBothDeletedStaysDeleted_67() {
        let local = snapshot(events: [event(updatedAt: t(10), deletedAt: t(10))],
                             products: [product(updatedAt: t(10), deletedAt: t(10))])
        let incoming = snapshot(events: [event(updatedAt: t(30), deletedAt: t(20), purgedAt: t(30))],
                                products: [product(updatedAt: t(20), deletedAt: t(20))])

        let p = BackupMerger.propose(local: local, incoming: incoming)

        XCTAssertNotNil(p.merged.events.first?.deletedAt)
        XCTAssertEqual(p.merged.events.first?.purgedAt, t(30), "永久刪除跟著較新的場次帶過來")
        XCTAssertNotNil(p.merged.products.first?.deletedAt)
        XCTAssertTrue(p.deletions.isEmpty)
        XCTAssertTrue(p.restores.isEmpty)
    }

    func testPurgedAtKeptWhenLocalDeletedVersionIsNewer() {
        let local = snapshot(events: [event(updatedAt: t(40), deletedAt: t(40))])
        let incoming = snapshot(events: [event(updatedAt: t(30), deletedAt: t(20), purgedAt: t(30))])

        let p = BackupMerger.propose(local: local, incoming: incoming)

        XCTAssertEqual(p.merged.events.first?.purgedAt, t(30), "永久刪除不會被另一份刪除版本救回")
    }

    func testKeptItemNotAskedAgain_68() {
        let local = snapshot(events: [event(updatedAt: t(10))],
                             categories: [category(updatedAt: t(10))],
                             products: [product(updatedAt: t(10)), product(UUID(), name: "銅鑼燒", updatedAt: t(10))])
        let incoming = snapshot(events: [event(updatedAt: t(10))],
                                categories: [category(updatedAt: t(10))],
                                products: [product(updatedAt: t(20), deletedAt: t(20))])
        let p = BackupMerger.propose(local: local, incoming: incoming)
        XCTAssertEqual(p.deletions.count, 1)

        let result = BackupMerger.resolve(p, local: local, decision: keepAll(p), now: t(30))

        XCTAssertEqual(result.snapshot.products.first?.updatedAt, t(30), "保留的 updatedAt = now")
        XCTAssertEqual(result.snapshot.products.last?.updatedAt, t(10), "其他商品不動")
        let again = BackupMerger.propose(local: result.snapshot, incoming: incoming)
        XCTAssertTrue(again.deletions.isEmpty)
    }

    func testKeptEventNotAskedAgainIncludingChildrenDeletedWithIt_68() {
        let local = snapshot(events: [event(updatedAt: t(10))],
                             categories: [category(updatedAt: t(10))],
                             products: [product(updatedAt: t(10))])
        let incoming = snapshot(events: [event(updatedAt: t(20), deletedAt: t(20))],
                                categories: [category(updatedAt: t(20), deletedAt: t(20), deletedWithEvent: true)],
                                products: [product(updatedAt: t(20), deletedAt: t(20), deletedWithEvent: true)])
        let p = BackupMerger.propose(local: local, incoming: incoming)

        let result = BackupMerger.resolve(p, local: local, decision: keepAll(p), now: t(30))

        XCTAssertEqual(result.snapshot.events.first?.updatedAt, t(30))
        XCTAssertEqual(result.snapshot.categories.first?.updatedAt, t(30))
        XCTAssertEqual(result.snapshot.products.first?.updatedAt, t(30))
        let again = BackupMerger.propose(local: result.snapshot, incoming: incoming)
        XCTAssertTrue(again.deletions.isEmpty)
        XCTAssertTrue(again.blocked.isEmpty)
    }

    func testRedeletedElsewhereAskedAgain_69() {
        let local = snapshot(events: [event(updatedAt: t(10))],
                             products: [product(updatedAt: t(10))])
        let first = snapshot(events: [event(updatedAt: t(10))],
                             products: [product(updatedAt: t(20), deletedAt: t(20))])
        let p = BackupMerger.propose(local: local, incoming: first)
        let kept = BackupMerger.resolve(p, local: local, decision: keepAll(p), now: t(30)).snapshot

        let redeleted = snapshot(events: [event(updatedAt: t(10))],
                                 products: [product(updatedAt: t(40), deletedAt: t(40))])
        let again = BackupMerger.propose(local: kept, incoming: redeleted)

        XCTAssertEqual(again.deletions.map(\.ref), [.product(productId)])
    }

    func testRestoreCandidateForNewTransactionsIntoDeletedEvent_71() {
        let local = snapshot(events: [event(updatedAt: t(20), deletedAt: t(20))])
        let tx1 = transaction(), tx2 = transaction()
        let incoming = snapshot(events: [event(updatedAt: t(10))], transactions: [tx1, tx2])

        let p = BackupMerger.propose(local: local, incoming: incoming)

        XCTAssertEqual(p.restores, [RestoreCandidate(eventId: eventId, eventName: "南港", restoredElsewhere: false,
                                                     newTransactionCount: 2)])
        XCTAssertEqual(p.merged.transactions.map(\.id), [tx1.id, tx2.id], "沒勾也照樣併入")
        XCTAssertNotNil(p.merged.events.first?.deletedAt)
    }

    func testRestoreCandidateListsBothReasonsOnce_71b() {
        let local = snapshot(events: [event(updatedAt: t(10), deletedAt: t(10))])
        let incoming = snapshot(events: [event(updatedAt: t(20))], transactions: [transaction()])

        let p = BackupMerger.propose(local: local, incoming: incoming)

        XCTAssertEqual(p.restores, [RestoreCandidate(eventId: eventId, eventName: "南港", restoredElsewhere: true,
                                                     newTransactionCount: 1)])
    }

    func testBundleAndDiscountMergePerItem_72() {
        let x = UUID(), y = UUID(), added = UUID(), d1 = UUID(), d2 = UUID()
        let local = snapshot(events: [event(updatedAt: t(30),
                                            bundles: [bundle(x, name: "X 舊", updatedAt: t(10)),
                                                      bundle(y, name: "Y B改", updatedAt: t(30))],
                                            discounts: [discount(d1, value: 10, updatedAt: t(10)),
                                                        discount(d2, value: 5, updatedAt: t(10))])])
        let incoming = snapshot(
            events: [event(updatedAt: t(20),
                           bundles: [bundle(x, name: "X A改", updatedAt: t(20)),
                                     bundle(y, name: "Y 舊", updatedAt: t(10)),
                                     bundle(added, name: "新套餐", updatedAt: t(20))],
                           discounts: [discount(d1, value: 20, updatedAt: t(20)),
                                       discount(d2, value: 5, updatedAt: t(20), deletedAt: t(20))])],
            bundleImages: [x: Data([9]), added: Data([8])])

        let p = BackupMerger.propose(local: local, incoming: incoming)

        let merged = p.merged.events.first
        XCTAssertEqual(merged?.bundles.map(\.name), ["X A改", "Y B改", "新套餐"])
        XCTAssertEqual(merged?.discounts.first?.value, 20)
        XCTAssertNil(merged?.discounts.last?.deletedAt, "折扣刪除要詢問")
        XCTAssertEqual(p.deletions.map(\.ref), [.discount(eventId: eventId, id: d2)])
        XCTAssertEqual(p.deletions.first?.eventName, "南港")
        XCTAssertEqual(p.merged.bundleImages, [x: Data([9]), added: Data([8])])
    }

    func testQRCodesAddedNeverReplaced_73() {
        let q1 = UUID(), q2 = UUID(), q3 = UUID()
        let local = snapshot(qrCodes: [qr(q1, name: "B 的", updatedAt: t(10)),
                                       qr(q2, name: "共用舊", updatedAt: t(10))])
        let incoming = snapshot(qrCodes: [qr(q2, name: "共用新", updatedAt: t(20)),
                                          qr(q3, name: "A 的", updatedAt: t(10))])

        let p = BackupMerger.propose(local: local, incoming: incoming)

        XCTAssertEqual(p.merged.qrCodes.map(\.name), ["B 的", "共用新", "A 的"])
    }

    /// R18：這台沒有的收款碼接在這台的收款碼後面（max + 1…，依檔案裡的順序），不跟這台的 sortOrder 撞號
    func testNewQRCodesAppendedAfterLocalSortOrder() {
        func code(_ name: String, sortOrder: Int, id: UUID = UUID()) -> QRCodeModel {
            QRCodeModel(id: id, name: name, imageData: Data([1]), sortOrder: sortOrder, createdAt: t(0), updatedAt: t(10))
        }
        let shared = UUID()
        let local = snapshot(qrCodes: [code("B 的 0", sortOrder: 0), code("共用", sortOrder: 1, id: shared),
                                       code("B 的 4", sortOrder: 4)])
        let incoming = snapshot(qrCodes: [code("A 的 1", sortOrder: 1), code("共用", sortOrder: 0, id: shared),
                                          code("A 的 0", sortOrder: 0)])

        let merged = BackupMerger.propose(local: local, incoming: incoming).merged.qrCodes

        let order = Dictionary(uniqueKeysWithValues: merged.map { ($0.name, $0.sortOrder) })
        XCTAssertEqual(order["B 的 0"], 0)
        XCTAssertEqual(order["共用"], 1, "兩台都有的維持這台的位置")
        XCTAssertEqual(order["B 的 4"], 4)
        XCTAssertEqual(order["A 的 1"], 5, "依檔案裡的順序接在後面")
        XCTAssertEqual(order["A 的 0"], 6)
    }

    func testProfileNewerWins_74() {
        let id = UUID()
        let older = UserProfileModel(id: id, name: "舊", createdAt: t(0), updatedAt: t(10))
        let newer = UserProfileModel(id: id, name: "新", createdAt: t(0), updatedAt: t(20))

        XCTAssertEqual(BackupMerger.propose(local: snapshot(profile: older),
                                            incoming: snapshot(profile: newer)).merged.profile, newer)
        XCTAssertEqual(BackupMerger.propose(local: snapshot(profile: newer),
                                            incoming: snapshot(profile: older)).merged.profile, newer)
        XCTAssertEqual(BackupMerger.propose(local: snapshot(profile: older),
                                            incoming: snapshot(profile: nil)).merged.profile, older,
                       "單一場次檔沒有個人資料，不動 B 的")
    }

    // MARK: - resolve

    func testResolveAppliesDecisions() {
        let bundleId = UUID(), qrId = UUID(), keptQR = UUID(), newChangeProduct = UUID()
        let deletedEventId = UUID(), restoredEventId = UUID()
        let local = snapshot(
            events: [event(updatedAt: t(10), bundles: [bundle(bundleId, updatedAt: t(10))]),
                     event(deletedEventId, title: "內湖", updatedAt: t(10)),
                     event(restoredEventId, title: "信義", updatedAt: t(10), deletedAt: t(10))],
            products: [product(updatedAt: t(10)),
                       product(newChangeProduct, name: "銅鑼燒", updatedAt: t(10)),
                       product(UUID(), name: "內湖商品", updatedAt: t(10), eventId: deletedEventId)],
            qrCodes: [qr(qrId, name: "要刪", updatedAt: t(10)), qr(keptQR, name: "保留", updatedAt: t(10))],
            bundleImages: [bundleId: Data([1])])
        let incoming = snapshot(
            events: [event(updatedAt: t(10), bundles: [bundle(bundleId, updatedAt: t(20), deletedAt: t(20))]),
                     event(deletedEventId, title: "內湖", updatedAt: t(20), deletedAt: t(20)),
                     event(restoredEventId, title: "信義", updatedAt: t(20))],
            products: [product(updatedAt: t(20), deletedAt: t(20))],
            changes: [change(productId: newChangeProduct)],
            qrCodes: [qr(qrId, name: "要刪", updatedAt: t(20), deletedAt: t(20)),
                      qr(keptQR, name: "保留", updatedAt: t(20), deletedAt: t(20))])
        let p = BackupMerger.propose(local: local, incoming: incoming)
        let decision = MergeDecision(delete: [.product(productId), .bundle(eventId: eventId, id: bundleId),
                                              .event(deletedEventId), .qrCode(qrId)],
                                     restoreEventIds: [restoredEventId])

        let r = BackupMerger.resolve(p, local: local, decision: decision, now: t(30))

        XCTAssertEqual(r.deletions, [.product(productId), .event(deletedEventId)])
        XCTAssertEqual(r.restoreEventIds, [restoredEventId])
        let resolvedBundle = r.snapshot.events.first?.bundles.first
        XCTAssertEqual(resolvedBundle?.deletedAt, t(30))
        XCTAssertEqual(resolvedBundle?.updatedAt, t(30))
        XCTAssertEqual(r.deletedBundleImageIds, [bundleId])
        XCTAssertNil(r.snapshot.bundleImages[bundleId])
        let deletedQR = r.snapshot.qrCodes.first { $0.id == qrId }
        XCTAssertEqual(deletedQR?.deletedAt, t(30))
        XCTAssertNil(deletedQR?.imageData)
        let kept = r.snapshot.qrCodes.first { $0.id == keptQR }
        XCTAssertNil(kept?.deletedAt)
        XCTAssertEqual(kept?.updatedAt, t(30))
        XCTAssertNil(r.snapshot.products.first?.deletedAt, "商品刪除交給 Importer 用 SoftDeleteOps 套用")
        let innerProduct = local.products[2].id
        XCTAssertEqual(r.affectedProductIds, [productId, newChangeProduct, innerProduct])
    }

    func testAffectedProductIdsIncludeProductsTakenFromIncomingAndNewVoids() {
        let soldProduct = UUID(), editedProduct = UUID()
        let tx = transaction(productId: soldProduct)
        let local = snapshot(products: [product(editedProduct, updatedAt: t(10)),
                                        product(soldProduct, updatedAt: t(10))],
                             transactions: [tx])
        let incoming = snapshot(products: [product(editedProduct, name: "改", updatedAt: t(20)),
                                           product(soldProduct, updatedAt: t(10))],
                                transactions: [tx],
                                voids: [void(transactionId: tx.id)])

        let p = BackupMerger.propose(local: local, incoming: incoming)
        let r = BackupMerger.resolve(p, local: local, decision: BackupMerger.defaultDecision(for: p), now: t(30))

        XCTAssertEqual(r.affectedProductIds, [editedProduct, soldProduct])
    }

    // MARK: - M. 價格不同步

    func testPriceMismatchListsOldPriceWithDifference_90() {
        let same = UUID()
        let products = [product(price: 70, updatedAt: t(10)), product(same, name: "銅鑼燒", price: 50, updatedAt: t(10))]
        let txs = [transaction(price: 60, quantity: 2), transaction(price: 60, quantity: 1),
                   transaction(productId: same, price: 50, quantity: 4)]

        let result = PriceMismatchFinder.find(newTransactions: txs, products: products, events: [event(updatedAt: t(0))])

        XCTAssertEqual(result, [PriceMismatch(eventName: "南港", productName: "抹茶大福", soldPrice: 60,
                                              currentPrice: 70, quantity: 3, difference: 30, currency: .twd)])
    }

    func testPriceMismatchNegativeDifferenceWhenOvercharged() {
        let result = PriceMismatchFinder.find(newTransactions: [transaction(price: 80, quantity: 2)],
                                              products: [product(price: 70, updatedAt: t(10))],
                                              events: [event(updatedAt: t(0))])
        XCTAssertEqual(result.first?.difference, -20)
    }

    func testPriceMismatchCarriesEventCurrency() {
        var usd = event(title: "紐約", updatedAt: t(0))
        usd.currency = "USD"
        let result = PriceMismatchFinder.find(newTransactions: [transaction(price: Decimal(string: "6.5")!, quantity: 3)],
                                              products: [product(price: 7, updatedAt: t(10))], events: [usd])
        XCTAssertEqual(result, [PriceMismatch(eventName: "紐約", productName: "抹茶大福",
                                              soldPrice: Decimal(string: "6.5")!, currentPrice: 7, quantity: 3,
                                              difference: Decimal(string: "1.5")!, currency: .usd)])
    }

    func testPriceMismatchSplitsByDistinctOldPrice_91() {
        let txs = [transaction(price: 60, quantity: 1), transaction(price: 65, quantity: 2)]

        let result = PriceMismatchFinder.find(newTransactions: txs, products: [product(price: 70, updatedAt: t(10))],
                                              events: [event(updatedAt: t(0))])

        XCTAssertEqual(result.map(\.soldPrice), [60, 65])
        XCTAssertEqual(result.map(\.difference), [10, 10])
    }

    func testPriceMismatchIgnoresExistingAndDeleted_92() {
        let deletedId = UUID()
        let existing = transaction(price: 60, quantity: 1)
        let fresh = transaction(productId: deletedId, price: 60, quantity: 1)
        let local = snapshot(products: [product(price: 70, updatedAt: t(10)),
                                        product(deletedId, price: 70, updatedAt: t(10), deletedAt: t(10))],
                             transactions: [existing])
        let incoming = snapshot(transactions: [existing, fresh])
        let p = BackupMerger.propose(local: local, incoming: incoming)
        let newTransactions = p.merged.transactions.filter { tx in !local.transactions.contains { $0.id == tx.id } }

        let result = PriceMismatchFinder.find(newTransactions: newTransactions, products: p.merged.products,
                                              events: [event(updatedAt: t(0))])

        XCTAssertEqual(newTransactions.map(\.id), [fresh.id])
        XCTAssertTrue(result.isEmpty)
    }

    // MARK: - Review Focus 1、冪等

    /// 這台的資料（CoreData 時間精度到微秒）合併自己匯出、經 codec 讀回（精度到毫秒）的檔：什麼都不變
    func testMergingOwnBackupChangesNothing() throws {
        let micro: TimeInterval = 0.123_789  // 檔案寫成 .124，比這台的值「新」
        let bundleId = UUID(), txId = UUID()
        let s = snapshot(
            events: [event(updatedAt: t(10 + micro),
                           bundles: [bundle(bundleId, updatedAt: t(11 + micro)),
                                     bundle(UUID(), updatedAt: t(12 + micro), deletedAt: t(12 + micro))],
                           discounts: [discount(updatedAt: t(13 + micro)),
                                       discount(updatedAt: t(14 + micro), deletedAt: t(14 + micro))]),
                     event(UUID(), title: "已刪", updatedAt: t(20 + micro), deletedAt: t(20 + micro)),
                     event(UUID(), title: "已清", updatedAt: t(22 + micro), deletedAt: t(21 + micro),
                           purgedAt: t(22 + micro))],
            categories: [category(updatedAt: t(10 + micro)),
                         category(UUID(), updatedAt: t(15 + micro), deletedAt: t(15 + micro))],
            products: [product(updatedAt: t(10 + micro)),
                       product(UUID(), updatedAt: t(16 + micro), deletedAt: t(16 + micro))],
            transactions: [transaction(txId)],
            voids: [void(transactionId: txId)],
            changes: [change(transactionId: txId)],
            qrCodes: [qr(name: "街口", updatedAt: t(10 + micro)),
                      qr(name: "已刪", updatedAt: t(17 + micro), deletedAt: t(17 + micro))],
            profile: UserProfileModel(id: UUID(), name: "我", createdAt: t(0), updatedAt: t(10 + micro)),
            bundleImages: [bundleId: Data([7])])
        let incoming = try BackupCodec.decode(BackupCodec.encode(s))

        let p = BackupMerger.propose(local: s, incoming: incoming)

        XCTAssertTrue(p.deletions.isEmpty)
        XCTAssertTrue(p.blocked.isEmpty)
        XCTAssertTrue(p.restores.isEmpty)
        XCTAssertEqual(p.newTransactionCount, 0)
        XCTAssertEqual(p.newProductCount, 0)
        XCTAssertEqual(p.merged, s)
        let r = BackupMerger.resolve(p, local: s, decision: BackupMerger.defaultDecision(for: p), now: t(99))
        XCTAssertEqual(r.snapshot, s)
        XCTAssertTrue(r.affectedProductIds.isEmpty)
    }

    func testMergingSameFileTwiceIsIdempotent_86() {
        let local = snapshot(events: [event(updatedAt: t(10))],
                             products: [product(updatedAt: t(10))],
                             transactions: [transaction()])
        let incoming = snapshot(events: [event(updatedAt: t(10))],
                                products: [product(name: "A 改", updatedAt: t(20)),
                                           product(UUID(), name: "新商品", updatedAt: t(20))],
                                transactions: [transaction()],
                                changes: [change()])

        let p1 = BackupMerger.propose(local: local, incoming: incoming)
        let once = BackupMerger.resolve(p1, local: local, decision: BackupMerger.defaultDecision(for: p1), now: t(30))
        let p2 = BackupMerger.propose(local: once.snapshot, incoming: incoming)
        let twice = BackupMerger.resolve(p2, local: once.snapshot, decision: BackupMerger.defaultDecision(for: p2),
                                         now: t(40))

        XCTAssertEqual(twice.snapshot, once.snapshot)
        XCTAssertEqual(p2.newTransactionCount, 0)
        XCTAssertEqual(p2.newProductCount, 0)
        XCTAssertTrue(p2.deletions.isEmpty)
        XCTAssertTrue(twice.affectedProductIds.isEmpty)
    }
}
