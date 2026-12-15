//
//  ReportCalculator.swift
//  Tilli
//
//  報表所有數字的唯一計算（銷售分析、商品績效；Excel 也讀它）。純函式、不碰資料庫。
//
//  ⭐ 只算有效交易（`TransactionVoidIndex`）；作廢交易只進作廢筆數與作廢金額。
//  ⭐ 只讀交易快照（`actualRevenue`、`allocatedDiscount`、`bundleDiscount`、`bundleKind`、`bundleGroupCount`），不重算折扣。
//  ⭐ 商品、類別、收款碼顯示目前的名稱，找不到（已刪除）才用交易快照。
//

import Foundation

enum ReportCalculator {

    private static var calendar: Calendar { .current }

    // MARK: - 銷售分析

    static func sales(_ input: ReportInput) -> SalesReport {
        let valid = input.transactions.filter { !input.voidIndex.isVoided($0.id) }
        let voids = input.transactions.filter { input.voidIndex.isVoided($0.id) }

        let daily = dailyRows(valid: valid, voids: voids)
        let hourly = hourlyRows(valid)

        return SalesReport(
            net: sumAmount(valid),
            count: valid.count,
            voidCount: voids.count,
            voidAmount: sumAmount(voids),
            payments: paymentRows(valid, qrCodes: input.qrCodes),
            daily: daily,
            dailySeries: dailySeries(valid, range: input.range, now: input.now),
            monthly: monthlyRows(daily),
            hourly: hourly,
            peakHour: peak(of: hourly),
            bestDay: bestDay(of: daily)
        )
    }

    private static func sumAmount(_ transactions: [TransactionModel]) -> Decimal {
        MoneyHelper.sum(transactions.map(\.totalAmount))
    }

    // MARK: 付款方式

    private enum PayKey: Hashable {
        case id(UUID)
        case snapshot(String)
        case unrecorded
    }

    private static func payKey(_ transaction: TransactionModel) -> PayKey {
        if let id = transaction.paymentQRCodeId { return .id(id) }
        if let name = transaction.paymentQRCodeName, !name.isEmpty { return .snapshot(name) }
        return .unrecorded
    }

    private static func paymentRows(_ valid: [TransactionModel], qrCodes: [QRCodeModel]) -> [PaymentRow] {
        var rows: [PaymentRow] = []

        let cash = valid.filter { $0.paymentMethod == .cash }
        if !cash.isEmpty {
            rows.append(PaymentRow(method: .cash, qrCodeId: nil, name: nil, count: cash.count, amount: sumAmount(cash)))
        }

        let electronic = valid.filter { $0.paymentMethod == .ePayment }
        let groups = Dictionary(grouping: electronic, by: payKey)
        let qrIndex = Dictionary(qrCodes.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })

