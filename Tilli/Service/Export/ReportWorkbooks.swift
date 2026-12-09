//
//  ReportWorkbooks.swift
//  Tilli
//
//  四個 Excel 檔案的內容：交易明細、商品績效、銷售分析、庫存。
//  數字全部來自 `ReportCalculator`（畫面用的同一份），這裡只負責排成分頁與欄位。
//  分頁、欄位與規則見 `docs/superpowers/specs/2026-12-02-reports-and-export-design.md` §10。
//

import Foundation

/// 匯出時的場次與範圍資訊
struct WorkbookContext {
    let event: EventModel
    let range: ReportTimeRange
    let exportedAt: Date
    let currency: Currency

    init(event: EventModel, range: ReportTimeRange, exportedAt: Date = Date()) {
        self.event = event
        self.range = range
        self.exportedAt = exportedAt
        self.currency = event.currencyValue
    }
}

typealias ExportedWorkbook = (fileName: String, workbook: XLSXWorkbook)

enum ReportWorkbooks {

    // MARK: - 交易明細

    static func transactions(_ input: ReportInput, context: WorkbookContext) -> ExportedWorkbook {
        let voidIndex = input.voidIndex
        let ordered = input.transactions.sorted { lhs, rhs in
            lhs.displayDate != rhs.displayDate ? lhs.displayDate < rhs.displayDate : lhs.id.uuidString < rhs.id.uuidString
        }
        let valid = ordered.filter { !voidIndex.isVoided($0.id) }
        let voids = ordered.filter { voidIndex.isVoided($0.id) }
        let netAmount = MoneyHelper.sum(valid.map(\.totalAmount))
        let voidAmount = MoneyHelper.sum(voids.map(\.totalAmount))
        let places = context.currency.decimalPlaces

        let transactionRows: [XLSXRow] = ordered.map { transaction in
            let record = voidIndex.voidRecord(for: transaction.id)
            let isVoided = record != nil
            let split = amounts(of: transaction.items)
            return XLSXRow(cells: [
                .dateTime(transaction.displayDate),
                .text(transaction.displayNumber),
                .text(isVoided ? t("xlStatusVoided") : t("xlStatusNormal")),
                transaction.isBackdated ? .text(t("xlYes")) : .empty,
                textOrEmpty(transaction.deviceName),
                .text(transaction.paymentMethod.displayName),
                textOrEmpty(transaction.paymentMethod == .ePayment
                            ? ReportCalculator.qrCodeName(for: transaction, qrCodes: input.qrCodes) ?? "" : ""),
                .number(split.gross), .number(split.bundleDiscount), .number(split.orderDiscount),
                isVoided ? .empty : .number(transaction.totalAmount),
                isVoided ? .number(transaction.totalAmount) : .empty,
                record.map { .dateTime($0.voidedAt) } ?? .empty,
                record.map { textOrEmpty($0.deviceName) } ?? .empty,
                record.map { .text($0.reason.displayName) } ?? .empty,
                record.map { textOrEmpty($0.note ?? "") } ?? .empty,
                record.map { .text($0.restocked ? t("xlRestocked") : t("xlNotRestocked")) } ?? .empty
            ], style: isVoided ? .voided : .normal)
        }

        let lineRows: [XLSXRow] = ordered.flatMap { transaction -> [XLSXRow] in
            let isVoided = voidIndex.isVoided(transaction.id)
            return transaction.items.map { item in
                let orderDiscount = MoneyHelper.subtract(item.allocatedDiscount, item.bundleDiscount)
                let kind: String
                switch item.bundleKind {
                case nil: kind = t("xlTypeSingle")
                case .fixed?: kind = t("xlTypeBundle")
                case .chooseAny?: kind = t("xlTypeCombo")
                }
                return XLSXRow(cells: [
                    .dateTime(transaction.displayDate),
                    .text(transaction.displayNumber),
                    .text(isVoided ? t("xlStatusVoided") : t("xlStatusNormal")),
                    textOrEmpty(transaction.deviceName),
                    .text(item.name),
                    .text(item.category),
                    .number(item.price), .number(Decimal(item.quantity)),
                    .number(item.total), .number(item.bundleDiscount), .number(orderDiscount),
                    isVoided ? .empty : .number(item.actualRevenue),
                    isVoided ? .number(item.actualRevenue) : .empty,
                    .text(kind),
                    textOrEmpty(item.bundleName ?? "")
                ], style: isVoided ? .voided : .normal)
            }
        }

        let money = { (key: String.LocalizationValue) in header(key, context) }
        let workbook = XLSXWorkbook(sheets: [
            summarySheet(context, extra: [
                (money("xlNetAmount"), .number(netAmount)),
                (t("xlSumTransactionCount"), .integer(valid.count)),
                (t("xlSumVoidCount"), .integer(voids.count)),
                (money("xlVoidAmount"), .number(voidAmount))
            ], decimals: places),
            XLSXSheet(name: t("xlSheetTransactions"), columns: [
                dateTime("xlDateTime"), text("xlTransactionNumber"), text("xlStatus"), text("xlBackdated"), text("xlDevice"),
                text("xlPayment"), text("xlQRCode"),
                amount("xlGross", context), amount("xlBundleDiscount", context), amount("xlOrderDiscount", context),
                amount("xlNetAmount", context), amount("xlVoidAmount", context),
                dateTime("xlVoidTime"), text("xlVoidDevice"), text("xlVoidReason"), text("xlVoidNote"), text("xlStock")
            ], rows: transactionRows),
            XLSXSheet(name: t("xlSheetLines"), columns: [
                dateTime("xlDateTime"), text("xlTransactionNumber"), text("xlStatus"), text("xlDevice"),
                text("xlProduct"), text("xlCategory"), amount("xlUnitPrice", context), count("xlQuantity"),
                amount("xlLineGross", context), amount("xlBundleDiscount", context), amount("xlOrderDiscount", context),
                amount("xlNetAmount", context), amount("xlVoidAmount", context), text("xlType"), text("xlBundleName")
            ], rows: lineRows),
            notesSheet([
                ("xlStatus", "xlNoteStatus"), ("xlBackdated", "xlNoteBackdated"), ("xlDevice", "xlNoteDevice"),
                ("xlGross", "xlNoteGross"), ("xlBundleDiscount", "xlNoteBundleDiscount"), ("xlOrderDiscount", "xlNoteOrderDiscount"),
                ("xlNetAmount", "xlNoteNetAmount"), ("xlVoidAmount", "xlNoteVoidAmount"), ("xlNotesRelation", "xlNoteRelation"),
                ("xlStock", "xlNoteStock"), ("xlNotesDuplicateVoid", "xlNoteDuplicateVoid"), ("xlType", "xlNoteType")
            ])
        ])
        return (fileName(label: t("xlFileTransactions"), context), workbook)
    }

