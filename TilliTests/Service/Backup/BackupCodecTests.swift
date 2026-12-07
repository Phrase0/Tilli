//
//  BackupCodecTests.swift
//  TilliTests
//

import XCTest
@testable import Tilli

final class BackupCodecTests: XCTestCase {

    /// 毫秒精度的時間（備份檔的日期只保留到毫秒）
    private func ms(_ t: TimeInterval) -> Date { Date(timeIntervalSince1970: (t * 1000).rounded() / 1000) }

    private func fullSnapshot() -> BackupSnapshot {
        let eventId = UUID(), catId = UUID(), prodId = UUID(), txId = UUID(), bundleId = UUID()
        let t = ms(1_800_000_000.123)
        let item = SummaryItemModel(
            productId: prodId, name: "雞排", price: Decimal(string: "65.5")!, categoryId: catId,
            category: "炸物", quantity: 2, timestamp: t,
            allocatedDiscount: Decimal(string: "3.25")!, bundleId: bundleId, bundleName: "套餐",
            bundleDiscount: Decimal(string: "1.1")!, bundleKind: .chooseAny, bundleGroupCount: 2)
        let tx = TransactionModel(
            id: txId, eventId: eventId, eventTitle: "夜市", currency: "TWD", items: [item],
            totalAmount: Decimal(string: "127.75")!, paymentMethod: .ePayment, timestamp: t,
            occurredAt: ms(1_800_000_100.456),
            appliedDiscounts: [AppliedDiscount(discountId: UUID(), type: .percentage, value: 5, amount: Decimal(string: "6.55")!)],
            deviceName: "iPhone", paymentQRCodeId: UUID(), paymentQRCodeName: "LINE Pay")
        let bundle = BundleRecord(id: bundleId, eventId: eventId, name: "組合", price: Decimal(string: "99.9")!,
                                  kind: .chooseAny, requiredCount: 2, productIds: [prodId, prodId], isDisabled: true,
                                  sortOrder: 3, imageData: Data([4, 5, 6]), imageUpdatedAt: t, createdAt: t,
                                  deletedAt: t, deletedWithEvent: true)
        let discount = DiscountModel(type: .amount, value: Decimal(string: "10.5")!)
        let owner = Ownership(deviceId: UUID(), deviceName: "老闆的 iPhone", since: t)
        let event = EventRecord(id: eventId, title: "夜市", currency: "TWD", dateType: "single",
                                startDate: t, endDate: ms(1_800_086_400.001), createdAt: t,
                                deletedAt: ms(1_800_000_300.789),
                                discounts: [discount], owner: owner)
        let cat = CategoryRecord(id: catId, name: "炸物", eventId: eventId, isDisabled: true,
                                 sortOrder: 2, deletedAt: t, deletedWithEvent: true)
        let prod = ProductRecord(id: prodId, name: "雞排", categoryId: catId, eventId: eventId,
                                 price: Decimal(string: "65.5")!, stock: -3, sortOrder: 1, isDisabled: true,
                                 createdAt: t, imageData: Data([1, 2, 3]), deletedAt: t, deletedWithEvent: true)
        let void = TransactionVoidModel(id: UUID(), transactionId: txId, eventId: eventId, voidedAt: t,
                                        reason: .returned, note: "退貨", restocked: true, deviceName: "iPad")
        let change = InventoryChangeModel(productId: prodId, change: -2, reason: .salesOut, transactionId: txId,
                                          timestamp: t, eventId: eventId, bundleName: "組合",
                                          deviceName: "iPhone", voidId: void.id)
        let qr = QRCodeModel(name: "LINE Pay", imageData: Data([9, 8]), sortOrder: 1, createdAt: t, ownership: owner, deletedAt: t)
        let profile = UserProfileModel(id: UUID(), name: "攤主", imageData: Data([7]))
        let manifest = BackupManifest(formatVersion: BackupCodec.currentFormatVersion, appVersion: "1.0", createdAt: t, deviceName: "iPhone",
                                      scope: .event(eventId), deviceId: UUID(), accountCode: UUID())
        return BackupSnapshot(manifest: manifest, events: [event], categories: [cat], products: [prod],
                              bundles: [bundle], transactions: [tx], voids: [void], inventoryChanges: [change],
                              qrCodes: [qr], profile: profile,
                              purgedEvents: [PurgedEventRecord(id: UUID(), purgedAt: ms(1_800_000_400.321))])
    }

