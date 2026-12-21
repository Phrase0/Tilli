//
//  EventsPageViewLogicTests.swift
//  TilliTests
//
//  場次頁畫面用到的計算都在 ViewModel：列表依狀態分組、搜尋、複製場次的日期連動與 31 天上限、
//  月曆下方清單排序、匯出用的收款碼、場次設定頁的日期連動與提醒。
//

import XCTest
import CoreData
@testable import Tilli

@MainActor
final class EventsListSectionTests: XCTestCase {

    private let calendar = Calendar.current
    private lazy var today = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_700_000_000))

    private func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: offset, to: today)!
    }

    /// 場次頁 VM：`now` 固定在 today 中午，場次直接從記憶體容器讀
    private func makeViewModel(_ events: [EventModel]) throws -> EventsViewModel {
        let container = TestStore.makeInMemoryContainer()
        let context = container.viewContext
        for event in events {
            _ = CDEventEntity.make(from: event, in: context)
        }
        try context.save()
        let vm = EventsViewModel(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        vm.now = { [day] in day(0).addingTimeInterval(12 * 3600) }
        vm.updateDataManagers(
            eventRepository: EventRepository(container: container),
            transactionDataManager: TransactionRepository(container: container),
            productRepository: ProductRepository(container: container),
            qrCodeRepository: QRCodeRepository(container: container)
        )
        vm.load()
        return vm
    }

    func testEventsGroupedByStatusInDisplayOrder() throws {
        let past = EventModel.mock(title: "上週", startDate: day(-7), endDate: day(-7))
        let older = EventModel.mock(title: "上個月", startDate: day(-30), endDate: day(-30))
        let ongoing = EventModel.mock(title: "今天", startDate: day(0), endDate: day(0))
        let upcoming = EventModel.mock(title: "下週", startDate: day(7), endDate: day(7))
        let vm = try makeViewModel([older, upcoming, past, ongoing])

        let sections = vm.statusSections
        XCTAssertEqual(sections.map(\.status), [.ongoing, .upcoming, .completed])
        XCTAssertEqual(sections.map { $0.events.map(\.title) }, [["今天"], ["下週"], ["上週", "上個月"]])
    }

    func testStatusWithoutEventsIsLeftOut() throws {
        let vm = try makeViewModel([.mock(title: "下週", startDate: day(7), endDate: day(7))])
        XCTAssertEqual(vm.statusSections.map(\.status), [.upcoming])
    }

    func testSearchTextFiltersSectionsAndDisplayedEvents() throws {
        let vm = try makeViewModel([
            .mock(title: "台北市集", startDate: day(0), endDate: day(0)),
            .mock(title: "台中市集", startDate: day(7), endDate: day(7)),
        ])
        vm.searchText = "台中"
        XCTAssertEqual(vm.displayedEvents.map(\.title), ["台中市集"])
        XCTAssertEqual(vm.statusSections.map(\.status), [.upcoming])
    }
}

final class DuplicateEventViewModelTests: XCTestCase {

    private let calendar = Calendar.current

    func testDuplicateEndDateRangeIsNextDayToThe31stDay() {
        let vm = DuplicateEventViewModel()
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        vm.startDate = start
        XCTAssertEqual(vm.endDateRange.lowerBound, calendar.date(byAdding: .day, value: 1, to: start))
        XCTAssertEqual(vm.endDateRange.upperBound, EventDateRules.maxEndDate(start: start))
        XCTAssertEqual(vm.endDateRange.upperBound, calendar.date(byAdding: .day, value: 30, to: start))
    }

    func testSwitchingDuplicateToMultiSetsEndDateToNextDay() {
        let vm = DuplicateEventViewModel()
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        vm.startDate = start
        vm.endDate = start.addingTimeInterval(-86400 * 5)
        vm.dateType = .multi
        XCTAssertEqual(vm.endDate, EventDateRules.defaultEndDate(for: .multi, start: start))
    }

    func testMovingDuplicateStartOntoTheEndDateResetsTheEndDate() {
        let vm = DuplicateEventViewModel()
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        vm.startDate = start
        vm.dateType = .multi
        let end = calendar.date(byAdding: .day, value: 3, to: start)!
        vm.endDate = end

        // 開始日還在結束日之前：結束日不動
        vm.startDate = calendar.date(byAdding: .day, value: 1, to: start)!
        XCTAssertEqual(vm.endDate, end)

        // 開始日移到結束日之後：結束日改成新開始日隔天
        let later = calendar.date(byAdding: .day, value: 5, to: start)!
        vm.startDate = later
        XCTAssertEqual(vm.endDate, EventDateRules.defaultEndDate(for: .multi, start: later))
    }

