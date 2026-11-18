//
//  SharedEventRegistryTests.swift
//  TilliTests
//
//  「共用中的場次」紀錄（spec §7.4）：只存 UserDefaults，不碰場次資料。
//

import XCTest
import CoreData
@testable import Tilli

final class SharedEventRegistryTests: XCTestCase {

    private let suiteName = "SharedEventRegistryTests"
    private var defaults: UserDefaults!
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() {
        super.setUp()
        UserDefaults().removePersistentDomain(forName: suiteName)
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    func testIsSharedOnlyWhenMarkedAndNotEnded_94() {
        let calendar = Calendar.current
        let noEnd = EventModel.mock(endDate: nil)
        let endsToday = EventModel.mock(endDate: calendar.startOfDay(for: now))
        let endedYesterday = EventModel.mock(endDate: calendar.date(byAdding: .day, value: -1, to: now))

        XCTAssertFalse(SharedEventRegistry.isShared(noEnd, today: now, defaults: defaults), "沒有紀錄")

        for event in [noEnd, endsToday, endedYesterday] {
            SharedEventRegistry.markShared(event.id, at: now, defaults: defaults)
        }

        XCTAssertEqual(SharedEventRegistry.lastSharedAt(noEnd.id, defaults: defaults), now)
        XCTAssertTrue(SharedEventRegistry.isShared(noEnd, today: now, defaults: defaults), "沒有結束日期 = 還沒結束")
        XCTAssertTrue(SharedEventRegistry.isShared(endsToday, today: now, defaults: defaults), "今天 ≤ 結束日期")
        XCTAssertFalse(SharedEventRegistry.isShared(endedYesterday, today: now, defaults: defaults), "已結束")
        XCTAssertNil(SharedEventRegistry.lastSharedAt(UUID(), defaults: defaults))
    }

    func testMarkSharedDoesNotTouchEvent_93() throws {
        let container = TestStore.makeInMemoryContainer()
        let context = container.viewContext
        let event = CDEventEntity(context: context)
        event.id = UUID()
        event.title = "南港"
        event.startDate = now
        event.createdAt = now
        event.currency = "TWD"
        event.dateType = EventDateType.single.rawValue
        event.updatedAt = now
        try context.save()

        SharedEventRegistry.markShared(event.id, at: now.addingTimeInterval(60), defaults: defaults)

        XCTAssertFalse(context.hasChanges)
        XCTAssertEqual(event.updatedAt, now)
        XCTAssertEqual(SharedEventRegistry.lastSharedAt(event.id, defaults: defaults), now.addingTimeInterval(60))
    }
}
