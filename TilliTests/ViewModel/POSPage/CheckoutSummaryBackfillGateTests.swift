//
//  CheckoutSummaryBackfillGateTests.swift
//  TilliTests
//
//  訂單摘要的補記帳開關：非會員打不開，已經打開的永遠可以關掉。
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

    func testTurningOffAlwaysAllowed() {
        let viewModel = CheckoutSummaryViewModel()
        _ = viewModel.toggleBackdatedMode(for: event, access: .allowAll)
        XCTAssertNil(viewModel.toggleBackdatedMode(for: event, access: .denyAll))
        XCTAssertFalse(viewModel.isBackdatedMode)
    }
}
