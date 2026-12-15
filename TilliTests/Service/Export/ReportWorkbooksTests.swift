//
//  ReportWorkbooksTests.swift
//  TilliTests
//
//  四個 Excel 檔案的分頁、欄位、作廢規則、合計與幣別（設計文件 §10）。
//  資料與 `ReportCalculatorTests` 同一個故事：3 天、套餐、組合、整筆折扣、現金與兩個收款碼、
//  一筆作廢（兩台各作廢一次）、一筆補記帳、一個已刪除的商品、沒賣出的商品與套餐。
//

import XCTest
@testable import Tilli

final class ReportWorkbooksTests: XCTestCase {

    // MARK: - 固定資料

    private let calendar = Calendar.current
    private lazy var day0 = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        let base = calendar.date(byAdding: .day, value: day, to: day0)!
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: base)!
    }

    private let eventId = UUID()
    private let dessertId = UUID(), drinkId = UUID()
    private lazy var daifuku = ProductModel.mock(name: "大福", price: 60, categoryId: dessertId)
    private lazy var bean = ProductModel.mock(name: "紅豆餅", price: 40, categoryId: dessertId)
    private lazy var roll = ProductModel.mock(name: "抹茶捲", price: 90, categoryId: dessertId)
    private lazy var coffee = ProductModel.mock(name: "手沖咖啡", price: 100, categoryId: drinkId)
    private lazy var tea = ProductModel.mock(name: "冷泡茶", price: 70, categoryId: drinkId)
    private lazy var sticker = ProductModel.mock(name: "貼紙組", price: 30, categoryId: drinkId, isDisabled: true)
    private let setBundle = BundleModel.fixedMock(name: "午茶套餐", price: 160)
    private let comboBundle = BundleModel.mock(name: "甜點任選 3 個", price: 110, mode: .chooseAny(count: 3))
    private let unsoldBundle = BundleModel.fixedMock(name: "紀念小物組", price: 300)
    private let lineId = UUID(), jkoId = UUID()
    private var t5Id: UUID!
    private var input: ReportInput!
    private var context: WorkbookContext!

    private func item(_ product: ProductModel, price: Decimal? = nil, quantity: Int, allocated: Decimal = 0, bundleDiscount: Decimal = 0,
                      bundle: BundleModel? = nil, kind: BundleKind? = nil, groups: Int? = nil) -> SummaryItemModel {
        SummaryItemModel(productId: product.id, name: product.name, price: price ?? product.price, categoryId: product.categoryId,
                         category: product.categoryId == dessertId ? "甜點" : "飲品", quantity: quantity, timestamp: Date(),
                         allocatedDiscount: allocated, bundleId: bundle?.id, bundleName: bundle?.name,
                         bundleDiscount: bundleDiscount, bundleKind: kind, bundleGroupCount: groups)
    }

    private func tx(_ date: Date, _ items: [SummaryItemModel], total: Decimal, method: PaymentMethod = .cash,
                    qr: (UUID, String)? = nil, device: String = "主機 iPhone", occurredAt: Date? = nil) -> TransactionModel {
        var t = TransactionModel.mock(eventId: eventId, items: items, totalAmount: total, paymentMethod: method, timestamp: date, occurredAt: occurredAt)
        t.paymentQRCodeId = qr?.0
        t.paymentQRCodeName = qr?.1
        t.deviceName = device
        return t
    }

    override func setUp() {
        super.setUp()
        let t1 = tx(at(0, 11), [item(daifuku, quantity: 2)], total: 120)
        let t2 = tx(at(0, 12, 30), [
            item(roll, quantity: 1, allocated: 15, bundleDiscount: 15, bundle: setBundle, kind: .fixed),
            item(coffee, quantity: 1, allocated: 15, bundleDiscount: 15, bundle: setBundle, kind: .fixed)
        ], total: 160, method: .ePayment, qr: (lineId, "LINE Pay"))
        let t3 = tx(at(1, 14), [
            item(daifuku, quantity: 2, allocated: 45, bundleDiscount: 37, bundle: comboBundle, kind: .chooseAny, groups: 1),
            item(bean, quantity: 1, allocated: 15, bundleDiscount: 13, bundle: comboBundle, kind: .chooseAny, groups: 1)
        ], total: 100, method: .ePayment, qr: (jkoId, "街口"), device: "幫手 iPad")
        let t4 = tx(at(1, 15, 15), [item(coffee, price: 90, quantity: 1)], total: 90)
        let t5 = tx(at(1, 16), [item(tea, quantity: 2)], total: 140)
        t5Id = t5.id
        let t6 = tx(at(2, 11, 30), [item(tea, quantity: 1)], total: 70, method: .ePayment, qr: (jkoId, "街口支付"))
        let t7 = tx(at(2, 21), [item(daifuku, quantity: 1, allocated: 0)], total: 60, occurredAt: at(0, 18))

        let voids = [
            TransactionVoidModel(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, transactionId: t5.id, eventId: eventId,
                                 voidedAt: at(1, 16, 45), reason: .other, note: "較晚的那筆", restocked: false, deviceName: "幫手 iPad"),
            TransactionVoidModel(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, transactionId: t5.id, eventId: eventId,
                                 voidedAt: at(1, 16, 30), reason: .inputError, note: nil, restocked: true, deviceName: "主機 iPhone")
        ]
        let event = EventModel.mock(id: eventId, title: "週末市集", startDate: at(0, 0), endDate: at(2, 0), dateType: .multi)
        let categories = [CategoryModel.mock(id: dessertId, name: "甜點", sortOrder: 0), CategoryModel.mock(id: drinkId, name: "飲品", sortOrder: 1)]
        input = ReportInput(event: event, products: [daifuku, bean, roll, coffee, tea, sticker], categories: categories,
                            bundles: [setBundle, comboBundle, unsoldBundle],
                            transactions: [t1, t2, t3, t4, t5, t6, t7], voidIndex: TransactionVoidIndex(voids: voids),
                            qrCodes: [QRCodeModel(id: lineId, name: "LINE Pay", sortOrder: 0), QRCodeModel(id: jkoId, name: "街口支付", sortOrder: 1, deletedAt: at(2, 22))],
                            range: ReportTimeRange(event: event, type: .all, now: at(2, 23)), now: at(2, 23))
        context = WorkbookContext(event: event, range: input.range, exportedAt: at(2, 23))
    }

    // MARK: - 取值小幫手

    private func sheet(_ exported: ExportedWorkbook, _ key: String.LocalizationValue) -> XLSXSheet {
        let name = String.localized(key)
        return exported.workbook.sheets.first { $0.name == name }!
    }

    private func columnIndex(_ sheet: XLSXSheet, _ header: String) -> Int {
        sheet.columns.firstIndex { $0.header == header }!
    }

    /// 數字格（金額 `.number` 或筆數 `.integer`）的值
    private func numeric(_ cell: XLSXCell) -> Decimal? {
        switch cell {
        case .number(let value): return value
        case .integer(let value): return Decimal(value)
        default: return nil
        }
    }

    private func decimals(_ sheet: XLSXSheet, _ header: String) -> [Decimal] {
        let index = columnIndex(sheet, header)
        return sheet.rows.compactMap { row in
            numeric(row.cells[index])
        }
    }

    private func sum(_ values: [Decimal]) -> Decimal { MoneyHelper.sum(values) }

    private func cell(_ row: XLSXRow, _ sheet: XLSXSheet, _ header: String) -> XLSXCell { row.cells[columnIndex(sheet, header)] }

    private func text(_ cell: XLSXCell) -> String? {
        if case .text(let value) = cell { return value }
        return nil
    }

    private func money(_ key: String.LocalizationValue) -> String { "\(String.localized(key))(TWD)" }

    // MARK: - 交易明細檔

    func testTransactionSheetColumnOrderAndVoidRows() throws {
        let exported = ReportWorkbooks.transactions(input, context: context)
        let transactions = sheet(exported, "xlSheetTransactions")

        XCTAssertEqual(transactions.columns.map(\.header), [
            String.localized("xlDateTime"), String.localized("xlTransactionNumber"), String.localized("xlStatus"), String.localized("xlBackdated"),
            String.localized("xlDevice"), String.localized("xlPayment"), String.localized("xlQRCode"),
            money("xlGross"), money("xlBundleDiscount"), money("xlOrderDiscount"), money("xlNetAmount"), money("xlVoidAmount"),
            String.localized("xlVoidTime"), String.localized("xlVoidDevice"), String.localized("xlVoidReason"), String.localized("xlVoidNote"), String.localized("xlStock")
        ])
        XCTAssertEqual(transactions.rows.count, 7)

        let voided = try XCTUnwrap(transactions.rows.first { $0.style == .voided })
        XCTAssertEqual(transactions.rows.filter { $0.style == .voided }.count, 1)
        guard case .empty = cell(voided, transactions, money("xlNetAmount")) else { return XCTFail("作廢列的實收金額要留空") }
        guard case .number(let amount) = cell(voided, transactions, money("xlVoidAmount")) else { return XCTFail("作廢列要有作廢金額") }
        XCTAssertEqual(amount, 140)
        XCTAssertEqual(text(cell(voided, transactions, String.localized("xlStatus"))), String.localized("xlStatusVoided"))

        let normal = try XCTUnwrap(transactions.rows.first { $0.style == .normal })
        guard case .empty = cell(normal, transactions, money("xlVoidAmount")) else { return XCTFail("正常列的作廢金額要留空") }
    }

    func testRowsAreOrderedByTimeAndBackdatedUsesOccurredTime() throws {
        let transactions = sheet(ReportWorkbooks.transactions(input, context: context), "xlSheetTransactions")
        let dates = transactions.rows.compactMap { row -> Date? in
            if case .dateTime(let date) = row.cells[0] { return date }
            return nil
        }

        XCTAssertEqual(dates, dates.sorted())
        let backdated = try XCTUnwrap(transactions.rows.first { text(cell($0, transactions, String.localized("xlBackdated"))) == String.localized("xlYes") })
        guard case .dateTime(let date) = backdated.cells[0] else { return XCTFail() }
        XCTAssertEqual(date, at(0, 18))
    }

    func testTransactionIdentityHoldsForEveryRow() {
        let transactions = sheet(ReportWorkbooks.transactions(input, context: context), "xlSheetTransactions")
        let gross = columnIndex(transactions, money("xlGross")), bundle = columnIndex(transactions, money("xlBundleDiscount"))
        let order = columnIndex(transactions, money("xlOrderDiscount")), net = columnIndex(transactions, money("xlNetAmount"))
        let voided = columnIndex(transactions, money("xlVoidAmount"))
        func value(_ cell: XLSXCell) -> Decimal { numeric(cell) ?? 0 }

        for row in transactions.rows {
            let left = value(row.cells[gross]) - value(row.cells[bundle]) - value(row.cells[order])
            XCTAssertEqual(left, value(row.cells[net]) + value(row.cells[voided]))
        }
    }

    func testLineSheetSumsEqualTransactionSheetSums() {
        let exported = ReportWorkbooks.transactions(input, context: context)
        let transactions = sheet(exported, "xlSheetTransactions"), lines = sheet(exported, "xlSheetLines")

        XCTAssertEqual(sum(decimals(lines, money("xlLineGross"))), sum(decimals(transactions, money("xlGross"))))
        XCTAssertEqual(sum(decimals(lines, money("xlBundleDiscount"))), sum(decimals(transactions, money("xlBundleDiscount"))))
        XCTAssertEqual(sum(decimals(lines, money("xlOrderDiscount"))), sum(decimals(transactions, money("xlOrderDiscount"))))
        XCTAssertEqual(sum(decimals(lines, money("xlNetAmount"))), sum(decimals(transactions, money("xlNetAmount"))))
        XCTAssertEqual(sum(decimals(lines, money("xlVoidAmount"))), sum(decimals(transactions, money("xlVoidAmount"))))
    }

    func testDuplicateVoidUsesEarliestRecord() throws {
        let transactions = sheet(ReportWorkbooks.transactions(input, context: context), "xlSheetTransactions")
        let row = try XCTUnwrap(transactions.rows.first { $0.style == .voided })

        guard case .dateTime(let when) = cell(row, transactions, String.localized("xlVoidTime")) else { return XCTFail() }
        XCTAssertEqual(when, at(1, 16, 30))
        XCTAssertEqual(text(cell(row, transactions, String.localized("xlVoidDevice"))), "主機 iPhone")
        XCTAssertEqual(text(cell(row, transactions, String.localized("xlVoidReason"))), VoidReason.inputError.displayName)
        guard case .empty = cell(row, transactions, String.localized("xlVoidNote")) else { return XCTFail("較早那筆沒有備註，不能拿到較晚那筆的備註") }
        XCTAssertEqual(text(cell(row, transactions, String.localized("xlStock"))), String.localized("xlRestocked"))
    }

    func testQRCodeColumnUsesCurrentNameAndLeavesCashEmpty() throws {
        let transactions = sheet(ReportWorkbooks.transactions(input, context: context), "xlSheetTransactions")
        let names = transactions.rows.map { text(cell($0, transactions, String.localized("xlQRCode"))) }

        XCTAssertEqual(names.compactMap { $0 }.sorted(), ["LINE Pay", "街口支付", "街口支付"], "改名前的「街口」也顯示目前名稱")
    }

    // MARK: - 商品績效檔

    func testProductsWorkbookSheetsAndTotals() throws {
        let exported = ReportWorkbooks.products(input, context: context)

        XCTAssertEqual(exported.workbook.sheets.map(\.name), [
            String.localized("xlSheetSummary"), String.localized("xlSheetProducts"), String.localized("xlSheetBundles"),
            String.localized("xlSheetCategories"), String.localized("xlSheetNotes")
        ])
        XCTAssertEqual(String.localized("xlSheetBundles"), "套餐／組合（已含於商品）")

        let products = sheet(exported, "xlSheetProducts")
        let total = try XCTUnwrap(products.rows.last)
        XCTAssertEqual(total.style, .total)
        guard case .number(let net) = cell(total, products, money("xlNetAmount")) else { return XCTFail() }
        XCTAssertEqual(net, 600, "T1 120 + T2 160 + T3 100 + T4 90 + T6 70 + T7 60，不含作廢的 T5")
        XCTAssertEqual(sum(decimals(products, money("xlNetAmount"))), net * 2, "各列加總 + 合計列")

        let unsold = products.rows.filter { row in
            if case .empty = row.cells[0] { return row.style == .normal }
            return false
        }
        XCTAssertEqual(unsold.count, 1, "只有貼紙組沒賣出")
        XCTAssertEqual(text(unsold[0].cells[1]), "貼紙組")
        XCTAssertEqual(text(unsold[0].cells[4]), String.localized("xlUnavailable"))
    }

    func testProductsShareColumnSumsToOneHundredPercent() {
        let products = sheet(ReportWorkbooks.products(input, context: context), "xlSheetProducts")
        let index = columnIndex(products, String.localized("xlShare"))
        let shares = products.rows.dropLast().compactMap { row -> Decimal? in
            if case .percent(let value) = row.cells[index] { return value }
            return nil
        }

        XCTAssertEqual(sum(shares), 1)
    }

    func testBundleSheetListsUnsoldBundleWithZeros() throws {
        let bundles = sheet(ReportWorkbooks.products(input, context: context), "xlSheetBundles")
        let unsold = try XCTUnwrap(bundles.rows.first { text($0.cells[0]) == "紀念小物組" })

        guard case .number(let sold) = unsold.cells[3], case .number(let net) = unsold.cells[8] else { return XCTFail() }
        XCTAssertEqual(sold, 0)
        XCTAssertEqual(net, 0)
        XCTAssertEqual(bundles.rows.count, 3)
    }

    func testProductsSummaryStatesExcludedVoids() {
        let summary = sheet(ReportWorkbooks.products(input, context: context), "xlSheetSummary")
        let row = summary.rows.first { text($0.cells[0]) == String.localized("xlSumVoidExcluded") }

        XCTAssertEqual(row.flatMap { numeric($0.cells[1]) }, 1, "摘要要寫明作廢筆數沒有計入")
    }

    // MARK: - 銷售分析檔

    func testSalesWorkbookTotalsMatchSummary() throws {
        let exported = ReportWorkbooks.sales(input, context: context)
        let summary = sheet(exported, "xlSheetSummary")
        let netRow = try XCTUnwrap(summary.rows.first { text($0.cells[0]) == money("xlNetAmount") })
        guard case .number(let net) = netRow.cells[1] else { return XCTFail() }

        XCTAssertEqual(net, 600)
        for key in [String.LocalizationValue("xlSheetPayments"), "xlSheetDaily", "xlSheetHourly"] {
            let s = sheet(exported, key)
            XCTAssertEqual(s.rows.last?.style, .total)
            XCTAssertEqual(decimals(s, money("xlNetAmount")).last, net, s.name)
        }
        let payments = sheet(exported, "xlSheetPayments")
        XCTAssertEqual(sum(decimals(payments, money("xlNetAmount")).dropLast()), net, "各付款方式列加總等於實收")
    }

    func testSalesWorkbookMonthlySheetOnlyOverSixtyDays() {
        XCTAssertFalse(ReportWorkbooks.sales(input, context: context).workbook.sheets.contains { $0.name == String.localized("xlSheetMonthly") })

        var permanent = input.event
        permanent.dateType = .permanent
        permanent.endDate = nil
        let now = at(2, 23)
        let today = calendar.startOfDay(for: now)
        permanent.startDate = calendar.date(byAdding: .day, value: -300, to: today)!
        var range = ReportTimeRange(event: permanent, type: .custom, now: now)
        range.customStart = calendar.date(byAdding: .day, value: -60, to: today)!
        range.customEnd = today
        let longInput = ReportInput(event: permanent, products: input.products, categories: input.categories, bundles: input.bundles, transactions: input.transactions,
                                    voidIndex: input.voidIndex, qrCodes: input.qrCodes, range: range, now: now)
        let exported = ReportWorkbooks.sales(longInput, context: WorkbookContext(event: permanent, range: range, exportedAt: at(2, 23)))

        XCTAssertTrue(range.exceedsSixtyDays(now: now))
        XCTAssertEqual(exported.workbook.sheets.map(\.name).filter { $0 == String.localized("xlSheetMonthly") }.count, 1)
    }

    func testDailySheetListsVoidCountAndAmount() throws {
        let daily = sheet(ReportWorkbooks.sales(input, context: context), "xlSheetDaily")
        let counts = decimals(daily, String.localized("xlVoidCount"))
        let amounts = decimals(daily, money("xlVoidAmount"))

        XCTAssertEqual(counts, [0, 1, 0, 1])
        XCTAssertEqual(amounts, [0, 140, 0, 140])
    }

    // MARK: - 庫存檔

    func testInventoryWorkbookListsTransactionNumbersAndOnlyCountedVoidReturns() throws {
        let transactionId = UUID(), effectiveVoid = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let otherVoid = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        let voidIndex = TransactionVoidIndex(voids: [
            TransactionVoidModel(id: effectiveVoid, transactionId: transactionId, eventId: eventId, voidedAt: at(0, 14), reason: .other, note: nil, restocked: true),
            TransactionVoidModel(id: otherVoid, transactionId: transactionId, eventId: eventId, voidedAt: at(0, 15), reason: .other, note: nil, restocked: true)
        ])
        func change(_ reason: InventoryChangeReason, _ amount: Int, _ hour: Int, tx: UUID? = nil, void: UUID? = nil, bundle: String? = nil) -> InventoryChangeModel {
            InventoryChangeModel(productId: daifuku.id, change: amount, reason: reason, transactionId: tx, timestamp: at(0, hour),
                                 bundleName: bundle, deviceName: "不該出現", voidId: void)
        }
        var product = daifuku
        product.stock = 9   // 10 進貨 − 2 銷售 + 1 回流（有效那筆）
        let item = InventoryProductItem(id: product.id, product: product, changes: [
            change(.purchase, 10, 9), change(.salesOut, -2, 13, tx: transactionId, bundle: "午茶套餐"),
            change(.voidRestock, 1, 14, tx: transactionId, void: effectiveVoid), change(.voidRestock, 1, 15, tx: transactionId, void: otherVoid)
        ])

        let exported = ReportWorkbooks.inventory(items: [item], categories: input.categories, voidIndex: voidIndex, context: context)
        let changes = sheet(exported, "xlSheetInventoryChanges")

        XCTAssertFalse(changes.columns.contains { $0.header == String.localized("xlDevice") }, "庫存異動不列收銀裝置")
        XCTAssertEqual(changes.rows.count, 3, "沒有計入庫存的那筆回流不列")
        XCTAssertEqual(decimals(changes, String.localized("xlAfterStock")), [10, 8, 9])
        let number = TransactionModel.displayNumber(for: transactionId)
        XCTAssertEqual(changes.rows.compactMap { text(cell($0, changes, String.localized("xlTransactionNumber"))) }, [number, number])
        XCTAssertEqual(text(cell(changes.rows[1], changes, String.localized("xlInventoryBundle"))), "午茶套餐")
        XCTAssertEqual(exported.workbook.sheets.last?.name, String.localized("xlSheetNotes"))
    }

    func testInventoryOverviewStatusAndPeriodTotals() throws {
        var low = daifuku; low.stock = 2
        var oversold = bean; oversold.stock = -1
        let items = [
            InventoryProductItem(id: low.id, product: low, changes: [InventoryChangeModel(productId: low.id, change: 2, reason: .purchase, timestamp: at(0, 9))]),
            InventoryProductItem(id: oversold.id, product: oversold, changes: [InventoryChangeModel(productId: oversold.id, change: -1, reason: .salesOut, timestamp: at(0, 9))])
        ]
        let overview = sheet(ReportWorkbooks.inventory(items: items, categories: input.categories, voidIndex: .empty, context: context), "xlSheetInventory")
        let statuses = overview.rows.map { text(cell($0, overview, String.localized("xlStockStatus"))) }

        XCTAssertEqual(statuses, [String.localized("xlStockLow"), String.localized("xlStockOversold")])
        XCTAssertEqual(decimals(overview, String.localized("xlPeriodOut")), [0, -1], "出庫是負數")
    }

    // MARK: - 共用規則

    func testSummaryRowsHaveCurrencyAndRange() throws {
        let summary = sheet(ReportWorkbooks.transactions(input, context: context), "xlSheetSummary")
        let labels = summary.rows.map { text($0.cells[0]) }

        XCTAssertEqual(labels.prefix(4).compactMap { $0 }, [String.localized("xlEvent"), String.localized("xlRange"), String.localized("xlExportedAt"), String.localized("xlCurrency")])
        XCTAssertEqual(text(summary.rows[0].cells[1]), "週末市集")
        XCTAssertEqual(text(summary.rows[1].cells[1]), "\(DateFormatter.standardDate.string(from: at(0, 0))) - \(DateFormatter.standardDate.string(from: at(2, 0)))")
        XCTAssertEqual(text(summary.rows[3].cells[1]), "TWD")
    }

    func testHeadersCarryCurrencyCodeAndNumberFormatFollowsCurrency() throws {
        for (code, places) in [("JPY", 0), ("USD", 2)] {
            var event = input.event
            event.currency = code
            let range = ReportTimeRange(event: event, type: .all, now: input.now)
            let exported = ReportWorkbooks.sales(
                ReportInput(event: event, products: input.products, categories: input.categories, bundles: input.bundles, transactions: input.transactions,
                            voidIndex: input.voidIndex, qrCodes: input.qrCodes, range: range, now: input.now),
                context: WorkbookContext(event: event, range: range, exportedAt: at(2, 23)))
            let daily = sheet(exported, "xlSheetDaily")
            let column = try XCTUnwrap(daily.columns.first { $0.header == "\(String.localized("xlNetAmount"))(\(code))" })

            XCTAssertEqual(column.kind, .number(decimals: places), code)
        }
    }

    func testFileNames() {
        XCTAssertEqual(ReportWorkbooks.transactions(input, context: context).fileName,
                       "\(String.localized("xlFileTransactions"))_週末市集_\(compact(at(0, 0)))_\(compact(at(2, 0))).xlsx")

        var single = input.event
        single.dateType = .single
        single.endDate = single.startDate
        single.title = "場次/一:二\\三"
        let now = at(2, 23)
        let oneDay = ReportTimeRange(event: single, type: .all, now: now)
        let name = ReportWorkbooks.products(input, context: WorkbookContext(event: single, range: oneDay, exportedAt: at(2, 23))).fileName

        XCTAssertTrue(name.hasSuffix("_場次-一-二-三_\(compact(oneDay.actualStart(now: now))).xlsx"), name)
        XCTAssertFalse(name.contains("/"))
    }

    private func compact(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd"
        return formatter.string(from: date)
    }

    func testSheetNamesAreExcelSafeAndEveryFileHasNotes() throws {
        let inventory = ReportWorkbooks.inventory(items: [], categories: input.categories, voidIndex: .empty, context: context)
        let files = [ReportWorkbooks.transactions(input, context: context), ReportWorkbooks.products(input, context: context),
                     ReportWorkbooks.sales(input, context: context), inventory]
        let forbidden = Set("/\\?*[]:")

        for file in files {
            for sheet in file.workbook.sheets {
                XCTAssertLessThanOrEqual(sheet.name.utf16.count, 31, sheet.name)
                XCTAssertTrue(sheet.name.allSatisfy { !forbidden.contains($0) }, sheet.name)
            }
            XCTAssertEqual(file.workbook.sheets.last?.name, String.localized("xlSheetNotes"), file.fileName)
            let data = try XLSXWriter.data(for: file.workbook)
            XCTAssertNoThrow(try XLSXTestReader(data: data), file.fileName)
        }
        for file in files.dropLast() {
            XCTAssertEqual(file.workbook.sheets.first?.name, String.localized("xlSheetSummary"), file.fileName)
        }
        XCTAssertEqual(inventory.workbook.sheets.first?.name, String.localized("xlSheetInventory"), "庫存檔沒有摘要")
    }
}
