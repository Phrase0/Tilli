//
//  SampleDataSeeder.swift
//  Tilli
//
//  實機測試用的假資料（只存在 Debug 建置）。開關在 `TilliApp.seedSampleData`。
//  走真實的結帳、作廢、商品寫入流程（CartPricing → CheckoutRecorder → LedgerWriter），
//  所以快照、庫存異動、折扣攤提都和真的用 App 收銀一樣。
//
//  已經有「【範例】」開頭的場次就不再產生；要重來請刪掉那些場次（或刪 App 重裝）。
//

#if DEBUG
import Foundation
import CoreImage.CIFilterBuiltins
import UIKit
import os

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Tilli", category: "SampleDataSeeder")

@MainActor
enum SampleDataSeeder {

    static let titlePrefix = "【範例】"

    // MARK: - 入口

    static func seedIfNeeded(
        eventRepository: EventRepository,
        ledgerWriter: LedgerWriter,
        productRepository: ProductRepository,
        bundleRepository: BundleRepository,
        qrCodeRepository: QRCodeRepository
    ) async {
        guard !eventRepository.events.contains(where: { $0.title.hasPrefix(titlePrefix) }) else { return }

        var rng = SeededGenerator(seed: 20261203)
        let seeder = Seeder(events: eventRepository, ledger: ledgerWriter, products: productRepository, bundles: bundleRepository,
                            qrCodes: qrCodeRepository)

        guard let qr = seeder.makeQRCodes() else {
            logger.error("seed aborted: adding QR codes failed")
            return
        }
        let today = Calendar.current.startOfDay(for: Date())
        func day(_ offset: Int) -> Date { Calendar.current.date(byAdding: .day, value: -offset, to: today)! }

        // 單日（已結束）：重點是時段表、補記帳、作廢
        await seeder.run(.init(title: "單日・花博週末市集", type: .single, start: day(1), end: day(1),
                               transactions: 240, catalog: .twd, voidRate: 0.07, backdatedRate: 0.06), qr: qr, rng: &rng)
        // 多日 3 天（進行中，含今天）
        await seeder.run(.init(title: "多日・3 天夜市（含今天）", type: .multi, start: day(2), end: today,
                               transactions: 300, catalog: .twd, voidRate: 0.05, backdatedRate: 0.05), qr: qr, rng: &rng)
        // 多日 14 天（超過 7 天：折線圖）
        await seeder.run(.init(title: "多日・14 天商展", type: .multi, start: day(15), end: day(2),
                               transactions: 500, catalog: .twd, voidRate: 0.05, backdatedRate: 0.04), qr: qr, rng: &rng)
        // 永久 80 天（超過 60 天：每日／每月切換、每月彙總分頁、很長的表格）
        await seeder.run(.init(title: "永久・常設攤位（80 天）", type: .permanent, start: day(79), end: nil,
                               transactions: 1000, catalog: .twd, voidRate: 0.06, backdatedRate: 0.04), qr: qr, rng: &rng)
        // 永久 80 天・庫存充足：商品同上，但每個商品的庫存都夠賣，沒有缺貨、超賣、庫存不足
        await seeder.run(.init(title: "永久・常設攤位（80 天・庫存充足）", type: .permanent, start: day(79), end: nil,
                               transactions: 1000, catalog: .twdAmple, voidRate: 0.06, backdatedRate: 0.04), qr: qr, rng: &rng)
        // 美金：有小數的金額與占比
        await seeder.run(.init(title: "USD・Farmers Market", type: .single, start: day(3), end: day(3),
                               transactions: 80, catalog: .usd, voidRate: 0.06, backdatedRate: 0.05), qr: qr, rng: &rng)
        // 空場次：空狀態
        await seeder.run(.init(title: "空場次・尚無交易", type: .single, start: today, end: today,
                               transactions: 0, catalog: .twd, voidRate: 0, backdatedRate: 0), qr: qr, rng: &rng)

        // 收款碼：所有交易寫完才改名、刪除，才看得出報表依 id 合併、顯示現名
        seeder.finishQRCodes(qr)
        NotificationCenter.default.post(name: .localDataDidChange, object: nil)
    }
}