    func testRoundTripPreservesEverything() throws {
        let s = fullSnapshot()
        let decoded = try BackupCodec.decode(try BackupCodec.encode(s))
        XCTAssertEqual(decoded, s)
    }

    func testFullScopeRoundTrips() throws {
        let s = BackupSnapshot(manifest: BackupManifest(createdAt: ms(1_800_000_000.5)))
        XCTAssertEqual(try BackupCodec.decode(try BackupCodec.encode(s)), s)
    }

    func testUnknownFieldsAreIgnored() throws {
        let json = """
        {"futureField":1,"manifest":{"formatVersion":\(BackupCodec.currentFormatVersion),"futureField":"x"},
         "products":[{"id":"\(UUID().uuidString)","updatedAt":"2026-01-01T00:00:00.000Z","futureField":true}]}
        """
        let s = try BackupCodec.decode(Data(json.utf8))
        XCTAssertEqual(s.products.count, 1)
    }

    func testMissingOptionalFieldsUseDefaults() throws {
        let id = UUID()
        let json = """
        {"manifest":{"formatVersion":\(BackupCodec.currentFormatVersion)},
         "products":[{"id":"\(id.uuidString)","updatedAt":"2026-01-01T00:00:00.000Z"}]}
        """
        let p = try XCTUnwrap(try BackupCodec.decode(Data(json.utf8)).products.first)
        XCTAssertEqual(p.id, id)
        XCTAssertEqual(p.name, "")
        XCTAssertEqual(p.stock, 0)
        XCTAssertEqual(p.price, 0)
        XCTAssertFalse(p.deletedWithEvent)
        XCTAssertNil(p.deletedAt)
        XCTAssertNil(p.imageData)
    }

    func testMissingRequiredDatesFallBackToUpdatedAt() throws {
        let json = """
        {"manifest":{"formatVersion":\(BackupCodec.currentFormatVersion)},
         "events":[{"id":"\(UUID().uuidString)","updatedAt":"2026-01-01T00:00:00.000Z"}],
         "categories":[{"id":"\(UUID().uuidString)","updatedAt":"2026-01-01T00:00:00.000Z"}]}
        """
        let s = try BackupCodec.decode(Data(json.utf8))
        XCTAssertTrue(s.purgedEvents.isEmpty, "沒有永久刪除紀錄的檔案讀成空清單")
    }

    func testNewerFormatIsRejected() {
        let newer = BackupCodec.currentFormatVersion + 1
        let json = #"{"manifest":{"formatVersion":"# + "\(newer)" + #"},"somethingNew":[1]}"#
        XCTAssertThrowsError(try BackupCodec.decode(Data(json.utf8))) {
            XCTAssertEqual($0 as? BackupError, .newerFormat(newer))
        }
    }

    /// 上一版格式（套餐放在場次裡、照片另放 `bundleImages`）不支援：當成讀不懂，什麼都不匯入
    func testImportRejectsPreviousFormatVersion() throws {
        var old = fullSnapshot()
        old.manifest.formatVersion = BackupCodec.currentFormatVersion - 1
        let data = try BackupCodec.encode(old)
        XCTAssertThrowsError(try BackupCodec.decode(data)) {
            XCTAssertEqual($0 as? BackupError, .unreadable)
        }
        XCTAssertEqual(BackupCodec.decodeResult(data).failure, .unreadable)
    }