    func testMovingDuplicateStartBackKeepsTheEndWithinTheDayLimit() {
        let vm = DuplicateEventViewModel()
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        vm.startDate = start
        vm.dateType = .multi
        vm.endDate = calendar.date(byAdding: .day, value: 10, to: start)!

        // 開始日往前移 25 天：天數會超過上限，結束日改成上限那天
        let earlier = calendar.date(byAdding: .day, value: -25, to: start)!
        vm.startDate = earlier
        XCTAssertEqual(vm.endDate, EventDateRules.maxEndDate(start: earlier))
    }

    func testMovingDuplicateStartOfASingleDayEventLeavesTheEndDate() {
        let vm = DuplicateEventViewModel()
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        vm.endDate = start
        vm.startDate = start.addingTimeInterval(86400 * 3)
        XCTAssertEqual(vm.endDate, start)
    }

    func testDuplicateKeepsTheOriginalLengthWithinTheDayLimit() {
        let vm = DuplicateEventViewModel()
        let originalStart = Date(timeIntervalSince1970: 1_600_000_000)
        let original = EventModel.mock(startDate: originalStart,
                                       endDate: calendar.date(byAdding: .day, value: 4, to: originalStart),
                                       dateType: .multi)
        vm.start(original)
        XCTAssertEqual(calendar.dateComponents([.day], from: vm.startDate, to: vm.endDate).day, 4)
    }

    func testDuplicateOfAnOverlongEventIsCappedAtTheDayLimit() {
        let vm = DuplicateEventViewModel()
        let originalStart = Date(timeIntervalSince1970: 1_600_000_000)
        let original = EventModel.mock(startDate: originalStart,
                                       endDate: calendar.date(byAdding: .day, value: 45, to: originalStart),
                                       dateType: .multi)
        vm.start(original)
        XCTAssertEqual(vm.endDate, EventDateRules.maxEndDate(start: vm.startDate))
    }

    // MARK: - 送出

    /// 記憶體容器裡的一個場次（給 `EventDuplicator` 複製）
    private func makeStoredEvent(in container: NSPersistentContainer, title: String = "原場次") throws -> EventModel {
        let event = EventModel.mock(title: title, startDate: Date(timeIntervalSince1970: 1_600_000_000),
                                    endDate: Date(timeIntervalSince1970: 1_600_000_000))
        _ = CDEventEntity.make(from: event, in: container.viewContext)
        try container.viewContext.save()
        return event
    }

    private func storedTitles(in container: NSPersistentContainer) -> [String] {
        let repository = EventRepository(container: container)
        repository.fetchEvents()
        return repository.events.map(\.title).sorted()
    }

    func testStartPrefillsTheOriginalTitleAndOpens() {
        let vm = DuplicateEventViewModel()
        vm.start(.mock(title: "週末市集"))
        XCTAssertTrue(vm.isPresented)
        XCTAssertEqual(vm.name, "週末市集")
        XCTAssertFalse(vm.isConfirmDisabled, "沒改過名稱時不擋")
    }

    func testBlankEditedNameDisablesConfirm() {
        let vm = DuplicateEventViewModel()
        vm.start(.mock(title: "週末市集"))
        vm.name = "   "
        vm.nameChanged()
        XCTAssertTrue(vm.isConfirmDisabled)
    }

    func testConfirmDuplicatesWithTrimmedNameAndCloses() throws {
        let container = TestStore.makeInMemoryContainer()
        let original = try makeStoredEvent(in: container)
        let vm = DuplicateEventViewModel()
        vm.updateDuplicator(EventDuplicator(container: container))
        vm.start(original)
        vm.name = "  新場次 "

        XCTAssertTrue(vm.confirm())

        XCTAssertEqual(storedTitles(in: container), ["原場次", "新場次"])
        XCTAssertFalse(vm.isPresented)
        XCTAssertEqual(vm.name, "")
        XCTAssertEqual(vm.dateType, .single)
    }