// MARK: - 規格

private struct EventSpec {
    let title: String
    let type: EventDateType
    let start: Date
    let end: Date?
    let transactions: Int
    let catalog: Catalog
    let voidRate: Double
    let backdatedRate: Double

    enum Catalog { case twd, twdAmple, usd }   // twdAmple：同 twd，但每個商品庫存都充足（不缺貨、不超賣）
}

private struct ProductSpec {
    let name: String
    let price: Decimal
    let stock: Int
    let category: String
    /// 被挑到的相對機率；0 = 不會賣出（未售出）
    let weight: Int
    /// 賣完後改價
    var repriceTo: Decimal? = nil
    /// 賣完後下架
    var disableAfterSales = false
}

private struct QRSet {
    let linePay: QRCodeModel
    let jkoPay: QRCodeModel      // 之後改名
    let easyWallet: QRCodeModel  // 之後刪除
}

// MARK: - 產生器

@MainActor
private struct Seeder {
    let events: EventRepository
    let ledger: LedgerWriter
    let products: ProductRepository
    let bundles: BundleRepository
    let qrCodes: QRCodeRepository

    private let devices = ["攤位收銀機", "老闆手機", "幫手 小美"]
    private let hourWeights: [Int: Int] = [
        0: 1, 6: 1, 7: 3, 8: 6, 9: 10, 10: 14, 11: 24, 12: 40, 13: 30, 14: 16,
        15: 14, 16: 18, 17: 28, 18: 38, 19: 30, 20: 18, 21: 8, 22: 3, 23: 1
    ]

    // MARK: 收款碼

    /// 任何一個收款碼新增失敗回傳 nil
    func makeQRCodes() -> QRSet? {
        guard let linePay = qrCodes.add(name: "LINE Pay", imageData: SampleImages.qr("LINE Pay")),
              let jkoPay = qrCodes.add(name: "街口", imageData: SampleImages.qr("街口")),
              let easyWallet = qrCodes.add(name: "悠遊付", imageData: SampleImages.qr("悠遊付")) else { return nil }
        return QRSet(linePay: linePay, jkoPay: jkoPay, easyWallet: easyWallet)
    }

    func finishQRCodes(_ qr: QRSet) {
        var renamed = qr.jkoPay
        renamed.name = "街口支付"
        _ = qrCodes.update(renamed)
        _ = qrCodes.delete(qr.easyWallet.id)
    }

    // MARK: 場次

