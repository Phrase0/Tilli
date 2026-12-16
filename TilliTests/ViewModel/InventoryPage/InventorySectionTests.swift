//
//  InventorySectionTests.swift
//  TilliTests
//
//  管理商品頁：區塊清單（組合｜套餐｜類別，載入／搜尋時算好存起來）、搜尋、縮圖快取、匯出範圍，以及實際點 chip、捲動。
//

import XCTest
import SwiftUI
import CoreData
@testable import Tilli

@MainActor
final class InventorySectionTests: XCTestCase {

    private var fixture: SectionFixture!
    private var viewModel: InventoryViewModel!

    override func setUp() async throws {
        try await super.setUp()
        fixture = try SectionFixture()
        viewModel = InventoryViewModel(dataSource: try fixture.makeDataSource())
        viewModel.updateAccess(.allowAll)
        viewModel.loadData()
    }

    override func tearDown() async throws {
        viewModel = nil
        fixture = nil
        try await super.tearDown()
    }

    private func category(_ name: String) -> InventorySectionID { .category(fixture.categoryIds[name]!) }

    // MARK: - 區塊清單

    func testComboThenFixedThenCategories() {
        XCTAssertEqual(viewModel.sectionIDs, [.comboBundles, .fixedBundles, category("甜點"), category("飲料"), category("季節")])
    }

    func testSectionsCarryPrecomputedRows() throws {
        let combo = try XCTUnwrap(viewModel.sections.first { $0.id == .comboBundles })
        XCTAssertEqual(combo.bundles.map(\.name), ["任選兩個"])
        XCTAssertTrue(combo.bundles[0].isCombo)
        let drinks = try XCTUnwrap(viewModel.sections.first { $0.id == category("飲料") })
        XCTAssertEqual(drinks.title, "飲料")
        XCTAssertEqual(drinks.products.map(\.name), ["紅茶", "綠茶", "奶茶", "咖啡"])
        XCTAssertEqual(drinks.products[0].stockText, String.localized("inventoryChangePieceCount \(10)"))
    }

    func testSearchHidesChipRowAndFiltersSections() throws {
        XCTAssertFalse(viewModel.isSearching)

        viewModel.searchText = "咖啡"

        XCTAssertTrue(viewModel.isSearching, "輸入中隱藏 chip 列")
        XCTAssertEqual(viewModel.sectionIDs, [category("飲料")])
        XCTAssertEqual(viewModel.sections.first?.products.map(\.name), ["咖啡"])
        XCTAssertFalse(viewModel.isSearchEmpty)

        viewModel.searchText = "不存在"
        XCTAssertTrue(viewModel.isSearchEmpty)

        viewModel.searchText = ""
        XCTAssertFalse(viewModel.isSearching)
        XCTAssertEqual(viewModel.sectionIDs.count, 5)
    }

    func testThumbnailDecodedOnceForSameData() throws {
        let cache = InventoryThumbnailCache()
        let id = UUID()
        let red = try XCTUnwrap(UIImage(systemName: "circle.fill")?.pngData())
        let blue = try XCTUnwrap(UIImage(systemName: "square.fill")?.pngData())

        let first = try XCTUnwrap(cache.image(for: id, data: red))
        XCTAssertTrue(cache.image(for: id, data: red) === first, "同一份資料不重新解碼")
        XCTAssertFalse(cache.image(for: id, data: blue) === first, "換了照片要重新解碼")
        XCTAssertNil(cache.image(for: id, data: nil))
    }

