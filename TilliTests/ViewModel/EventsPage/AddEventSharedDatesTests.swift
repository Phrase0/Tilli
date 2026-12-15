//
//  AddEventSharedDatesTests.swift
//  TilliTests
//
//  匯出或匯入過的場次（`SharedEventRegistry.lastSharedAt` 有紀錄）：日期只能延長、不能縮短，
//  不論場次是否已結束。幫手的日期範圍因此一定在主機範圍內。
//  這裡測場次設定頁有沒有接上這條規則；各種延長／縮短的情況在 `EventDateRulesTests`。
//

import XCTest
@testable import Tilli

@MainActor
final class AddEventSharedDatesTests: XCTestCase {

    private let suiteName = "AddEventSharedDatesTests"
    private var defaults: UserDefaults!
    private let calendar = Calendar.current
    private lazy var d0 = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_700_000_000))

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

    private func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: d0)! }

    private func viewModel(_ event: EventModel, shared: Bool = true) -> AddEventViewModel {
        if shared { SharedEventRegistry.markShared(event.id, at: day(1), defaults: defaults) }
        let vm = AddEventViewModel(eventToEdit: event)
        vm.sharedDefaults = defaults
        return vm
    }

    private func multiEvent() -> EventModel { .mock(startDate: day(0), endDate: day(2), dateType: .multi) }

    func testShorteningTheEndDateIsRejectedWithTheExplanation() {
        let vm = viewModel(multiEvent())
        vm.endDate = day(1)

        let result = vm.validateDates()

        XCTAssertFalse(result.isValid)
        XCTAssertEqual(result.errorMessage, String.localized("addEventSharedDatesOnlyExtend"))
        XCTAssertTrue(vm.datesOnlyExtend)
    }

    func testEventNeverSharedKeepsTheOrdinaryRules() {
        let vm = viewModel(multiEvent(), shared: false)
        vm.endDate = day(1)

        XCTAssertTrue(vm.validateDates().isValid)
        XCTAssertFalse(vm.datesOnlyExtend)
    }

    func testAnAlreadyEndedEventThatWasSharedIsStillRestricted() {
        let ended = EventModel.mock(startDate: day(-400), endDate: day(-398), dateType: .multi)
        let vm = viewModel(ended)
        vm.endDate = day(-399)

        XCTAssertFalse(vm.validateDates().isValid)
    }
}