    func run(_ spec: EventSpec, qr: QRSet, rng: inout SeededGenerator) async {
        let (categories, productSpecs) = Self.makeCatalog(spec.catalog)
        let currency = spec.catalog == .usd ? "USD" : "TWD"
        let discounts: [DiscountModel] = spec.catalog == .usd
            ? [DiscountModel(type: .percentage, value: 10), DiscountModel(type: .amount, value: 1)]
            : [DiscountModel(type: .percentage, value: 10), DiscountModel(type: .amount, value: 20)]

        let eventId = UUID()
        let categoryModels = categories.enumerated().map { index, name in
            CategoryModel(name: name, sortOrder: index, eventId: eventId)
        }
        let eventModel = EventModel(
            id: eventId,
            title: SampleDataSeeder.titlePrefix + spec.title,
            startDate: spec.start,
            endDate: spec.end,
            dateType: spec.type,
            createdAt: spec.start,
            currency: currency,
            discounts: discounts
        )
        _ = events.addEvent(eventModel, categories: categoryModels)

        // 商品（初始庫存記成進貨入庫，和 App 新增商品一樣）
        var productModels: [ProductModel] = []
        for item in productSpecs {
            guard let category = categoryModels.first(where: { $0.name == item.category }) else { continue }
            let model = ProductModel(eventId: eventId, name: item.name, price: item.price, stock: item.stock,
                                     categoryId: category.id, imageData: SampleImages.product(item.name), isDisabled: false)
            let initial = item.stock > 0
                ? InventoryChangeModel(productId: model.id, change: item.stock, reason: .purchase,
                                       timestamp: spec.start)
                : nil
            _ = products.addProduct(to: category.id, productModel: model, initialChange: initial)
            productModels.append(model)
        }
        let byName = Dictionary(uniqueKeysWithValues: productModels.map { ($0.name, $0) })

        let bundles = Self.makeBundles(spec.catalog, byName: byName).map { bundle -> BundleModel in
            var copy = bundle
            copy.imageData = SampleImages.product(bundle.name)
            return copy
        }
        _ = self.bundles.save(bundles, forEventId: eventId)

        guard spec.transactions > 0 else { return }

        var stock = Dictionary(uniqueKeysWithValues: productModels.map { ($0.id, $0.stock) })
        let productsById = Dictionary(uniqueKeysWithValues: productModels.map { ($0.id, $0) })
        let bundlesById = Dictionary(uniqueKeysWithValues: bundles.map { ($0.id, $0) })
        let categoryNames = Dictionary(uniqueKeysWithValues: categoryModels.map { ($0.id, $0.name) })
        let weights = productSpecs.compactMap { spec -> (ProductModel, Int)? in
            byName[spec.name].map { ($0, spec.weight) }
        }.filter { $0.1 > 0 }
        guard !weights.isEmpty else {
            logger.error("seed skipped transactions for \(spec.title, privacy: .public): no sellable products")
            return
        }
        let fixedBundles = bundles.filter { $0.kind == .fixed }
        let combos = bundles.filter { $0.kind == .chooseAny }

        let calendar = Calendar.current
        let now = Date()
        let lastDay = min(spec.end ?? now, now)
        let days = dayList(from: spec.start, to: lastDay)
        let perDay = dayAllocation(total: spec.transactions, days: days, rng: &rng)

        var written = 0
        for (dayIndex, day) in days.enumerated() {
            for sequence in 0..<perDay[dayIndex] {
                var occurred = randomTime(on: day, rng: &rng)
                // 邊界：每個場次挑一天，各放一筆 23:59:50 與隔天 00:00:05（左閉右開的範圍邊界）
                if sequence == 0, dayIndex == days.count / 2 {
                    occurred = calendar.date(bySettingHour: 23, minute: 59, second: 50, of: day)!
                } else if sequence == 1, dayIndex == days.count / 2 + 1 {
                    occurred = calendar.date(bySettingHour: 0, minute: 0, second: 5, of: day)!
                }
                if occurred > now { continue }

                let cart = makeCart(weights: weights, fixedBundles: fixedBundles, combos: combos,
                                    productsById: productsById, rng: &rng)
                let chosenDiscounts = chooseDiscounts(discounts, rng: &rng)
                let pricing = CartPricing.price(cart: cart, products: productsById, bundles: bundlesById,
                                                categories: categoryModels, selectedDiscounts: chosenDiscounts,
                                                currency: eventModel.currencyValue)
                guard !pricing.bundleRows.isEmpty || !pricing.productRows.isEmpty else { continue }
                let built = pricing.summaryItems(categoryName: { categoryNames[$0] ?? "" }, timestamp: occurred)

                let isBackdated = Double.random(in: 0..<1, using: &rng) < spec.backdatedRate
                let recordedAt = isBackdated
                    ? min(occurred.addingTimeInterval(Double(Int.random(in: 3_600...200_000, using: &rng))), now)
                    : occurred
                let (method, qrCode) = choosePayment(qr: qr, rng: &rng)
                let record = CheckoutRecorder.makeRecord(
                    event: eventModel, items: built.items, bundleDeductions: built.bundleDeductions,
                    appliedDiscounts: pricing.discounts, totalAmount: pricing.total,
                    paymentMethod: method, occurredAt: isBackdated ? occurred : nil,
                    paymentQRCode: qrCode, now: recordedAt
                )
                let updates = CheckoutRecorder.stockUpdates(for: built.items, currentStock: stock)
                let device = devices[Int.random(in: 0..<devices.count, using: &rng)]
                guard ledger.recordCheckout(record, stockUpdates: updates, deviceName: device) else { continue }
                stock.merge(updates) { _, new in new }

                if Double.random(in: 0..<1, using: &rng) < spec.voidRate {
                    voidTransaction(record, occurred: occurred, now: now, stock: &stock, rng: &rng)
                }

                written += 1
                if written % 40 == 0 { await Task.yield() }
            }
        }

        adjustStock(spec: spec, eventId: eventId, rng: &rng)
        applyAfterSales(productSpecs, eventId: eventId)
    }