    func testBundleRecordCarriesImageAsBase64AtTopLevel() throws {
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: BackupCodec.encode(fullSnapshot())) as? [String: Any])
        XCTAssertNil(json["bundleImages"])
        let events = try XCTUnwrap(json["events"] as? [[String: Any]])
        XCTAssertNil(events[0]["bundles"], "套餐不放在場次裡")
        let bundles = try XCTUnwrap(json["bundles"] as? [[String: Any]])
        XCTAssertEqual(bundles.first?["imageData"] as? String, Data([4, 5, 6]).base64EncodedString())
    }

    func testGarbageIsUnreadable() throws {
        XCTAssertThrowsError(try BackupCodec.decode(Data("abc".utf8))) {
            XCTAssertEqual($0 as? BackupError, .unreadable)
        }
        let full = try BackupCodec.encode(fullSnapshot())
        XCTAssertThrowsError(try BackupCodec.decode(full.prefix(full.count / 2))) {
            XCTAssertEqual($0 as? BackupError, .unreadable)
        }
    }

    func testMillisecondsSurviveEncoding() throws {
        let t = ms(1_800_000_000.987)
        let s = BackupSnapshot(manifest: BackupManifest(createdAt: t))
        XCTAssertEqual(try BackupCodec.decode(try BackupCodec.encode(s)).manifest.createdAt, t)
    }
    /// 大檔（10,000 筆交易）編碼＋解碼要在兩秒內完成（逐一建格式化器時要十幾秒）：日期格式化器共用一個、固定格式的日期直接算
    func testLargeFileEncodesAndDecodesQuickly() throws {
        let eventId = UUID()
        let base = ms(1_800_000_000.5)
        let transactions = (0..<10_000).map { i in
            TransactionModel(eventId: eventId, eventTitle: "夜市", currency: "TWD", items: [],
                             totalAmount: 100, paymentMethod: .cash,
                             timestamp: base.addingTimeInterval(Double(i)))
        }
        let s = BackupSnapshot(manifest: BackupManifest(createdAt: base), transactions: transactions)
        let start = Date()
        let decoded = try BackupCodec.decode(try BackupCodec.encode(s))
        XCTAssertEqual(decoded.transactions.count, 10_000)
        XCTAssertEqual(decoded.transactions.last?.timestamp, base.addingTimeInterval(9_999))
        XCTAssertLessThan(Date().timeIntervalSince(start), 2.0)
    }

    func testParseDateMatchesISO8601Formatter() {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let samples = ["1970-01-01T00:00:00.000Z", "2024-02-29T23:59:59.999Z", "2027-01-15T08:00:00.123Z",
                       "1999-12-31T12:34:56.789Z", "2100-03-01T00:00:00.001Z"]
        for string in samples {
            XCTAssertEqual(BackupCodec.parseDate(string), formatter.date(from: string), string)
        }
        // 時區位移寫法交給格式化器
        XCTAssertEqual(BackupCodec.parseDate("2027-01-15T16:00:00.123+08:00"),
                       BackupCodec.parseDate("2027-01-15T08:00:00.123Z"))
        XCTAssertNil(BackupCodec.parseDate("not a date"))
        // 寫出的毫秒原樣讀回
        let t = ms(1_800_000_000.987)
        XCTAssertEqual(BackupCodec.parseDate(formatter.string(from: t)), t)
    }

    func testDecodeResultMapsErrors() throws {
        XCTAssertEqual(BackupCodec.decodeResult(Data("abc".utf8)).failure, .unreadable)
        let newer = BackupCodec.currentFormatVersion + 1
        let json = #"{"manifest":{"formatVersion":"# + "\(newer)" + #"}}"#
        XCTAssertEqual(BackupCodec.decodeResult(Data(json.utf8)).failure, .newerFormat(newer))
        let ok = BackupSnapshot(manifest: BackupManifest(createdAt: ms(1_800_000_000)))
        XCTAssertEqual(try BackupCodec.decodeResult(try BackupCodec.encode(ok)).get(), ok)
    }
}

private extension Result {
    var failure: Failure? {
        if case .failure(let error) = self { return error }
        return nil
    }
}
