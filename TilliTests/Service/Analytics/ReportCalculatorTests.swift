//
//  ReportCalculatorTests.swift
//  TilliTests
//
//  報表所有數字的計算（設計文件 §5）：用一份 3 天的固定資料，
//  含單點、套餐、組合、整筆折扣、現金與兩個收款碼（其中一個改過名且已刪除）、
//  一筆作廢（兩台各作廢一次）、一筆補記帳、一個已被刪除的商品、沒賣出的商品與套餐。
//

import XCTest
@testable import Tilli

final class ReportCalculatorTests: XCTestCase {

    // MARK: - 固定資料

    private let calendar = Calendar.current
    private lazy var day0 = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        let base = calendar.date(byAdding: .day, value: day, to: day0)!
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: base)!
    }

    private let eventId = UUID()
    private let dessertId = UUID(), drinkId = UUID(), craftId = UUID()
    private lazy var daifuku = ProductModel.mock(name: "大福", price: 60, categoryId: dessertId)
    private lazy var bean = ProductModel.mock(name: "紅豆餅", price: 40, categoryId: dessertId)
    private lazy var roll = ProductModel.mock(name: "抹茶捲", price: 90, categoryId: dessertId)
    private lazy var coffee = ProductModel.mock(name: "手沖咖啡", price: 100, categoryId: drinkId)
    private lazy var tea = ProductModel.mock(name: "冷泡茶", price: 70, categoryId: drinkId)
    private lazy var sticker = ProductModel.mock(name: "貼紙組", price: 30, categoryId: craftId)
    private lazy var gift = ProductModel.mock(name: "限定禮盒", price: 320, categoryId: dessertId, isDisabled: true)
    private let deletedBagId = UUID()

    private let setBundle = BundleModel.fixedMock(name: "午茶套餐", price: 160)
    private let comboBundle = BundleModel.mock(name: "甜點任選 3 個", price: 110, mode: .chooseAny(count: 3))
    private let unsoldBundle = BundleModel.fixedMock(name: "紀念小物組", price: 300)

    private let lineId = UUID(), jkoId = UUID()
    private var t5: TransactionModel!
    private var input: ReportInput!

    private func item(_ product: ProductModel, price: Decimal? = nil, quantity: Int, categoryId: UUID? = nil, category: String? = nil,
                      allocated: Decimal = 0, bundleDiscount: Decimal = 0,
                      bundle: BundleModel? = nil, kind: BundleKind? = nil, groups: Int? = nil, name: String? = nil) -> SummaryItemModel {
        SummaryItemModel(
            productId: product.id, name: name ?? product.name, price: price ?? product.price,
            categoryId: categoryId ?? product.categoryId, category: category ?? "快照類別", quantity: quantity,
            timestamp: Date(), allocatedDiscount: allocated, bundleId: bundle?.id, bundleName: bundle?.name,
            bundleDiscount: bundleDiscount, bundleKind: kind, bundleGroupCount: groups
        )
    }

    private func tx(_ date: Date, _ items: [SummaryItemModel], total: Decimal, method: PaymentMethod = .cash,
                    qr: (UUID, String)? = nil, occurredAt: Date? = nil, id: UUID = UUID()) -> TransactionModel {
        var t = TransactionModel.mock(id: id, eventId: eventId, items: items, totalAmount: total, paymentMethod: method,
                                      timestamp: date, occurredAt: occurredAt)
        t.paymentQRCodeId = qr?.0
        t.paymentQRCodeName = qr?.1
        return t
    }

    override func setUp() {
        super.setUp()
        let bag = ProductModel.mock(id: deletedBagId, name: "帆布袋", price: 250, categoryId: craftId)

        // T1 d0 11:00 現金：大福 ×2 單點
        let t1 = tx(at(0, 11), [item(daifuku, quantity: 2, categoryId: dessertId)], total: 120)
        // T2 d0 12:30 LINE Pay：午茶套餐 1 份（抹茶捲＋手沖咖啡，優惠 30）
        let t2 = tx(at(0, 12, 30), [
            item(roll, quantity: 1, allocated: 15, bundleDiscount: 15, bundle: setBundle, kind: .fixed),
            item(coffee, quantity: 1, allocated: 15, bundleDiscount: 15, bundle: setBundle, kind: .fixed)
        ], total: 160, method: .ePayment, qr: (lineId, "LINE Pay"))
        // T3 d1 14:00 街口（舊名）：組合 1 組（大福 ×2＋紅豆餅 ×1，組合優惠 50，整筆折扣 10）
        let t3 = tx(at(1, 14), [
            item(daifuku, quantity: 2, categoryId: dessertId, allocated: 45, bundleDiscount: 37, bundle: comboBundle, kind: .chooseAny, groups: 1),
            item(bean, quantity: 1, allocated: 15, bundleDiscount: 13, bundle: comboBundle, kind: .chooseAny, groups: 1)
        ], total: 100, method: .ePayment, qr: (jkoId, "街口"))
        // T4 d1 15:15 現金：手沖咖啡 ×1，當時單價 90
        let t4 = tx(at(1, 15, 15), [item(coffee, price: 90, quantity: 1)], total: 90)
        // T5 d1 16:00 現金：冷泡茶 ×2，已作廢
        t5 = tx(at(1, 16), [item(tea, quantity: 2)], total: 140)
        // T6 d2 11:30 街口（新名）：冷泡茶 ×1
        let t6 = tx(at(2, 11, 30), [item(tea, quantity: 1)], total: 70, method: .ePayment, qr: (jkoId, "街口支付"))
        // T7 記錄在 d2 21:00、實際發生在 d0 18:00 的補記帳：已被刪除的帆布袋 ×1
        let t7 = tx(at(2, 21), [item(bag, quantity: 1, categoryId: craftId, category: "文創")], total: 250, occurredAt: at(0, 18))

        let voids = [
            TransactionVoidModel(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, transactionId: t5.id, eventId: eventId,
                                 voidedAt: at(1, 16, 45), reason: .other, note: nil, restocked: true, deviceName: "幫手 iPad"),
            TransactionVoidModel(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, transactionId: t5.id, eventId: eventId,
                                 voidedAt: at(1, 16, 30), reason: .inputError, note: nil, restocked: true, deviceName: "主機 iPhone")
        ]
        let event = EventModel.mock(id: eventId, startDate: at(0, 0), endDate: at(2, 0), dateType: .multi)
        let categories = [CategoryModel.mock(id: dessertId, name: "甜點", sortOrder: 0),
                          CategoryModel.mock(id: drinkId, name: "飲品", sortOrder: 1),
                          CategoryModel.mock(id: craftId, name: "文創", sortOrder: 2)]
        input = ReportInput(
            event: event,
            products: [daifuku, bean, roll, coffee, tea, sticker, gift],   // 帆布袋已刪除，不在清單裡
            categories: categories,
            bundles: [setBundle, comboBundle, unsoldBundle],
            transactions: [t1, t2, t3, t4, t5, t6, t7],
            voidIndex: TransactionVoidIndex(voids: voids),
            qrCodes: [QRCodeModel(id: lineId, name: "LINE Pay", sortOrder: 0),
                      QRCodeModel(id: jkoId, name: "街口支付", sortOrder: 1, deletedAt: at(2, 22))],
            range: ReportTimeRange(event: event, type: .all, now: at(2, 23)),
            now: at(2, 23)
        )
    }

    // MARK: - 銷售

    func testNetEqualsSumOfAllBreakdowns() {
        let sales = ReportCalculator.sales(input)
        let products = ReportCalculator.products(input)

        XCTAssertEqual(sales.net, 790)
        XCTAssertEqual(sales.count, 6)
        XCTAssertEqual(MoneyHelper.sum(sales.payments.map(\.amount)), sales.net)
        XCTAssertEqual(MoneyHelper.sum(sales.daily.map(\.net)), sales.net)
        XCTAssertEqual(MoneyHelper.sum(sales.hourly.map(\.amount)), sales.net)
        XCTAssertEqual(MoneyHelper.sum(sales.monthly.map(\.net)), sales.net)
        XCTAssertEqual(products.net, sales.net)
        XCTAssertEqual(MoneyHelper.sum(products.products.map(\.net)), sales.net)
        XCTAssertEqual(MoneyHelper.sum(products.categories.map(\.net)), sales.net)
    }

    func testVoidedTransactionsAreExcludedEverywhereButCounted() {
        let sales = ReportCalculator.sales(input)

        XCTAssertEqual(sales.voidCount, 1)
        XCTAssertEqual(sales.voidAmount, 140)
        XCTAssertEqual(sales.count + sales.voidCount, input.transactions.count)
        let tea = ReportCalculator.products(input).products.first { $0.productId == self.tea.id }
        XCTAssertEqual(tea?.quantity, 1, "作廢那筆的 2 杯不算")
    }

    func testRenamedQRCodeMergesByIdAndUsesCurrentNameEvenWhenDeleted() {
        let rows = ReportCalculator.sales(input).payments

        XCTAssertEqual(rows.map(\.method), [.cash, .ePayment, .ePayment])
        XCTAssertEqual(rows[0].amount, 460); XCTAssertEqual(rows[0].count, 3)
        XCTAssertEqual(rows[1].name, "LINE Pay"); XCTAssertEqual(rows[1].amount, 160)
        XCTAssertEqual(rows[2].name, "街口支付", "舊名「街口」與新名合併成一列，名稱用目前的")
        XCTAssertEqual(rows[2].amount, 170); XCTAssertEqual(rows[2].count, 2)
        XCTAssertEqual(rows[1].amount + rows[2].amount, 330, "電子支付各列加總 = 電子支付")
    }

    func testQRCodeUnknownToTheListFallsBackToSnapshotThenUnrecorded() {
        let orphanId = UUID()
        var extra = input!
        extra = ReportInput(
            event: extra.event, products: extra.products, categories: extra.categories, bundles: extra.bundles,
            transactions: extra.transactions + [
                tx(at(2, 12), [item(tea, quantity: 1)], total: 70, method: .ePayment, qr: (orphanId, "舊收款碼")),
                tx(at(2, 13), [item(tea, quantity: 1)], total: 70, method: .ePayment, qr: nil)
            ],
            voidIndex: extra.voidIndex, qrCodes: extra.qrCodes, range: extra.range, now: extra.now)

        let rows = ReportCalculator.sales(extra).payments.filter { $0.method == .ePayment }

        XCTAssertEqual(rows.map(\.name), ["LINE Pay", "街口支付", "舊收款碼", String.localized("reportQRCodeUnrecorded")])
        XCTAssertEqual(MoneyHelper.sum(rows.map(\.amount)), 470)
    }

    func testDailyListOmitsEmptyDaysButSeriesKeepsThemAndVoidsAreCounted() {
        let sales = ReportCalculator.sales(input)

        XCTAssertEqual(sales.daily.count, 3)
        XCTAssertEqual(sales.daily[0].net, 530)   // 補記帳那筆算在 d0
        XCTAssertEqual(sales.daily[0].count, 3)
        XCTAssertEqual(sales.daily[0].cash, 370)
        XCTAssertEqual(sales.daily[0].ePayment, 160)
        XCTAssertEqual(sales.daily[1].net, 190)
        XCTAssertEqual(sales.daily[1].voidCount, 1)
        XCTAssertEqual(sales.daily[1].voidAmount, 140)
        XCTAssertEqual(sales.dailySeries.count, 3)

        var quiet = input!
        quiet = ReportInput(event: quiet.event, products: quiet.products, categories: quiet.categories, bundles: quiet.bundles,
                            transactions: quiet.transactions.filter { $0.displayDate < at(1, 0) || $0.displayDate >= at(2, 0) },
                            voidIndex: quiet.voidIndex, qrCodes: quiet.qrCodes, range: quiet.range, now: quiet.now)
        let report = ReportCalculator.sales(quiet)
        XCTAssertEqual(report.daily.count, 2, "d1 沒有任何交易，清單不列")
        XCTAssertEqual(report.dailySeries.count, 3)
        XCTAssertEqual(report.dailySeries[1].net, 0)
    }

    func testHourlyOnlyActiveHoursAndPeakIsHighestAmount() {
        let sales = ReportCalculator.sales(input)

        XCTAssertEqual(sales.hourly.map(\.hour), [11, 12, 14, 15, 18])
        XCTAssertEqual(sales.hourly.first { $0.hour == 11 }?.count, 2)
        XCTAssertEqual(sales.hourly.first { $0.hour == 11 }?.amount, 190)
        XCTAssertEqual(sales.peakHour?.hour, 18, "補記帳依實際發生的 18:00 計")
        XCTAssertEqual(sales.bestDay?.net, 530)
    }

    func testPeakAndBestDayTieBreakToTheEarlierOne() {
        var tied = input!
        tied = ReportInput(event: tied.event, products: tied.products, categories: tied.categories, bundles: tied.bundles,
                           transactions: [tx(at(0, 15), [item(tea, quantity: 1)], total: 100),
                                          tx(at(1, 10), [item(tea, quantity: 1)], total: 100)],
                           voidIndex: .empty, qrCodes: [], range: tied.range, now: tied.now)
        let sales = ReportCalculator.sales(tied)

        XCTAssertEqual(sales.peakHour?.hour, 10, "金額相同取較早的小時")
        XCTAssertEqual(sales.bestDay?.date, day0, "金額相同取較早的日子")
    }

    func testMonthlyGroupsByCalendarMonth() {
        var spanning = input!
        let nextMonth = calendar.date(byAdding: .month, value: 1, to: at(0, 12))!
        spanning = ReportInput(event: spanning.event, products: spanning.products, categories: spanning.categories, bundles: spanning.bundles,
                               transactions: spanning.transactions + [tx(nextMonth, [item(tea, quantity: 1)], total: 70)],
                               voidIndex: spanning.voidIndex, qrCodes: spanning.qrCodes, range: spanning.range, now: spanning.now)
        let sales = ReportCalculator.sales(spanning)

        XCTAssertEqual(sales.monthly.count, 2)
        XCTAssertEqual(MoneyHelper.sum(sales.monthly.map(\.net)), 790 + 70)
    }

    // MARK: - 商品

    func testProductRowIdentityAndQuantitySplit() {
        let report = ReportCalculator.products(input)

        for row in report.products {
            XCTAssertEqual(row.gross - row.bundleDiscount - row.orderDiscount, row.net, row.name)
            XCTAssertEqual(row.single + row.inBundle + row.inCombo, row.quantity, row.name)
        }
        let daifuku = report.products.first { $0.productId == self.daifuku.id }!
        XCTAssertEqual(daifuku.quantity, 4)
        XCTAssertEqual(daifuku.single, 2); XCTAssertEqual(daifuku.inCombo, 2)
        XCTAssertEqual(daifuku.gross, 240); XCTAssertEqual(daifuku.bundleDiscount, 37); XCTAssertEqual(daifuku.orderDiscount, 8)
        XCTAssertEqual(daifuku.net, 195)
        XCTAssertEqual(report.totalQuantity, 4 + 1 + 1 + 2 + 1 + 1)
    }

    func testRowsSortByNetThenProductOrderAndPriceIsCurrent() {
        let report = ReportCalculator.products(input)

        XCTAssertEqual(report.products.map(\.name), ["帆布袋", "大福", "手沖咖啡", "抹茶捲", "冷泡茶", "紅豆餅"])
        let coffee = report.products.first { $0.productId == self.coffee.id }!
        XCTAssertEqual(coffee.price, 100, "T4 當時賣 90，但售價寫目前的 100")
        XCTAssertEqual(coffee.gross, 190, "原價合計用交易當時的單價")
    }

    func testDeletedProductUsesSnapshotNameAndLastSoldPrice() {
        let bag = ReportCalculator.products(input).products.first { $0.productId == self.deletedBagId }!

        XCTAssertEqual(bag.name, "帆布袋")
        XCTAssertEqual(bag.price, 250)
        XCTAssertEqual(bag.categoryName, "文創", "類別還在，用目前的名稱")
    }

    func testBundleServingsAndComboGroupsCountedOncePerTransaction() {
        let bundles = ReportCalculator.products(input).bundles
        let set = bundles.first { $0.id == self.setBundle.id }!
        let combo = bundles.first { $0.id == self.comboBundle.id }!

        XCTAssertEqual(set.count, 1)
        XCTAssertEqual(set.gross, 190); XCTAssertEqual(set.bundleDiscount, 30); XCTAssertEqual(set.net, 160)
        XCTAssertEqual(set.members.map(\.quantity), [1, 1])
        XCTAssertEqual(combo.count, 1, "兩列都帶組數 1，只算 1 組")
        XCTAssertEqual(combo.gross, 160); XCTAssertEqual(combo.bundleDiscount, 50); XCTAssertEqual(combo.orderDiscount, 10)
        XCTAssertEqual(combo.net, 100)
    }

    func testUnsoldIncludesBundlesAndFlagsDisabled() {
        let report = ReportCalculator.products(input)

        let names = report.unsold.map(\.name)
        XCTAssertEqual(Set(names), ["貼紙組", "限定禮盒", "紀念小物組"])
        XCTAssertEqual(report.unsold.first { $0.name == "限定禮盒" }?.isDisabled, true)
        XCTAssertEqual(report.unsold.first { $0.name == "紀念小物組" }?.isBundle, true)
        XCTAssertEqual(report.bundles.first { $0.id == self.unsoldBundle.id }?.count, 0)
    }

    func testSoldBundleThatWasDeletedStillAppearsWithPriceFromItsLastSale() {
        var removed = input!
        removed = ReportInput(event: removed.event, products: removed.products, categories: removed.categories,
                              bundles: [comboBundle, unsoldBundle],   // 午茶套餐已從設定刪除
                              transactions: removed.transactions, voidIndex: removed.voidIndex, qrCodes: removed.qrCodes,
                              range: removed.range, now: removed.now)

        let set = ReportCalculator.products(removed).bundles.first { $0.id == self.setBundle.id }

        XCTAssertEqual(set?.name, "午茶套餐")
        XCTAssertEqual(set?.price, 160, "Σ（成員原價 − 套餐優惠）÷ 份數")
    }

    func testCategoriesGroupBySnapshotIdWithCurrentNames() {
        let categories = ReportCalculator.products(input).categories

        XCTAssertEqual(categories.map(\.name), ["甜點", "文創", "飲品"])
        XCTAssertEqual(categories.map(\.net), [295, 250, 245])
        XCTAssertEqual(categories.map(\.quantity), [6, 1, 3])
    }

    // MARK: - 邊界

    func testEmptyRangeReturnsZerosWithoutDividingByZero() {
        let empty = ReportInput(event: input.event, products: input.products, categories: input.categories,
                                bundles: input.bundles, transactions: [],
                                voidIndex: .empty, qrCodes: input.qrCodes, range: input.range, now: input.now)
        let sales = ReportCalculator.sales(empty)
        let products = ReportCalculator.products(empty)

        XCTAssertEqual(sales.net, 0); XCTAssertEqual(sales.count, 0)
        XCTAssertTrue(sales.payments.isEmpty); XCTAssertTrue(sales.hourly.isEmpty); XCTAssertNil(sales.peakHour)
        XCTAssertEqual(products.net, 0); XCTAssertTrue(products.products.isEmpty)
        XCTAssertEqual(products.unsold.count, 10, "沒有交易時，7 個商品與 3 個套餐／組合都是未售出")
    }

    func testOnlyVoidedTransactionsLeaveZeroNetButKeepVoidCount() {
        let onlyVoid = ReportInput(event: input.event, products: input.products, categories: input.categories, bundles: input.bundles,
                                   transactions: [t5], voidIndex: input.voidIndex, qrCodes: input.qrCodes, range: input.range, now: input.now)
        let sales = ReportCalculator.sales(onlyVoid)

        XCTAssertEqual(sales.net, 0); XCTAssertEqual(sales.count, 0)
        XCTAssertEqual(sales.voidCount, 1); XCTAssertEqual(sales.voidAmount, 140)
        XCTAssertEqual(sales.daily.count, 1, "只有作廢的日子仍列出（要看得到作廢筆數）")
    }

    func testZeroDecimalCurrencyAmountsStayIntegers() {
        var jpyEvent = input.event
        jpyEvent.currency = "JPY"
        let jpy = ReportInput(event: jpyEvent, products: input.products, categories: input.categories, bundles: input.bundles,
                              transactions: input.transactions, voidIndex: input.voidIndex, qrCodes: input.qrCodes, range: input.range, now: input.now)

        XCTAssertEqual(ReportCalculator.sales(jpy).net, 790)
        XCTAssertEqual(ReportCalculator.products(jpy).products.map(\.net).reduce(0, +), 790)
    }
}