    // MARK: 購物車、折扣、付款

    private func makeCart(
        weights: [(ProductModel, Int)], fixedBundles: [BundleModel], combos: [BundleModel],
        productsById: [UUID: ProductModel], rng: inout SeededGenerator
    ) -> Cart {
        var cart = Cart()
        let lineCount = Int.random(in: 1...3, using: &rng)
        for _ in 0..<lineCount {
            let product = pick(weights, rng: &rng)
            let quantity = Int.random(in: 0..<10, using: &rng) == 0 ? 3 : Int.random(in: 1...2, using: &rng)
            cart.productQuantities[product.id, default: 0] += quantity
        }
        if !fixedBundles.isEmpty, Int.random(in: 0..<100, using: &rng) < 30 {
            let bundle = fixedBundles[Int.random(in: 0..<fixedBundles.count, using: &rng)]
            cart.bundleLines[bundle.id] = BundleCartLine(
                quantity: Int.random(in: 1...2, using: &rng), nameAtAdd: bundle.name,
                priceAtAdd: bundle.price, productIdsAtAdd: bundle.productIds
            )
        }
        // 讓組合成立：把候選商品湊滿一組以上
        if !combos.isEmpty, Int.random(in: 0..<100, using: &rng) < 28 {
            let combo = combos[Int.random(in: 0..<combos.count, using: &rng)]
            let groups = Int.random(in: 0..<4, using: &rng) == 0 ? 2 : 1
            for _ in 0..<(combo.requiredCount * groups) {
                let id = combo.productIds[Int.random(in: 0..<combo.productIds.count, using: &rng)]
                cart.productQuantities[id, default: 0] += 1
            }
        }
        return cart
    }

    private func chooseDiscounts(_ all: [DiscountModel], rng: inout SeededGenerator) -> [DiscountModel] {
        let roll = Int.random(in: 0..<100, using: &rng)
        switch roll {
        case 0..<68: return []
        case 68..<84: return all.filter { $0.type == .percentage }
        case 84..<95: return all.filter { $0.type == .amount }
        default: return all
        }
    }

    private func choosePayment(qr: QRSet, rng: inout SeededGenerator) -> (PaymentMethod, QRCodeModel?) {
        let roll = Int.random(in: 0..<100, using: &rng)
        switch roll {
        case 0..<55: return (.cash, nil)
        case 55..<75: return (.ePayment, qr.linePay)
        case 75..<87: return (.ePayment, qr.jkoPay)
        case 87..<95: return (.ePayment, qr.easyWallet)
        default: return (.ePayment, nil)   // 沒有收款碼資料的電子支付（報表列「未記錄」）
        }
    }

    // MARK: 作廢

    private func voidTransaction(
        _ record: CheckoutRecorder.Record, occurred: Date, now: Date,
        stock: inout [UUID: Int], rng: inout SeededGenerator
    ) {
        let reasons = VoidReason.allCases
        let lateVoid = Int.random(in: 0..<10, using: &rng) == 0   // 隔天才作廢：不算進作廢當天
        let voidedAt = min(occurred.addingTimeInterval(lateVoid ? 100_000 : Double(Int.random(in: 120...3_000, using: &rng))), now)
        let restock = Bool.random(using: &rng)
        let result = VoidRecorder.makeRecord(
            transaction: record.transaction, salesChanges: record.inventoryChanges,
            voidIndex: TransactionVoidIndex(voids: []),
            reason: reasons[Int.random(in: 0..<reasons.count, using: &rng)],
            note: Int.random(in: 0..<3, using: &rng) == 0 ? "客人說「點錯了」, 退 & 重打" : "",
            restock: restock, now: voidedAt
        )
        guard case .success(let voidRecord) = result else { return }
        let updates = VoidRecorder.stockUpdates(for: voidRecord.inventoryChanges, currentStock: stock)
        let device = devices[Int.random(in: 0..<devices.count, using: &rng)]
        if ledger.recordVoid(voidRecord, stockUpdates: updates, deviceName: device) {
            stock.merge(updates) { _, new in new }
        }
    }