    func testConfirmWithBlankNameDoesNothing() throws {
        let container = TestStore.makeInMemoryContainer()
        let original = try makeStoredEvent(in: container)
        let vm = DuplicateEventViewModel()
        vm.updateDuplicator(EventDuplicator(container: container))
        vm.start(original)
        vm.name = " "

        XCTAssertFalse(vm.confirm())

        XCTAssertEqual(storedTitles(in: container), ["原場次"])
        XCTAssertTrue(vm.isPresented, "視窗留著")
        XCTAssertFalse(vm.showRejectedAlert, "名稱空白不跳提醒")
    }

    func testConfirmRejectedByDuplicatorKeepsTheSheetOpen() throws {
        let container = TestStore.makeInMemoryContainer()
        let original = try makeStoredEvent(in: container)
        let vm = DuplicateEventViewModel()
        vm.updateDuplicator(EventDuplicator(container: container))
        vm.start(original)
        vm.dateType = .multi
        // 直接把結束日設到上限之後（畫面上選不到，模擬不合規則的輸入）
        vm.endDate = calendar.date(byAdding: .day, value: 40, to: vm.startDate)!

        XCTAssertFalse(vm.confirm())

        XCTAssertEqual(storedTitles(in: container), ["原場次"])
        XCTAssertTrue(vm.isPresented, "視窗留著")
        XCTAssertTrue(vm.showRejectedAlert, "顯示無法複製場次")
    }

    func testCancelClosesWithoutDuplicating() throws {
        let container = TestStore.makeInMemoryContainer()
        let original = try makeStoredEvent(in: container)
        let vm = DuplicateEventViewModel()
        vm.updateDuplicator(EventDuplicator(container: container))
        vm.start(original)

        vm.cancel()

        XCTAssertFalse(vm.isPresented)
        XCTAssertEqual(storedTitles(in: container), ["原場次"])
    }
}

final class EventsCalendarListTests: XCTestCase {

    func testCalendarListsStartedPermanentEventsFirstThenTheDaysEventsByCreation() {
        let calendar = Calendar.current
        let selected = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_700_000_000))
        func at(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: seconds) }

        let vm = EventsCalendarViewModel()
        vm.selectedDate = selected
        let events: [EventModel] = [
            .mock(title: "單日B", startDate: selected, endDate: selected, createdAt: at(30)),
            .mock(title: "永久B", startDate: selected.addingTimeInterval(-86400 * 10), dateType: .permanent, createdAt: at(20)),
            .mock(title: "多日A", startDate: selected.addingTimeInterval(-86400), endDate: selected.addingTimeInterval(86400),
                  dateType: .multi, createdAt: at(5)),
            .mock(title: "永久A", startDate: selected, dateType: .permanent, createdAt: at(10)),
            .mock(title: "永久未開始", startDate: selected.addingTimeInterval(86400), dateType: .permanent, createdAt: at(1)),
            .mock(title: "別天", startDate: selected.addingTimeInterval(86400 * 3),
                  endDate: selected.addingTimeInterval(86400 * 3), createdAt: at(2)),
        ]

        XCTAssertEqual(vm.listedEvents(from: events).map(\.title), ["永久A", "永久B", "多日A", "單日B"])
    }
}

/// 匯出場次可勾選的收款碼：場次頁從 Repository（未刪除的）、工作區從資料源（排除已刪除的）
@MainActor
final class ExportQRCodeSourceTests: XCTestCase {

