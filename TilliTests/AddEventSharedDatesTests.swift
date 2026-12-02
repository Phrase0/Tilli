//
//  AddEventSharedDatesTests.swift
//  TilliTests
//
//  匯出或匯入過的場次（`SharedEventRegistry.lastSharedAt` 有紀錄）：日期只能延長、不能縮短，
//  不論場次是否已結束。幫手的日期範圍因此一定在主機範圍內。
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

    func testExtendingTheEndDateIsAllowed() {
        let vm = viewModel(multiEvent())
        vm.endDate = day(5)

        XCTAssertTrue(vm.validateDates().isValid)
    }

    func testStartDateMayMoveEarlierButNotLater() {
        let earlier = viewModel(multiEvent())
        earlier.eventDate = day(-1)
        XCTAssertTrue(earlier.validateDates().isValid)

        let later = viewModel(multiEvent())
        later.eventDate = day(1)
        XCTAssertFalse(later.validateDates().isValid)
    }

    func testMultiDayCannotBecomeSingleDayButSingleDayCanBecomeMultiDay() {
        let toSingle = viewModel(multiEvent())
        toSingle.dateType = .single
        XCTAssertFalse(toSingle.validateDates().isValid)

        let single = viewModel(.mock(startDate: day(0), endDate: day(0), dateType: .single))
        single.dateType = .multi
        single.endDate = day(1)
        XCTAssertTrue(single.validateDates().isValid)
    }

    func testPermanentCannotBecomeMultiDayButMultiDayCanBecomePermanent() {
        let permanent = viewModel(.mock(startDate: day(0), endDate: nil, dateType: .permanent))
        permanent.dateType = .multi
        permanent.endDate = day(30)
        XCTAssertFalse(permanent.validateDates().isValid)

        let multi = viewModel(multiEvent())
        multi.dateType = .permanent
        XCTAssertTrue(multi.validateDates().isValid)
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

    func testUnchangedDatesOfASharedEventAreValid() {
        XCTAssertTrue(viewModel(multiEvent()).validateDates().isValid)
    }
}
