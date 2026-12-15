//
//  BackupMergerTests.swift
//  TilliTests
//
//  合併的純規則：要不要採用檔案的設定（擁有者）、新收款碼的排序、價格差。
//  寫進 CoreData 的整合行為在 BackupImporterTests、HelperRoundTripTests。
//

import XCTest
@testable import Tilli

final class BackupMergerTests: XCTestCase {

    private let base: TimeInterval = 1_800_000_000
    private func t(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: base + seconds) }

    private let me = UUID()
    private let ownerA = UUID()
    private let helperB = UUID()
    private let eventId = UUID()
    private let categoryId = UUID()
    private let productId = UUID()

    private func owner(_ id: UUID?) -> Ownership {
        Ownership(deviceId: id, deviceName: "x", since: t(0))
    }

    private func adopts(local: Ownership?, incoming: Ownership, file: UUID?) -> Bool {
        BackupMerger.adoptsIncoming(local: local, incoming: incoming, fileDeviceId: file, thisDevice: me)
    }

    // MARK: - 擁有者（管理權固定）

    func testAdoptsWhenThisDeviceHasNoCopy() {
        XCTAssertTrue(adopts(local: nil, incoming: owner(ownerA), file: helperB))
    }

    func testHelperAdoptsOnlyWhenFileComesFromOwner() {
        XCTAssertTrue(adopts(local: owner(ownerA), incoming: owner(ownerA), file: ownerA), "幫手收到擁有者的檔：用檔案的設定")
        XCTAssertFalse(adopts(local: owner(ownerA), incoming: owner(ownerA), file: helperB), "幫手之間互傳：設定不變")
    }

    func testOwnerAlwaysKeepsOwnSettings() {
        XCTAssertFalse(adopts(local: owner(me), incoming: owner(me), file: helperB))
        XCTAssertFalse(adopts(local: owner(me), incoming: owner(me), file: me), "自己舊的匯出檔不會蓋掉這台")
        XCTAssertFalse(adopts(local: owner(me), incoming: owner(helperB), file: helperB), "擁有者被改過的檔：不採用")
    }

    /// 管理權固定：檔案的擁有者跟這台記的不同時不採用（竄改的檔案改不了別人的手機）
    func testDifferentOwnerNeverAdopted() {
        XCTAssertFalse(adopts(local: owner(ownerA), incoming: owner(helperB), file: helperB))
    }

    func testMissingOwnerTreatedAsThisDeviceAndFileDevice() {
        XCTAssertFalse(adopts(local: Ownership(), incoming: Ownership(), file: helperB))
        XCTAssertTrue(adopts(local: owner(ownerA), incoming: Ownership(), file: ownerA))
    }

    // MARK: - 收款碼排序

    func testNewQRCodesAppendedAfterLocalSortOrder() {
        func code(_ name: String, sortOrder: Int) -> QRCodeModel {
            QRCodeModel(name: name, imageData: Data([1]), sortOrder: sortOrder, createdAt: t(0))
        }
        let placed = BackupMerger.appendingNewQRCodes([code("A 的 1", sortOrder: 1), code("A 的 0", sortOrder: 0)],
                                                      after: [0, 1, 4])
        XCTAssertEqual(placed.map(\.name), ["A 的 1", "A 的 0"], "依檔案裡的順序")
        XCTAssertEqual(placed.map(\.sortOrder), [5, 6], "接在這台最大值後面")
    }

    // MARK: - 價格不同步

    private func event(title: String = "南港") -> EventRecord {
        EventRecord(id: eventId, title: title, currency: "TWD", dateType: "single", startDate: t(0), createdAt: t(0))
    }

    private func product(_ id: UUID? = nil, name: String = "抹茶大福", price: Decimal = 70,
                         deletedAt: Date? = nil) -> ProductRecord {
        ProductRecord(id: id ?? productId, name: name, categoryId: categoryId, eventId: eventId,
                      price: price, stock: 10, createdAt: t(0), deletedAt: deletedAt)
    }

    private func transaction(productId: UUID? = nil, price: Decimal = 70, quantity: Int = 1) -> TransactionModel {
        let item = SummaryItemModel.mock(productId: productId ?? self.productId, name: "抹茶大福", price: price,
                                         categoryId: categoryId, quantity: quantity, timestamp: t(5))
        return TransactionModel.mock(eventId: eventId, eventTitle: "南港", items: [item],
                                     totalAmount: price * Decimal(quantity), timestamp: t(5))
    }

    func testPriceMismatchListsOldPriceWithDifference() {
        let same = UUID()
        let products = [product(price: 70), product(same, name: "銅鑼燒", price: 50)]
        let txs = [transaction(price: 60, quantity: 2), transaction(price: 60, quantity: 1),
                   transaction(productId: same, price: 50, quantity: 4)]

        let result = PriceMismatchFinder.find(newTransactions: txs, products: products, events: [event()])

        XCTAssertEqual(result, [PriceMismatch(eventName: "南港", productName: "抹茶大福", soldPrice: 60,
                                              currentPrice: 70, quantity: 3, difference: 30, currency: .twd)])
    }

    func testPriceMismatchNegativeDifferenceWhenOvercharged() {
        let result = PriceMismatchFinder.find(newTransactions: [transaction(price: 80, quantity: 2)],
                                              products: [product(price: 70)], events: [event()])
        XCTAssertEqual(result.first?.difference, -20)
    }

    func testPriceMismatchCarriesEventCurrency() {
        var usd = event(title: "紐約")
        usd.currency = "USD"
        let result = PriceMismatchFinder.find(newTransactions: [transaction(price: Decimal(string: "6.5")!, quantity: 3)],
                                              products: [product(price: 7)], events: [usd])
        XCTAssertEqual(result, [PriceMismatch(eventName: "紐約", productName: "抹茶大福",
                                              soldPrice: Decimal(string: "6.5")!, currentPrice: 7, quantity: 3,
                                              difference: Decimal(string: "1.5")!, currency: .usd)])
    }

    func testPriceMismatchSplitsByDistinctOldPrice() {
        let txs = [transaction(price: 60, quantity: 1), transaction(price: 65, quantity: 2)]
        let result = PriceMismatchFinder.find(newTransactions: txs, products: [product(price: 70)], events: [event()])
        XCTAssertEqual(result.map(\.soldPrice), [60, 65])
        XCTAssertEqual(result.map(\.difference), [10, 10])
    }

    func testPriceMismatchIgnoresDeletedProducts() {
        let result = PriceMismatchFinder.find(newTransactions: [transaction(price: 60)],
                                              products: [product(price: 70, deletedAt: t(1))], events: [event()])
        XCTAssertTrue(result.isEmpty)
    }
}
