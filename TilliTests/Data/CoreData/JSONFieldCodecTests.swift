//
//  JSONFieldCodecTests.swift
//  TilliTests
//

import XCTest
import CoreData
@testable import Tilli

final class JSONFieldCodecTests: XCTestCase {

    private struct Unencodable: Encodable {
        func encode(to encoder: Encoder) throws {
            throw EncodingError.invalidValue(0, .init(codingPath: [], debugDescription: "always fails"))
        }
    }

    func testDecodeCorruptDataReturnsNil() {
        let result = JSONFieldCodec.decode([DiscountModel].self, from: Data("not json".utf8), field: "test")
        XCTAssertNil(result)
    }

    func testDecodeNilDataReturnsNil() {
        XCTAssertNil(JSONFieldCodec.decode([DiscountModel].self, from: nil, field: "test"))
    }

    func testEncodeThenDecodeRoundTrips() throws {
        let data = try XCTUnwrap(JSONFieldCodec.encode([DiscountModel.percentage(10)], field: "test"))
        let decoded = JSONFieldCodec.decode([DiscountModel].self, from: data, field: "test")
        XCTAssertEqual(decoded?.count, 1)
    }

    func testEncodeFailureReturnsNil() {
        XCTAssertNil(JSONFieldCodec.encode(Unencodable(), field: "test"))
    }

    func testEncodeFailureKeepsExistingData() throws {
        let context = TestStore.makeInMemoryContainer().viewContext
        let event = CDEventEntity(context: context)
        let original = try JSONEncoder().encode([DiscountModel.percentage(10)])
        event.discountsData = original
        // 寫入慣例：編碼成功才覆蓋
        if let data = JSONFieldCodec.encode(Unencodable(), field: "event.discountsData") {
            event.discountsData = data
        }
        XCTAssertEqual(event.discountsData, original)
    }

    func testTransactionWithCorruptItemsDecodesToEmpty() {
        let context = TestStore.makeInMemoryContainer().viewContext
        let transaction = CDTransactionEntity(context: context)
        transaction.itemsData = Data("garbage".utf8)
        transaction.appliedDiscountsData = Data("garbage".utf8)
        XCTAssertEqual(transaction.items.count, 0)
        XCTAssertEqual(transaction.appliedDiscounts.count, 0)
    }

    func testCorruptBundleProductIdsDecodeToEmpty() {
        let context = TestStore.makeInMemoryContainer().viewContext
        let bundle = CDBundleEntity.make(from: .fixedMock(), eventId: UUID(), in: context)
        bundle.productIdsData = Data("garbage".utf8)
        XCTAssertTrue(bundle.toModel().productIds.isEmpty)
    }
}