    // MARK: 賣完之後：手動調整庫存、改價、下架

    private func adjustStock(spec: EventSpec, eventId: UUID, rng: inout SeededGenerator) {
        let reasons: [(InventoryChangeReason, Int)] = [
            (.damaged, -3), (.expired, -5), (.internalUse, -2), (.inventoryLoss, -1),
            (.purchase, 40), (.returnIn, 1)
        ]
        let current = products.fetchProducts(forEventId: eventId)
        for (index, entry) in reasons.enumerated() where index < current.count {
            var model = current[index * 2 % current.count]
            model.stock += entry.1
            let change = InventoryChangeModel(
                productId: model.id, change: entry.1, reason: entry.0,
                timestamp: min(spec.end ?? Date(), Date())
            )
            products.updateProduct(model.id, productModel: model, stockChange: change)
        }
    }

    private func applyAfterSales(_ specs: [ProductSpec], eventId: UUID) {
        let current = products.fetchProducts(forEventId: eventId)
        for spec in specs {
            guard let product = current.first(where: { $0.name == spec.name }) else { continue }
            if let newPrice = spec.repriceTo {
                var copy = product
                copy.price = newPrice
                products.updateProduct(product.id, productModel: copy)
            }
            if spec.disableAfterSales { _ = products.disableProduct(product.id) }
        }
    }

    // MARK: 時間

    private func dayList(from start: Date, to end: Date) -> [Date] {
        let calendar = Calendar.current
        var days: [Date] = []
        var cursor = calendar.startOfDay(for: start)
        let last = calendar.startOfDay(for: end)
        while cursor <= last {
            days.append(cursor)
            cursor = calendar.date(byAdding: .day, value: 1, to: cursor)!
        }
        return days
    }

    /// 每天的交易數：假日多、平日少，加一點隨機，合計接近 total
    private func dayAllocation(total: Int, days: [Date], rng: inout SeededGenerator) -> [Int] {
        let calendar = Calendar.current
        let raw = days.map { day -> Double in
            let weekday = calendar.component(.weekday, from: day)
            let base = (weekday == 1 || weekday == 7) ? 2.0 : 1.0
            return base * Double.random(in: 0.5...1.5, using: &rng)
        }
        let sum = raw.reduce(0, +)
        return raw.map { max(1, Int((Double(total) * $0 / sum).rounded())) }
    }

    private func randomTime(on day: Date, rng: inout SeededGenerator) -> Date {
        let total = hourWeights.values.reduce(0, +)
        var roll = Int.random(in: 0..<total, using: &rng)
        var hour = 12
        for (key, weight) in hourWeights.sorted(by: { $0.key < $1.key }) {
            roll -= weight
            if roll < 0 { hour = key; break }
        }
        return Calendar.current.date(bySettingHour: hour, minute: Int.random(in: 0..<60, using: &rng),
                                     second: Int.random(in: 0..<60, using: &rng), of: day)!
    }

    private func pick(_ weights: [(ProductModel, Int)], rng: inout SeededGenerator) -> ProductModel {
        var roll = Int.random(in: 0..<weights.reduce(0) { $0 + $1.1 }, using: &rng)
        for (product, weight) in weights {
            roll -= weight
            if roll < 0 { return product }
        }
        return weights[0].0
    }

    // MARK: 商品與套餐目錄