    // MARK: - 商品績效

    static func products(_ input: ReportInput, context: WorkbookContext) -> ExportedWorkbook {
        let report = ReportCalculator.products(input)
        let voidedCount = input.transactions.filter { input.voidIndex.isVoided($0.id) }.count
        let productsById = Dictionary(input.products.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        // 商品彙總：有賣出的依實收，接著沒賣出的商品（數字都是 0），最後合計
        let shares = SharePercentage.split(report.products.map(\.net))
        var productRows: [XLSXRow] = report.products.enumerated().map { index, row in
            XLSXRow(cells: [
                .number(Decimal(index + 1)), .text(row.name), .text(row.categoryName), .number(row.price),
                .text(row.isDisabled ? t("xlUnavailable") : t("xlOnSale")),
                .number(Decimal(row.quantity)), .number(Decimal(row.single)), .number(Decimal(row.inBundle)), .number(Decimal(row.inCombo)),
                .number(row.gross), .number(row.bundleDiscount), .number(row.orderDiscount), .number(row.net),
                .percent(MoneyHelper.divide(Decimal(shares[index]), 100))
            ])
        }
        for unsold in report.unsold where !unsold.isBundle {
            productRows.append(XLSXRow(cells: [
                .empty, .text(unsold.name), .text(unsold.categoryName ?? ""),
                .number(productsById[unsold.id]?.price ?? 0),
                .text(unsold.isDisabled ? t("xlUnavailable") : t("xlOnSale")),
                .number(0), .number(0), .number(0), .number(0), .number(0), .number(0), .number(0), .number(0), .percent(0)
            ]))
        }
        productRows.append(XLSXRow(cells: [
            .text(t("xlTotal")), .empty, .empty, .empty, .empty,
            .integer(report.totalQuantity),
            .number(Decimal(report.products.reduce(0) { $0 + $1.single })),
            .number(Decimal(report.products.reduce(0) { $0 + $1.inBundle })),
            .number(Decimal(report.products.reduce(0) { $0 + $1.inCombo })),
            .number(MoneyHelper.sum(report.products.map(\.gross))),
            .number(MoneyHelper.sum(report.products.map(\.bundleDiscount))),
            .number(MoneyHelper.sum(report.products.map(\.orderDiscount))),
            .number(report.net),
            .percent(report.net > 0 ? 1 : 0)
        ], style: .total))

        let bundleRows: [XLSXRow] = report.bundles.map { row in
            XLSXRow(cells: [
                .text(row.name), .text(row.kind == .fixed ? t("xlTypeBundle") : t("xlTypeCombo")), .number(row.price),
                .number(Decimal(row.count)), .text(row.kind == .fixed ? t("xlUnitSet") : t("xlUnitCombo")),
                .number(row.gross), .number(row.bundleDiscount), .number(row.orderDiscount), .number(row.net),
                textOrEmpty(row.members.map { "\($0.name) \($0.quantity)" }.joinedAsList())
            ])
        }

        let categoryShares = SharePercentage.split(report.categories.map(\.net))
        var categoryRows: [XLSXRow] = report.categories.enumerated().map { index, row in
            XLSXRow(cells: [.text(row.name), .number(Decimal(row.quantity)), .number(row.net), .percent(MoneyHelper.divide(Decimal(categoryShares[index]), 100))])
        }
        categoryRows.append(XLSXRow(cells: [
            .text(t("xlTotal")), .number(Decimal(report.categories.reduce(0) { $0 + $1.quantity })),
            .number(MoneyHelper.sum(report.categories.map(\.net))), .percent(report.net > 0 ? 1 : 0)
        ], style: .total))

        let workbook = XLSXWorkbook(sheets: [
            summarySheet(context, extra: [
                (header("xlNetAmount", context), .number(report.net)),
                (t("xlSumItemsSold"), .integer(report.totalQuantity)),
                (t("xlSumProductsSold"), .integer(report.products.count)),
                (t("xlSumUnsold"), .integer(report.unsold.count)),
                (t("xlSumVoidExcluded"), .integer(voidedCount))
            ], decimals: context.currency.decimalPlaces),
            XLSXSheet(name: t("xlSheetProducts"), columns: [
                count("xlRank"), text("xlProduct"), text("xlCategory"), amount("xlPrice", context), text("xlSaleStatus"),
                count("xlQuantity"), count("xlSingle"), count("xlInBundle"), count("xlInCombo"),
                amount("xlGross", context), amount("xlBundleDiscount", context), amount("xlOrderDiscount", context),
                amount("xlNetAmount", context), percent("xlShare")
            ], rows: productRows),
            XLSXSheet(name: t("xlSheetBundles"), columns: [
                text("xlName"), text("xlType"), amount("xlBundlePrice", context), count("xlSold"), text("xlUnit"),
                amount("xlGross", context), amount("xlBundleDiscount", context), amount("xlOrderDiscount", context),
                amount("xlNetAmount", context), text("xlMembers")
            ], rows: bundleRows),
            XLSXSheet(name: t("xlSheetCategories"), columns: [
                text("xlCategory"), count("xlQuantity"), amount("xlNetAmount", context), percent("xlShare")
            ], rows: categoryRows),
            notesSheet([
                ("xlNotesExcludesVoided", "xlNoteExcludesVoidedProducts"), ("xlPrice", "xlNotePrice"),
                ("xlQuantity", "xlNoteQuantity"), ("xlGross", "xlNoteProductGross"),
                ("xlBundleDiscount", "xlNoteBundleDiscount"), ("xlOrderDiscount", "xlNoteProductOrderDiscount"),
                ("xlNetAmount", "xlNoteProductNet"), ("xlShare", "xlNoteShare"),
                ("xlNotesBundlesSheetField", "xlNoteBundleSheet")
            ])
        ])
        return (fileName(label: t("xlFileProducts"), context), workbook)
    }

    // MARK: - 銷售分析

    static func sales(_ input: ReportInput, context: WorkbookContext) -> ExportedWorkbook {
        let report = ReportCalculator.sales(input)
        let calendar = Calendar.current

        let shares = SharePercentage.split(report.payments.map(\.amount))
        var paymentRows: [XLSXRow] = report.payments.enumerated().map { index, row in
            XLSXRow(cells: [
                .text(row.method.displayName), textOrEmpty(row.name ?? ""),
                .number(Decimal(row.count)), .number(row.amount), .percent(MoneyHelper.divide(Decimal(shares[index]), 100))
            ])
        }
        paymentRows.append(XLSXRow(cells: [
            .text(t("xlTotal")), .empty, .integer(report.count), .number(report.net), .percent(report.net > 0 ? 1 : 0)
        ], style: .total))

        var dailyRows: [XLSXRow] = report.daily.map { row in
            XLSXRow(cells: [
                .dateTime(row.date), .text(weekdayName(calendar.component(.weekday, from: row.date))),
                .number(Decimal(row.count)), .number(row.cash), .number(row.ePayment), .number(row.net),
                .number(Decimal(row.voidCount)), .number(row.voidAmount)
            ])
        }
        dailyRows.append(XLSXRow(cells: [
            .text(t("xlTotal")), .empty, .integer(report.count),
            .number(MoneyHelper.sum(report.daily.map(\.cash))), .number(MoneyHelper.sum(report.daily.map(\.ePayment))),
            .number(report.net), .integer(report.voidCount), .number(report.voidAmount)
        ], style: .total))

        var monthlyRows: [XLSXRow] = report.monthly.map { row in
            XLSXRow(cells: [
                .text(String(format: "%04d/%02d", row.year, row.month)),
                .number(Decimal(row.count)), .number(row.cash), .number(row.ePayment), .number(row.net),
                .number(Decimal(row.voidCount)), .number(row.voidAmount)
            ])
        }
        monthlyRows.append(XLSXRow(cells: [
            .text(t("xlTotal")), .integer(report.count),
            .number(MoneyHelper.sum(report.monthly.map(\.cash))), .number(MoneyHelper.sum(report.monthly.map(\.ePayment))),
            .number(report.net), .integer(report.voidCount), .number(report.voidAmount)
        ], style: .total))

        var hourlyRows: [XLSXRow] = report.hourly.map { row in
            XLSXRow(cells: [.text(String(format: "%02d:00", row.hour)), .number(Decimal(row.count)), .number(row.amount)])
        }
        hourlyRows.append(XLSXRow(cells: [.text(t("xlTotal")), .integer(report.count), .number(report.net)], style: .total))

        var sheets: [XLSXSheet] = [
            summarySheet(context, extra: [
                (header("xlNetAmount", context), .number(report.net)),
                (t("xlSumTransactionCount"), .integer(report.count)),
                (t("xlSumVoidCount"), .integer(report.voidCount)),
                (header("xlVoidAmount", context), .number(report.voidAmount))
            ], decimals: context.currency.decimalPlaces),
            XLSXSheet(name: t("xlSheetPayments"), columns: [
                text("xlPayment"), text("xlQRCode"), count("xlCount"), amount("xlNetAmount", context), percent("xlShare")
            ], rows: paymentRows),
            XLSXSheet(name: t("xlSheetDaily"), columns: [
                date("xlDate"), text("xlWeekday"), count("xlCount"), amount("xlCash", context), amount("xlEPayment", context),
                amount("xlNetAmount", context), count("xlVoidCount"), amount("xlVoidAmount", context)
            ], rows: dailyRows)
        ]
        if context.range.exceedsSixtyDays(now: context.exportedAt) {
            sheets.append(XLSXSheet(name: t("xlSheetMonthly"), columns: [
                text("xlMonth"), count("xlCount"), amount("xlCash", context), amount("xlEPayment", context),
                amount("xlNetAmount", context), count("xlVoidCount"), amount("xlVoidAmount", context)
            ], rows: monthlyRows))
        }
        sheets.append(XLSXSheet(name: t("xlSheetHourly"), columns: [
            text("xlHour"), count("xlCount"), amount("xlNetAmount", context)
        ], rows: hourlyRows))
        sheets.append(notesSheet([
            ("xlNotesExcludesVoided", "xlNoteSalesExcludesVoided"), ("xlDate", "xlNoteSalesDate"),
            ("xlPayment", "xlNoteSalesPayment"), ("xlShare", "xlNoteShare"), ("xlHour", "xlNoteSalesHour")
        ]))
        return (fileName(label: t("xlFileSales"), context), XLSXWorkbook(sheets: sheets))
    }

    // MARK: - 庫存

    /// - Parameters:
    ///   - items: 場次內所有商品與各自的異動（含已下架）
    ///   - categories: 類別（查目前名稱與排序）
    ///   - voidIndex: 決定哪些作廢回流有計入庫存
    static func inventory(items: [InventoryProductItem], categories: [CategoryModel], voidIndex: TransactionVoidIndex,
                          context: WorkbookContext) -> ExportedWorkbook {
        let categoryNames = Dictionary(categories.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let categoryOrder = Dictionary(categories.map { ($0.id, $0.sortOrder) }, uniquingKeysWith: { first, _ in first })
        let interval = context.range.dateInterval(now: context.exportedAt)
        let ordered = items.sorted { lhs, rhs in
            let l = categoryOrder[lhs.product.categoryId] ?? .max, r = categoryOrder[rhs.product.categoryId] ?? .max
            if l != r { return l < r }
            return lhs.product.sortOrder != rhs.product.sortOrder ? lhs.product.sortOrder < rhs.product.sortOrder : lhs.product.name < rhs.product.name
        }

        var overviewRows: [XLSXRow] = []
        var changeEntries: [(change: InventoryChangeModel, item: InventoryProductItem, after: Int)] = []

        for item in ordered {
            let counted = item.changes.filter { InventoryLedger.isCounted($0, voidIndex: voidIndex) }
                .sorted { $0.timestamp != $1.timestamp ? $0.timestamp < $1.timestamp : $0.id.uuidString < $1.id.uuidString }
            // 由現有庫存往回推出最早一筆之前的庫存，再依序算每一筆之後的庫存
            var running = item.currentStock - counted.reduce(0) { $0 + $1.change }
            var inRange: [InventoryChangeModel] = []
            for change in counted {
                running += change.change
                if interval.containsHalfOpen(change.timestamp) {
                    inRange.append(change)
                    changeEntries.append((change, item, running))
                }
            }
            let stockIn = inRange.filter { $0.change > 0 }.reduce(0) { $0 + $1.change }
            let stockOut = inRange.filter { $0.change < 0 }.reduce(0) { $0 + $1.change }
            let status = item.isOversold ? t("xlStockOversold") : (item.isLowStock ? t("xlStockLow") : t("xlStockNormal"))
            overviewRows.append(XLSXRow(cells: [
                .text(item.product.name), .text(categoryNames[item.product.categoryId] ?? ""), .number(item.product.price),
                .text(item.product.isDisabled ? t("xlUnavailable") : t("xlOnSale")),
                .number(Decimal(item.currentStock)), .text(status),
                .number(Decimal(stockIn)), .number(Decimal(stockOut)), .number(Decimal(stockIn + stockOut))
            ]))
        }

        changeEntries.sort { lhs, rhs in
            lhs.change.timestamp != rhs.change.timestamp ? lhs.change.timestamp < rhs.change.timestamp
                : lhs.item.product.name < rhs.item.product.name
        }
        let changeRows: [XLSXRow] = changeEntries.map { entry in
            let hasTransaction = entry.change.reason == .salesOut || entry.change.reason == .voidRestock
            return XLSXRow(cells: [
                .dateTime(entry.change.timestamp),
                hasTransaction ? entry.change.transactionId.map { .text(TransactionModel.displayNumber(for: $0)) } ?? .empty : .empty,
                .text(entry.item.product.name), .text(categoryNames[entry.item.product.categoryId] ?? ""),
                .text(entry.change.reason.displayName), .number(Decimal(entry.change.change)), .number(Decimal(entry.after)),
                textOrEmpty(entry.change.bundleName ?? "")
            ])
        }

        let workbook = XLSXWorkbook(sheets: [
            XLSXSheet(name: t("xlSheetInventory"), columns: [
                text("xlProduct"), text("xlCategory"), amount("xlPrice", context), text("xlSaleStatus"),
                count("xlCurrentStock"), text("xlStockStatus"), count("xlPeriodIn"), count("xlPeriodOut"), count("xlNetChange")
            ], rows: overviewRows),
            XLSXSheet(name: t("xlSheetInventoryChanges"), columns: [
                dateTime("xlChangeDateTime"), text("xlTransactionNumber"), text("xlProduct"), text("xlCategory"),
                text("xlChangeReason"), count("xlChangeQuantity"), count("xlAfterStock"), text("xlInventoryBundle")
            ], rows: changeRows),
            notesSheet([
                ("xlChangeQuantity", "xlNoteChangeQuantity"), ("xlAfterStock", "xlNoteAfterStock"),
                ("xlTransactionNumber", "xlNoteInventoryTransaction"), ("xlNotesDuplicateVoid", "xlNoteInventoryDuplicateVoid"),
                ("xlStockStatus", "xlNoteStockStatus"), ("xlNotesPeriodInOut", "xlNotePeriodInOut")
            ])
        ])
        return (fileName(label: t("xlFileInventory"), context), workbook)
    }

    // MARK: - 共用

    private static func t(_ key: String.LocalizationValue) -> String { String.localized(key) }

    /// 金額欄表頭：名稱加幣別，例如「實收金額(TWD)」
    private static func header(_ key: String.LocalizationValue, _ context: WorkbookContext) -> String {
        "\(t(key))(\(context.currency.rawValue))"
    }

    private static func text(_ key: String.LocalizationValue) -> XLSXColumn { XLSXColumn(header: t(key), kind: .text) }
    private static func count(_ key: String.LocalizationValue) -> XLSXColumn { XLSXColumn(header: t(key), kind: .number(decimals: 0)) }
    private static func percent(_ key: String.LocalizationValue) -> XLSXColumn { XLSXColumn(header: t(key), kind: .percent) }
    private static func date(_ key: String.LocalizationValue) -> XLSXColumn { XLSXColumn(header: t(key), kind: .date) }
    private static func dateTime(_ key: String.LocalizationValue) -> XLSXColumn { XLSXColumn(header: t(key), kind: .dateTime) }
    private static func amount(_ key: String.LocalizationValue, _ context: WorkbookContext) -> XLSXColumn {
        XLSXColumn(header: header(key, context), kind: .number(decimals: context.currency.decimalPlaces))
    }

    private static func textOrEmpty(_ value: String) -> XLSXCell { value.isEmpty ? .empty : .text(value) }

    /// 一筆交易的原價合計、套餐／組合優惠、整筆折扣（讀項目快照）
    private static func amounts(of items: [SummaryItemModel]) -> (gross: Decimal, bundleDiscount: Decimal, orderDiscount: Decimal) {
        let gross = MoneyHelper.sum(items.map(\.total))
        let bundle = MoneyHelper.sum(items.map(\.bundleDiscount))
        let allocated = MoneyHelper.sum(items.map(\.allocatedDiscount))
        return (gross, bundle, MoneyHelper.subtract(allocated, bundle))
    }

    private static func weekdayName(_ weekday: Int) -> String {
        switch weekday {
        case 1: return t("xlWeekday1")
        case 2: return t("xlWeekday2")
        case 3: return t("xlWeekday3")
        case 4: return t("xlWeekday4")
        case 5: return t("xlWeekday5")
        case 6: return t("xlWeekday6")
        default: return t("xlWeekday7")
        }
    }

    /// 第一個分頁：場次、統計範圍、匯出時間、幣別，再接各檔案自己的總數
    private static func summarySheet(_ context: WorkbookContext, extra: [(String, XLSXCell)], decimals: Int) -> XLSXSheet {
        var rows: [XLSXRow] = [
            XLSXRow(cells: [.text(t("xlEvent")), .text(context.event.title)]),
            XLSXRow(cells: [.text(t("xlRange")), .text(rangeText(context.range, now: context.exportedAt))]),
            XLSXRow(cells: [.text(t("xlExportedAt")), .dateTime(context.exportedAt)]),
            XLSXRow(cells: [.text(t("xlCurrency")), .text(context.currency.rawValue)])
        ]
        rows += extra.map { XLSXRow(cells: [.text($0.0), $0.1]) }
        return XLSXSheet(name: t("xlSheetSummary"), columns: [
            XLSXColumn(header: t("xlSummaryItem"), kind: .text),
            XLSXColumn(header: t("xlSummaryValue"), kind: .number(decimals: decimals))
        ], rows: rows)
    }

    /// 最後一個分頁：欄位的意思與算法
    private static func notesSheet(_ pairs: [(field: String.LocalizationValue, meaning: String.LocalizationValue)]) -> XLSXSheet {
        XLSXSheet(name: t("xlSheetNotes"), columns: [
            XLSXColumn(header: t("xlNotesField"), kind: .text),
            XLSXColumn(header: t("xlNotesMeaning"), kind: .wrappedText)
        ], rows: pairs.map { XLSXRow(cells: [.text(t($0.field)), .text(t($0.meaning))]) })
    }

    // MARK: 範圍與檔名

    private static func rangeText(_ range: ReportTimeRange, now: Date) -> String {
        let start = DateFormatter.standardDate.string(from: range.actualStart(now: now))
        let end = DateFormatter.standardDate.string(from: range.actualEnd(now: now))
        return range.dayCount(now: now) > 1 ? "\(start) - \(end)" : start
    }

    private static let compactDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd"
        return formatter
    }()

    /// `<標籤>_<場次>_<起>_<迄>.xlsx`；單日只寫一個日期
    private static func fileName(label: String, _ context: WorkbookContext) -> String {
        let start = compactDate.string(from: context.range.actualStart(now: context.exportedAt))
        let end = compactDate.string(from: context.range.actualEnd(now: context.exportedAt))
        let dates = context.range.dayCount(now: context.exportedAt) > 1 ? "\(start)_\(end)" : start
        return XLSXWriter.sanitizedFileName("\(label)_\(context.event.title)_\(dates).xlsx")
    }
}
