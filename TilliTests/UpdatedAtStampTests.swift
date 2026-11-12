//
//  UpdatedAtStampTests.swift
//  TilliTests
//
//  `touch(at:)`：寫入時統一設定 `updatedAt`。
//

import XCTest
import CoreData
@testable import Tilli

final class UpdatedAtStampTests: XCTestCase {

    func testTouchSetsUpdatedAt() {
        let ctx = TestStore.makeInMemoryContainer().viewContext
        let p = CDProductEntity(context: ctx)
        let t = Date(timeIntervalSince1970: 1_000)
        p.touch(at: t)
        XCTAssertEqual(p.updatedAt, t)
    }

    func testEveryEntityHasUpdatedAtAndNoSyncStatus() {
        let model = TestStore.makeInMemoryContainer().managedObjectModel
        for e in model.entities {
            XCTAssertTrue(NSManagedObject.hasUpdatedAt(e), e.name ?? "")
            XCTAssertNil(e.attributesByName["syncStatus"], e.name ?? "")
            XCTAssertNil(e.attributesByName["userId"], e.name ?? "")
        }
    }

    func testBatchWritesShareOneTimestamp() {
        let ctx = TestStore.makeInMemoryContainer().viewContext
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let entities = (0..<5).map { _ in CDProductEntity(context: ctx) }
        entities.forEach { $0.touch(at: now) }
        XCTAssertTrue(entities.allSatisfy { $0.updatedAt == now })
    }

    func testTouchCoversTransactionAndInventoryChange() {
        let ctx = TestStore.makeInMemoryContainer().viewContext
        let t = CDTransactionEntity(context: ctx)
        let c = CDInventoryChangeEntity(context: ctx)
        t.touch()
        c.touch()
        XCTAssertNotNil(t.updatedAt)
        XCTAssertNotNil(c.updatedAt)
    }
}
