//
//  CheckoutSummaryBackfillGateTests.swift
//  TilliTests
//
//  訂單摘要的補記帳開關：非會員打不開，已經打開的永遠可以關掉；場次還沒開始時沒有補記帳。
//

import XCTest
@testable import Tilli

@MainActor
final class CheckoutSummaryBackfillGateTests: XCTestCase {

    private let event = EventModel.mock(dateType: .permanent)

    func testTurningOnBackdatedModeDeniedKeepsModeOff() {
        let viewModel = CheckoutSummaryViewModel()
        XCTAssertEqual(viewModel.toggleBackdatedMode(for: event, access: .denyAll), .backfill)
        XCTAssertFalse(viewModel.isBackdatedMode)
        XCTAssertNil(viewModel.backdatedDateRange)
    }

    func testTurningOnAllowed() {
        let viewModel = CheckoutSummaryViewModel()
        XCTAssertNil(viewModel.toggleBackdatedMode(for: event, access: .allowAll))
        XCTAssertTrue(viewModel.isBackdatedMode)
    }

    func testBackfillIsAvailableFromTheStartDay() {
        let viewModel = CheckoutSummaryViewModel()
        let today = Calendar.current.startOfDay(for: Date())
        viewModel.now = { today }
        for type in [EventDateType.single, .permanent] {
            XCTAssertTrue(viewModel.isBackfillAvailable(for: .mock(startDate: today.addingTimeInterval(3600), dateType: type)))
            let tomorrow = EventModel.mock(startDate: Calendar.current.date(byAdding: .day, value: 1, to: today)!, dateType: type)
            XCTAssertFalse(viewModel.isBackfillAvailable(for: tomorrow))
        }
    }

    func testTurningOnBeforeTheEventStartsDoesNothing() {
        let viewModel = CheckoutSummaryViewModel()
        let event = EventModel.mock(startDate: Date().addingTimeInterval(3 * 86_400), dateType: .permanent)
        XCTAssertNil(viewModel.toggleBackdatedMode(for: event, access: .allowAll))
        XCTAssertFalse(viewModel.isBackdatedMode)
    }

    func testTurningOffAlwaysAllowed() {
        let viewModel = CheckoutSummaryViewModel()
        _ = viewModel.toggleBackdatedMode(for: event, access: .allowAll)
        XCTAssertNil(viewModel.toggleBackdatedMode(for: event, access: .denyAll))
        XCTAssertFalse(viewModel.isBackdatedMode)
    }
}