    func testExportCoversWholeEvent() async throws {
        // 無限期場次（異動紀錄預設最近 30 天），40 天前的異動也要匯出
        let context = fixture.container.viewContext
        let event = try XCTUnwrap(context.fetch(CDEventEntity.fetchRequest()).first)
        event.dateType = EventDateType.permanent.rawValue
        let old = Date().addingTimeInterval(-40 * 86_400)
        event.startDate = old.addingTimeInterval(-86_400)
        let change = InventoryChangeModel(productId: fixture.productIds["大福"]!, change: -1, reason: .internalUse,
                                          timestamp: old)
        InventoryChangeRepository.insertChange(change, eventId: fixture.eventId, at: old, in: context)
        try context.save()
        let viewModel = InventoryViewModel(dataSource: try fixture.makeDataSource())
        viewModel.updateAccess(.allowAll)
        viewModel.loadData()

        let succeeded = await viewModel.prepareExport()

        XCTAssertTrue(succeeded)
        let url = try XCTUnwrap(viewModel.currentShareItems.first as? URL)
        defer { try? FileManager.default.removeItem(at: url) }
        let changes = try XLSXTestReader(data: Data(contentsOf: url)).cells(sheet: 1).values.compactMap(\.text)
        XCTAssertTrue(changes.contains { $0.contains(InventoryChangeReason.internalUse.displayName) }, "匯出整個場次，不看時間範圍")
    }

    // MARK: - 實際點 chip、捲動

    private func harness() -> InteractionHarness<some View> {
        InteractionHarness(
            NavigationStack {
                InventoryView(
                    viewModel: viewModel,
                    showShareSheet: .constant(false),
                    formTarget: .constant(nil),
                    detailTarget: .constant(nil)
                )
            }
            .environmentObject(ProductRepository(container: fixture.container))
            .environmentObject(BundleRepository(container: fixture.container))
        )
    }

    private var titles: [String] {
        [String.localized("bundleChipCombo"), String.localized("bundleChipFixed"), "甜點", "飲料", "季節"]
    }

    func testTappingChipsScrollsAndHighlights() throws {
        let h = harness()
        XCTAssertEqual(h.selectedLabels, [titles[0]])
        XCTAssertTrue(h.tap("飲料"))
        XCTAssertGreaterThan(try XCTUnwrap(h.mainScrollView).contentOffset.y, 0, "清單有捲動")
        XCTAssertEqual(h.selectedLabels, ["飲料"])
        XCTAssertTrue(h.tap(titles[0]))
        XCTAssertEqual(try XCTUnwrap(h.mainScrollView).contentOffset.y, 0, accuracy: 1)
        XCTAssertEqual(h.selectedLabels, [titles[0]])
    }

    func testScrollingVisitsEverySectionInOrder() throws {
        let h = harness()
        let scrollView = try XCTUnwrap(h.mainScrollView)
        let maxY = scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom
        XCTAssertGreaterThan(maxY, 0)
        var down: [String] = []
        for y in stride(from: 0, through: maxY, by: 20) {
            h.scroll(toY: y)
            if let label = h.selectedLabels.first, down.last != label { down.append(label) }
        }
        XCTAssertEqual(down, titles)
        var up: [String] = []
        for y in stride(from: maxY, through: 0, by: -20) {
            h.scroll(toY: y)
            if let label = h.selectedLabels.first, up.last != label { up.append(label) }
        }
        XCTAssertEqual(up, titles.reversed())
    }
}

/// 商品表單的類別選單文字
final class AddNewProductCategoryLabelTests: XCTestCase {

    func testCategoryLabelShowsTheSelectedCategoryOrThePlaceholder() {
        var disabled = CategoryModel(id: UUID(), name: "停用")
        disabled.isDisabled = true
        let drinks = CategoryModel(id: UUID(), name: "飲料")
        let vm = AddNewProductViewModel(event: .mock(), categories: [drinks, disabled], products: [], transactionIndex: .empty)

        XCTAssertEqual(vm.selectedCategoryLabel, "飲料")
        vm.selectedCategoryID = nil
        XCTAssertEqual(vm.selectedCategoryLabel, String.localized("addProductCategoryPlaceholder"))
        vm.selectedCategoryID = disabled.id
        XCTAssertEqual(vm.selectedCategoryLabel, String.localized("addProductCategoryPlaceholder"))
    }
}