    static func makeCatalog(_ catalog: EventSpec.Catalog) -> (categories: [String], products: [ProductSpec]) {
        switch catalog {
        case .twdAmple:
            let base = makeCatalog(.twd)
            // 80 天 1000 筆最多賣不到 1000 件單品，3000 一定夠
            return (base.categories, base.products.map {
                ProductSpec(name: $0.name, price: $0.price, stock: max($0.stock, 3000), category: $0.category,
                            weight: $0.weight, repriceTo: $0.repriceTo, disableAfterSales: $0.disableAfterSales)
            })
        case .twd:
            return (["飲品", "甜點", "鹹食", "周邊"], [
                ProductSpec(name: "珍珠奶茶 (大杯)", price: 65, stock: 400, category: "飲品", weight: 10),
                ProductSpec(name: "檸檬/柚子 氣泡水", price: 55, stock: 400, category: "飲品", weight: 6),
                ProductSpec(name: "古早味紅茶 <冰>", price: 25, stock: 400, category: "飲品", weight: 8),
                ProductSpec(name: "現打柳橙汁 & 蜂蜜", price: 80, stock: 70, category: "飲品", weight: 6),     // 會超賣
                ProductSpec(name: "草莓大福", price: 55, stock: 600, category: "甜點", weight: 10),
                ProductSpec(name: "芋泥麻糬", price: 45, stock: 500, category: "甜點", weight: 8),
                ProductSpec(name: "限量鮮果塔", price: 120, stock: 60, category: "甜點", weight: 4),            // 會超賣
                ProductSpec(name: "巧克力布朗尼", price: 70, stock: 400, category: "甜點", weight: 6),
                ProductSpec(name: "抹茶生乳捲", price: 95, stock: 300, category: "甜點", weight: 4, disableAfterSales: true),
                ProductSpec(name: "季節限定柿子塔", price: 130, stock: 80, category: "甜點", weight: 0),       // 未售出
                ProductSpec(name: "蔥油餅加蛋", price: 40, stock: 500, category: "鹹食", weight: 8),
                ProductSpec(name: "鹽酥雞 (大份)", price: 85, stock: 300, category: "鹹食", weight: 8),
                ProductSpec(name: "滷味拼盤", price: 100, stock: 300, category: "鹹食", weight: 6),
                ProductSpec(name: "御飯糰", price: 50, stock: 300, category: "鹹食", weight: 6),
                ProductSpec(name: "臭豆腐", price: 75, stock: 200, category: "鹹食", weight: 4, repriceTo: 80), // 賣完後改價
                ProductSpec(name: "帆布袋", price: 250, stock: 40, category: "周邊", weight: 1),
                ProductSpec(name: "貼紙組", price: 30, stock: 200, category: "周邊", weight: 2),
                ProductSpec(name: "手作蠟燭", price: 180, stock: 2, category: "周邊", weight: 0),               // 庫存不足、未售出
                ProductSpec(name: "手工現烤季節限定水果塔 (六吋・附保冷袋)", price: 450, stock: 15, category: "周邊", weight: 1)
            ])
        case .usd:
            return (["Coffee", "Bakery"], [
                ProductSpec(name: "Latte", price: Decimal(string: "4.50")!, stock: 200, category: "Coffee", weight: 10),
                ProductSpec(name: "Cold Brew", price: Decimal(string: "5.25")!, stock: 200, category: "Coffee", weight: 6),
                ProductSpec(name: "Espresso", price: Decimal(string: "3.00")!, stock: 200, category: "Coffee", weight: 4),
                ProductSpec(name: "Cookie", price: Decimal(string: "2.75")!, stock: 200, category: "Bakery", weight: 8),
                ProductSpec(name: "Brownie", price: Decimal(string: "3.50")!, stock: 200, category: "Bakery", weight: 6),
                ProductSpec(name: "Banana Bread", price: Decimal(string: "4.25")!, stock: 200, category: "Bakery", weight: 0)
            ])
        }
    }