    func testEventsPageOffersTheRepositorysActiveQRCodes() throws {
        let container = TestStore.makeInMemoryContainer()
        let repository = QRCodeRepository(container: container)
        let kept = try XCTUnwrap(repository.add(name: "LINE Pay", imageData: Data([1])))
        let removed = try XCTUnwrap(repository.add(name: "街口支付", imageData: Data([2])))
        XCTAssertTrue(repository.delete(removed.id))

        let vm = EventsViewModel(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        vm.updateDataManagers(
            eventRepository: EventRepository(container: container),
            transactionDataManager: TransactionRepository(container: container),
            productRepository: ProductRepository(container: container),
            qrCodeRepository: repository
        )
        XCTAssertEqual(vm.exportableQRCodes.map(\.id), [kept.id])
    }

    func testWorkspaceOffersTheDataSourcesQRCodesWithoutDeletedOnes() throws {
        let fixture = try SectionFixture()
        let repository = QRCodeRepository(container: fixture.container)
        let first = try XCTUnwrap(repository.add(name: "LINE Pay", imageData: Data([1])))
        let removed = try XCTUnwrap(repository.add(name: "街口支付", imageData: Data([2])))
        let third = try XCTUnwrap(repository.add(name: "Apple Pay", imageData: Data([3])))
        XCTAssertTrue(repository.delete(removed.id))

        let event = try XCTUnwrap(EventRepository(container: fixture.container).fetchEvent(by: fixture.eventId))
        let dataSource = EventDataSource(event: event)
        dataSource.attach(
            eventRepository: EventRepository(container: fixture.container),
            productRepository: ProductRepository(container: fixture.container),
            transactionRepository: TransactionRepository(container: fixture.container),
            inventoryChangeRepository: InventoryChangeRepository(container: fixture.container),
            bundleRepository: BundleRepository(container: fixture.container),
            qrCodeRepository: repository
        )

        XCTAssertEqual(dataSource.exportableQRCodes.map(\.id), [first.id, third.id])
        XCTAssertEqual(dataSource.exportableQRCodes.map(\.id), repository.qrCodes.map(\.id))
    }
}

/// 場次工作區：匯入覆蓋場次後，各分頁讀到的是資料源目前的場次，不是進場時的快照
@MainActor
final class WorkspaceEventFreshnessTests: XCTestCase {

    func testWorkspaceChildrenSeeImportedEventChanges() throws {
        let fixture = try SectionFixture()
        let dataSource = try fixture.makeDataSource()
        let inventoryVM = InventoryViewModel(dataSource: dataSource)
        inventoryVM.updateAccess(.allowAll)
        let posVM = POSViewModel(dataSource: dataSource, defaults: UserDefaults(suiteName: UUID().uuidString)!)
        let reportsVM = ReportsViewModel(dataSource: dataSource)
        reportsVM.updateAccess(.allowAll)
        XCTAssertEqual(inventoryVM.event.title, "測試場次")

        // 匯入覆蓋：別的寫入者改了場次名稱與幣別，寫完發出 localDataDidChange
        let request = CDEventEntity.fetchRequest()
        request.predicate = NSPredicate(format: "id == %@", fixture.eventId as CVarArg)
        let entity = try XCTUnwrap(fixture.container.viewContext.fetch(request).first)
        entity.title = "匯入後的名稱"
        entity.currency = "JPY"
        try fixture.container.viewContext.save()

        let reloaded = expectation(description: "資料源匯入後重新載入")
        let token = dataSource.didReloadAfterImport.sink { reloaded.fulfill() }
        NotificationCenter.default.post(name: .localDataDidChange, object: nil)
        wait(for: [reloaded], timeout: 2)
        token.cancel()

        XCTAssertEqual(dataSource.event.title, "匯入後的名稱")
        XCTAssertEqual(inventoryVM.event.title, "匯入後的名稱")
        XCTAssertEqual(inventoryVM.event.currency, "JPY")
        XCTAssertEqual(posVM.event.title, "匯入後的名稱")
        XCTAssertEqual(reportsVM.event.title, "匯入後的名稱")
    }
}

// MARK: - 場次設定頁

final class AddEventFormLogicTests: XCTestCase {

    private let calendar = Calendar.current

    func testSwitchingToMultiDaySetsEndDateToTheNextDay() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let vm = AddEventViewModel(eventToEdit: .mock(startDate: start, endDate: start, dateType: .single))
        vm.endDate = start
        vm.dateType = .multi
        XCTAssertEqual(vm.endDate, EventDateRules.defaultEndDate(for: .multi, start: start))
    }

    func testMovingTheStartOfAMultiDayEventOntoTheEndDateResetsTheEndDate() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let end = calendar.date(byAdding: .day, value: 3, to: start)!
        let vm = AddEventViewModel(eventToEdit: .mock(startDate: start, endDate: end, dateType: .multi))

        vm.eventDate = calendar.date(byAdding: .day, value: 2, to: start)!
        XCTAssertEqual(vm.endDate, end)