        let ordered = groups.map { key, list -> (rank: Int, row: PaymentRow) in
            let latest = list.max { $0.displayDate < $1.displayDate }
            let snapshot = latest?.paymentQRCodeName.flatMap { $0.isEmpty ? nil : $0 }
            switch key {
            case .id(let id):
                let current = qrCodes.first { $0.id == id }?.name
                let name = current ?? snapshot ?? String.localized("reportQRCodeUnrecorded")
                let rank = qrIndex[id] ?? 1_000
                return (rank, PaymentRow(method: .ePayment, qrCodeId: id, name: name, count: list.count, amount: sumAmount(list)))
            case .snapshot(let name):
                return (2_000, PaymentRow(method: .ePayment, qrCodeId: nil, name: name, count: list.count, amount: sumAmount(list)))
            case .unrecorded:
                return (3_000, PaymentRow(method: .ePayment, qrCodeId: nil, name: String.localized("reportQRCodeUnrecorded"), count: list.count, amount: sumAmount(list)))
            }
        }
        .sorted { lhs, rhs in
            lhs.rank != rhs.rank ? lhs.rank < rhs.rank : (lhs.row.name ?? "") < (rhs.row.name ?? "")
        }
        rows.append(contentsOf: ordered.map(\.row))
        return rows
    }

    // MARK: 每日、每月

    private static func dailyRows(valid: [TransactionModel], voids: [TransactionModel]) -> [DailyRow] {
        let validByDay = Dictionary(grouping: valid) { calendar.startOfDay(for: $0.displayDate) }
        let voidByDay = Dictionary(grouping: voids) { calendar.startOfDay(for: $0.displayDate) }

        return Set(validByDay.keys).union(voidByDay.keys).sorted().map { day in
            let list = validByDay[day] ?? []
            let voided = voidByDay[day] ?? []
            return DailyRow(
                date: day,
                count: list.count,
                cash: sumAmount(list.filter { $0.paymentMethod == .cash }),
                ePayment: sumAmount(list.filter { $0.paymentMethod == .ePayment }),
                net: sumAmount(list),
                voidCount: voided.count,
                voidAmount: sumAmount(voided)
            )
        }
    }

    private static func dailySeries(_ valid: [TransactionModel], range: ReportTimeRange, now: Date) -> [DayPoint] {
        let byDay = Dictionary(grouping: valid) { calendar.startOfDay(for: $0.displayDate) }
        var points: [DayPoint] = []
        var day = range.actualStart(now: now)
        let last = range.actualEnd(now: now)
        while day <= last {
            let list = byDay[day] ?? []
            points.append(DayPoint(date: day, net: sumAmount(list), count: list.count))
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return points
    }

    private static func monthlyRows(_ daily: [DailyRow]) -> [MonthlyRow] {
        let grouped = Dictionary(grouping: daily) { row -> [Int] in
            let parts = calendar.dateComponents([.year, .month], from: row.date)
            return [parts.year ?? 0, parts.month ?? 0]
        }
        return grouped.keys.sorted { $0.lexicographicallyPrecedes($1) }.map { key in
            let rows = grouped[key] ?? []
            return MonthlyRow(
                year: key[0], month: key[1],
                count: rows.reduce(0) { $0 + $1.count },
                cash: MoneyHelper.sum(rows.map(\.cash)),
                ePayment: MoneyHelper.sum(rows.map(\.ePayment)),
                net: MoneyHelper.sum(rows.map(\.net)),
                voidCount: rows.reduce(0) { $0 + $1.voidCount },
                voidAmount: MoneyHelper.sum(rows.map(\.voidAmount))
            )
        }
    }

    private static func bestDay(of daily: [DailyRow]) -> DailyRow? {
        daily.filter { $0.count > 0 }.max { lhs, rhs in
            lhs.net != rhs.net ? lhs.net < rhs.net : lhs.date > rhs.date
        }
    }

    // MARK: 時段

    private static func hourlyRows(_ valid: [TransactionModel]) -> [HourRow] {
        let grouped = Dictionary(grouping: valid) { calendar.component(.hour, from: $0.displayDate) }
        return grouped.keys.sorted().map { hour in
            let list = grouped[hour] ?? []
            return HourRow(hour: hour, count: list.count, amount: sumAmount(list))
        }
    }

    private static func peak(of hourly: [HourRow]) -> HourRow? {
        hourly.max { lhs, rhs in
            lhs.amount != rhs.amount ? lhs.amount < rhs.amount : lhs.hour > rhs.hour
        }
    }

    /// 一筆電子支付交易的收款碼名稱：目前的名稱（含已刪除的收款碼），查不到用交易記下的名稱；都沒有回傳 nil
    static func qrCodeName(for transaction: TransactionModel, qrCodes: [QRCodeModel]) -> String? {
        if let id = transaction.paymentQRCodeId, let current = qrCodes.first(where: { $0.id == id })?.name {
            return current
        }
        if let snapshot = transaction.paymentQRCodeName, !snapshot.isEmpty { return snapshot }
        return nil
    }

    // MARK: - 商品績效

    private struct ProductAccumulator {
        var snapshotName = ""
        var snapshotCategory = ""
        var categoryId = UUID()
        var lastPrice: Decimal = 0
        var quantity = 0, single = 0, inBundle = 0, inCombo = 0
        var gross: Decimal = 0, bundleDiscount: Decimal = 0, orderDiscount: Decimal = 0, net: Decimal = 0
    }

    private struct BundleAccumulator {
        var snapshotName = ""
        var kind: BundleKind = .fixed
        var count = 0
        var gross: Decimal = 0, bundleDiscount: Decimal = 0, orderDiscount: Decimal = 0, net: Decimal = 0
        var members: [UUID: (name: String, quantity: Int)] = [:]
        var memberOrder: [UUID] = []
        var lastDerivedPrice: Decimal = 0
    }

    static func products(_ input: ReportInput) -> ProductReport {
        let valid = input.transactions
            .filter { !input.voidIndex.isVoided($0.id) }
            .sorted { $0.displayDate < $1.displayDate }
        let productsById = Dictionary(input.products.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let categoriesById = Dictionary(input.categories.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        var perProduct: [UUID: ProductAccumulator] = [:]
        var perBundle: [UUID: BundleAccumulator] = [:]
        var perCategory: [UUID: (snapshot: String, quantity: Int, net: Decimal)] = [:]

        for transaction in valid {
            for item in transaction.items {
                // 每一列的金額只算一次（NSDecimalNumber 運算在上千筆時是主要成本）
                let total = item.total
                let revenue = MoneyHelper.subtract(total, item.allocatedDiscount)
                let orderDiscount = MoneyHelper.subtract(item.allocatedDiscount, item.bundleDiscount)

                var acc = perProduct[item.productId] ?? ProductAccumulator()
                acc.snapshotName = item.name
                acc.snapshotCategory = item.category
                acc.categoryId = item.categoryId
                acc.lastPrice = item.price
                acc.quantity += item.quantity
                switch item.bundleKind {
                case nil: acc.single += item.quantity
                case .fixed?: acc.inBundle += item.quantity
                case .chooseAny?: acc.inCombo += item.quantity
                }
                acc.gross = MoneyHelper.add(acc.gross, total)
                acc.bundleDiscount = MoneyHelper.add(acc.bundleDiscount, item.bundleDiscount)
                acc.orderDiscount = MoneyHelper.add(acc.orderDiscount, orderDiscount)
                acc.net = MoneyHelper.add(acc.net, revenue)
                perProduct[item.productId] = acc

                var category = perCategory[item.categoryId] ?? (snapshot: item.category, quantity: 0, net: 0)
                category.snapshot = item.category
                category.quantity += item.quantity
                category.net = MoneyHelper.add(category.net, revenue)
                perCategory[item.categoryId] = category
            }

            // 套餐／組合：同一筆交易同一個 bundleId 的列
            let bundleGroups = Dictionary(grouping: transaction.items.filter { $0.bundleId != nil }) { $0.bundleId! }
            for (bundleId, group) in bundleGroups {
                var acc = perBundle[bundleId] ?? BundleAccumulator()
                let kind = group.first?.bundleKind ?? .fixed
                acc.kind = kind
                acc.snapshotName = group.first?.bundleName ?? acc.snapshotName
                let servings = kind == .fixed ? BundleServings.fixedServings(of: group) : (BundleServings.comboGroups(of: group) ?? 0)
                acc.count += servings

                var groupGross: Decimal = 0, groupDiscount: Decimal = 0
                for item in group {
                    let total = item.total
                    let orderDiscount = MoneyHelper.subtract(item.allocatedDiscount, item.bundleDiscount)
                    groupGross = MoneyHelper.add(groupGross, total)
                    groupDiscount = MoneyHelper.add(groupDiscount, item.bundleDiscount)
                    acc.gross = MoneyHelper.add(acc.gross, total)
                    acc.bundleDiscount = MoneyHelper.add(acc.bundleDiscount, item.bundleDiscount)
                    acc.orderDiscount = MoneyHelper.add(acc.orderDiscount, orderDiscount)
                    acc.net = MoneyHelper.add(acc.net, MoneyHelper.subtract(total, item.allocatedDiscount))
                    let name = productsById[item.productId]?.name ?? item.name
                    if acc.members[item.productId] == nil { acc.memberOrder.append(item.productId) }
                    acc.members[item.productId] = (name, (acc.members[item.productId]?.quantity ?? 0) + item.quantity)
                }
                if servings > 0 {
                    acc.lastDerivedPrice = MoneyHelper.divide(MoneyHelper.subtract(groupGross, groupDiscount), Decimal(servings), roundingMode: .plain)
                }
                perBundle[bundleId] = acc
            }
        }

        // 商品
        let productRows: [ProductRow] = perProduct.map { id, acc in
            let product = productsById[id]
            return ProductRow(
                productId: id,
                name: product?.name ?? acc.snapshotName,
                categoryName: categoriesById[product?.categoryId ?? acc.categoryId]?.name ?? acc.snapshotCategory,
                price: product?.price ?? acc.lastPrice,
                isDisabled: product?.isDisabled ?? false,
                quantity: acc.quantity, single: acc.single, inBundle: acc.inBundle, inCombo: acc.inCombo,
                gross: acc.gross, bundleDiscount: acc.bundleDiscount, orderDiscount: acc.orderDiscount, net: acc.net
            )
        }
        .sorted { lhs, rhs in
            if lhs.net != rhs.net { return lhs.net > rhs.net }
            let l = productsById[lhs.productId]?.sortOrder ?? .max
            let r = productsById[rhs.productId]?.sortOrder ?? .max
            return l != r ? l < r : lhs.name < rhs.name
        }

        // 套餐與組合：場次設定的（含沒賣出的）加上賣過但已刪除的
        let configured = input.bundles.sorted { lhs, rhs in
            if lhs.kind != rhs.kind { return lhs.kind == .fixed }
            if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
            return lhs.createdAt < rhs.createdAt
        }
        let configuredIds = Set(configured.map(\.id))
        var bundleRows: [BundleRow] = configured.map { bundle in
            makeBundleRow(id: bundle.id, name: bundle.name, kind: bundle.kind, price: bundle.price, acc: perBundle[bundle.id])
        }
        for (id, acc) in perBundle where !configuredIds.contains(id) {
            bundleRows.append(makeBundleRow(id: id, name: acc.snapshotName, kind: acc.kind, price: acc.lastDerivedPrice, acc: acc))
        }
        let sold = bundleRows.filter { perBundle[$0.id] != nil }.sorted { lhs, rhs in
            lhs.net != rhs.net ? lhs.net > rhs.net : lhs.name < rhs.name
        }
        let notSold = bundleRows.filter { perBundle[$0.id] == nil }

        // 未售出：商品（類別順序、商品排序）接著沒賣出的套餐與組合
        let categoryOrder = Dictionary(input.categories.map { ($0.id, $0.sortOrder) }, uniquingKeysWith: { first, _ in first })
        let unsoldProducts = input.products.filter { perProduct[$0.id] == nil }.sorted { lhs, rhs in
            let l = categoryOrder[lhs.categoryId] ?? .max, r = categoryOrder[rhs.categoryId] ?? .max
            if l != r { return l < r }
            return lhs.sortOrder != rhs.sortOrder ? lhs.sortOrder < rhs.sortOrder : lhs.name < rhs.name
        }.map { product in
            UnsoldRow(id: product.id, name: product.name, categoryName: categoriesById[product.categoryId]?.name ?? String.localized("inventoryUncategorized"),
                      isDisabled: product.isDisabled, bundleKind: nil)
        }
        let unsoldBundles = configured.filter { perBundle[$0.id] == nil }.map {
            UnsoldRow(id: $0.id, name: $0.name, categoryName: nil, isDisabled: $0.isDisabled, bundleKind: $0.kind)
        }

        let categories: [CategoryRow] = perCategory.map { id, value in
            CategoryRow(categoryId: id, name: categoriesById[id]?.name ?? value.snapshot, quantity: value.quantity, net: value.net)
        }
        .sorted { $0.net != $1.net ? $0.net > $1.net : $0.name < $1.name }

        return ProductReport(
            net: MoneyHelper.sum(productRows.map(\.net)),
            totalQuantity: productRows.reduce(0) { $0 + $1.quantity },
            products: productRows,
            unsold: unsoldProducts + unsoldBundles,
            bundles: sold + notSold,
            categories: categories
        )
    }

    private static func makeBundleRow(id: UUID, name: String, kind: BundleKind, price: Decimal, acc: BundleAccumulator?) -> BundleRow {
        BundleRow(
            id: id, name: name, kind: kind, price: price,
            count: acc?.count ?? 0,
            gross: acc?.gross ?? 0,
            bundleDiscount: acc?.bundleDiscount ?? 0,
            orderDiscount: acc?.orderDiscount ?? 0,
            net: acc?.net ?? 0,
            members: (acc?.memberOrder ?? []).compactMap { id in acc?.members[id].map { ReportMemberCount(name: $0.name, quantity: $0.quantity) } }
        )
    }
}