    static func makeBundles(_ catalog: EventSpec.Catalog, byName: [String: ProductModel]) -> [BundleModel] {
        func ids(_ names: [String]) -> [UUID] { names.compactMap { byName[$0]?.id } }
        switch catalog {
        case .twd, .twdAmple:
            return [
                BundleModel(name: "午餐套餐", price: 55, mode: .fixed, productIds: ids(["蔥油餅加蛋", "古早味紅茶 <冰>"]), sortOrder: 0),
                BundleModel(name: "雙人分享組", price: 160, mode: .fixed,
                            productIds: ids(["草莓大福", "草莓大福", "珍珠奶茶 (大杯)", "珍珠奶茶 (大杯)"]), sortOrder: 1),
                BundleModel(name: "下午茶套餐", price: 129, mode: .fixed, productIds: ids(["巧克力布朗尼", "現打柳橙汁 & 蜂蜜"]), sortOrder: 2),
                BundleModel(name: "柿子塔套餐", price: 140, mode: .fixed, productIds: ids(["季節限定柿子塔", "古早味紅茶 <冰>"]), sortOrder: 3), // 未售出
                BundleModel(name: "甜點任選 3 件", price: 135, mode: .chooseAny(count: 3),
                            productIds: ids(["草莓大福", "芋泥麻糬", "巧克力布朗尼", "抹茶生乳捲"]), sortOrder: 4),
                BundleModel(name: "鹹食任選 2 件", price: 150, mode: .chooseAny(count: 2),
                            productIds: ids(["鹽酥雞 (大份)", "滷味拼盤", "臭豆腐"]), sortOrder: 5)
            ]
        case .usd:
            return [
                BundleModel(name: "Coffee + Cookie", price: Decimal(string: "6.50")!, mode: .fixed, productIds: ids(["Latte", "Cookie"]), sortOrder: 0),
                BundleModel(name: "Any 2 Bakery", price: Decimal(string: "5.00")!, mode: .chooseAny(count: 2),
                            productIds: ids(["Cookie", "Brownie", "Banana Bread"]), sortOrder: 1)
            ]
        }
    }
}

// MARK: - 範例圖片（測有圖片時的速度；一律走 ImageProcessor，規格和真的選圖後一樣）

private enum SampleImages {

    /// 商品縮圖：依名稱決定色相的漸層＋幾個圓＋第一個字，JPEG
    static func product(_ name: String) -> Data? {
        let seed = name.unicodeScalars.reduce(UInt32(7)) { $0 &* 31 &+ $1.value }
        let hue = CGFloat(seed % 360) / 360
        let size = CGSize(width: 800, height: 800)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let colors = [UIColor(hue: hue, saturation: 0.55, brightness: 0.95, alpha: 1).cgColor,
                          UIColor(hue: (hue + 0.12).truncatingRemainder(dividingBy: 1), saturation: 0.7, brightness: 0.7, alpha: 1).cgColor]
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 1]) {
                context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            }
            for index in 0..<12 {
                let step = CGFloat((seed >> UInt32(index % 16)) % 100) / 100
                let diameter = 80 + step * 220
                UIColor.white.withAlphaComponent(0.12).setFill()
                context.cgContext.fillEllipse(in: CGRect(x: step * 700, y: CGFloat(index) * 60, width: diameter, height: diameter))
            }
            let text = String(name.prefix(1)) as NSString
            let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 420), .foregroundColor: UIColor.white]
            let textSize = text.size(withAttributes: attributes)
            text.draw(at: CGPoint(x: (size.width - textSize.width) / 2, y: (size.height - textSize.height) / 2), withAttributes: attributes)
        }
        return ImageProcessor.processForLocal(image, type: .thumbnail)
    }

    /// 收款碼：用內容是名稱的真 QR Code，PNG
    static func qr(_ name: String) -> Data? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(name.utf8)
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)),
              let cgImage = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return ImageProcessor.processForLocal(UIImage(cgImage: cgImage), type: .qrCode)
    }
}

// MARK: - 固定種子的亂數（每次產生的資料一樣，方便比對）

private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
        z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
        return z ^ (z >> 31)
    }
}
#endif