        let later = calendar.date(byAdding: .day, value: 3, to: start)!
        vm.eventDate = later
        XCTAssertEqual(vm.endDate, EventDateRules.defaultEndDate(for: .multi, start: later))
    }

    func testMovingTheStartOfASingleDayEventLeavesTheEndDate() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let vm = AddEventViewModel(eventToEdit: .mock(startDate: start, endDate: start, dateType: .single))
        let end = vm.endDate
        vm.eventDate = calendar.date(byAdding: .day, value: 10, to: start)!
        XCTAssertEqual(vm.endDate, end)
    }

    func testEndDateRangeIsNextDayToThe31stDay() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let vm = AddEventViewModel(eventToEdit: .mock(startDate: start, endDate: start, dateType: .single))
        let startDay = calendar.startOfDay(for: start)
        XCTAssertEqual(vm.endDateRange.lowerBound, calendar.date(byAdding: .day, value: 1, to: startDay))
        XCTAssertEqual(vm.endDateRange.upperBound, calendar.date(byAdding: .day, value: 30, to: startDay))
    }

    func testSaveWithoutACategoryShowsAReminderAndReturnsNothing() {
        let vm = AddEventViewModel(eventToEdit: nil)
        vm.eventName = "市集"
        XCTAssertNil(vm.attemptSave())
        XCTAssertTrue(vm.alert != nil)
        XCTAssertEqual(vm.alert?.message, String.localized("addEventNeedCategory"))
    }

    func testSaveWithACategoryReturnsTheEventWithoutAReminder() {
        let vm = AddEventViewModel(eventToEdit: nil)
        vm.eventName = "市集"
        vm.categoryEditor.newCategory = "甜點"
        XCTAssertEqual(vm.attemptSave()?.title, "市集")
        XCTAssertFalse(vm.alert != nil)
    }

    func testSaveIsDisabledForABlankNameOrBrokenDates() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let vm = AddEventViewModel(eventToEdit: .mock(title: "市集", startDate: start, endDate: start, dateType: .single))
        XCTAssertFalse(vm.isSaveDisabled)
        vm.eventName = "  "
        XCTAssertTrue(vm.isSaveDisabled)
        vm.eventName = "市集"
        vm.dateType = .multi
        vm.endDate = calendar.date(byAdding: .day, value: 40, to: start)!
        XCTAssertTrue(vm.isSaveDisabled)
    }

    func testRenamingACategoryToABlankNameRestoresItAndShowsAReminder() {
        let category = CategoryModel(id: UUID(), name: "甜點")
        let vm = AddEventViewModel(eventToEdit: .mock(), categories: [category])
        XCTAssertTrue(vm.tapCategory(id: category.id))
        vm.categoryEditor.updateCategoryName(id: category.id, newName: "")
        XCTAssertEqual(vm.categoryEditor.categoryName(id: category.id), "")

        vm.endCategoryNameEditing()

        XCTAssertEqual(vm.categoryEditor.categoryName(id: category.id), "甜點")
        XCTAssertTrue(vm.alert != nil)
        XCTAssertEqual(vm.alert?.message, String.localized("addEventCategoryEmpty"))
    }

    func testTappingAnEditableCategoryHidesTheLockedHint() {
        let category = CategoryModel(id: UUID(), name: "甜點")
        let vm = AddEventViewModel(eventToEdit: .mock(), categories: [category])
        vm.showCategoryEditWarning = true
        XCTAssertTrue(vm.tapCategory(id: category.id))
        XCTAssertFalse(vm.showCategoryEditWarning)
        XCTAssertEqual(vm.categoryEditor.editingCategoryID, category.id)
    }

    func testFocusingTheNewCategoryFieldHidesTheLockedHint() {
        let vm = AddEventViewModel(eventToEdit: nil)
        vm.showCategoryEditWarning = true
        vm.newCategoryFieldFocused()
        XCTAssertFalse(vm.showCategoryEditWarning)
    }

    func testAddingADuplicateDiscountShowsAReminder() {
        let vm = AddEventViewModel(eventToEdit: nil)
        vm.discountEditor.newPercentageValue = "10"
        XCTAssertTrue(vm.addDiscount(type: .percentage))
        XCTAssertFalse(vm.alert != nil)
        vm.discountEditor.newPercentageValue = "10"
        XCTAssertFalse(vm.addDiscount(type: .percentage))
        XCTAssertTrue(vm.alert != nil)
    }

    func testAddingACategoryClearsTheInput() {
        let vm = AddEventViewModel(eventToEdit: nil)
        vm.categoryEditor.newCategory = "甜點"
        XCTAssertTrue(vm.addCategory())
        XCTAssertEqual(vm.categoryEditor.newCategory, "")
        XCTAssertFalse(vm.alert != nil)
    }
}
