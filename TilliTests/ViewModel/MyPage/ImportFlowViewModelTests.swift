//
//  ImportFlowViewModelTests.swift
//  TilliTests
//
//  匯入流程（覆蓋／合併、確認清單、還原前備份、結果摘要）。
//

import XCTest
import CoreData
@testable import Tilli

@MainActor
final class ImportFlowViewModelTests: XCTestCase {

    private var container: NSPersistentContainer!
    private var context: NSManagedObjectContext { container.viewContext }
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private var now: Date { t0.addingTimeInterval(1_000) }
    private let suiteName = "ImportFlowViewModelTests"
    private var defaults: UserDefaults!
    private var localDir: URL!

    override func setUp() {
        super.setUp()
        container = TestStore.makeInMemoryContainer()
        UserDefaults().removePersistentDomain(forName: suiteName)
        defaults = UserDefaults(suiteName: suiteName)
        DeviceName.set("我的 iPhone", defaults: defaults)
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("ImportFlowViewModelTests-\(UUID().uuidString)")
        localDir = base.appendingPathComponent("local")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: localDir.deletingLastPathComponent())
        UserDefaults().removePersistentDomain(forName: suiteName)
        defaults = nil
        container = nil
        super.tearDown()
    }

    private func t(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    private func makeViewModel(_ data: Data, sourceFileName: String? = nil) -> ImportFlowViewModel {
        let fixedNow = now
        return ImportFlowViewModel(decoded: BackupCodec.decodeResult(data), sourceFileName: sourceFileName,
                                   importer: BackupImporter(context: context),
                                   preRestoreStore: BackupStore(directory: localDir),
                                   defaults: defaults, now: { fixedNow })
    }

    // MARK: - Fixtures（直接建 CDxxxEntity）

    @discardableResult
    private func makeEvent(_ ctx: NSManagedObjectContext, title: String,
                           createdAt: Date? = nil) -> CDEventEntity {
        let e = CDEventEntity(context: ctx)
        e.id = UUID()
        e.title = title
        e.startDate = t0
        e.endDate = t(86_400)
        e.dateType = EventDateType.multi.rawValue
        e.createdAt = createdAt ?? t0
        e.currency = "TWD"
        e.discountsData = try? JSONEncoder().encode([DiscountModel]())
        return e
    }

    @discardableResult
    private func makeProduct(_ ctx: NSManagedObjectContext, event: CDEventEntity, name: String = "抹茶大福",
                             price: Decimal = 70) -> CDProductEntity {
        let c = CDCategoryEntity(context: ctx)
        c.id = UUID()
        c.name = "甜點"
        c.isDisabled = false
        c.sortOrder = 0
        c.eventId = event.id

        let p = CDProductEntity(context: ctx)
        p.id = UUID()
        p.eventId = event.id
        p.name = name
        p.price = NSDecimalNumber(decimal: price)
        p.stock = 0
        p.categoryId = c.id
        p.isDisabled = false
        p.sortOrder = 0
        p.createdAt = t0
        return p
    }

    private func transactionModel(eventId: UUID, product: CDProductEntity, quantity: Int = 1,
                                  price: Decimal = 70) -> TransactionModel {
        let item = SummaryItemModel.mock(productId: product.id, name: product.name, price: price,
                                         categoryId: product.categoryId, quantity: quantity, timestamp: t(5))
        return TransactionModel.mock(id: UUID(), eventId: eventId, eventTitle: "南港", items: [item],
                                     totalAmount: MoneyHelper.multiply(price, Decimal(quantity)), timestamp: t(5))
    }

    @discardableResult
    private func makeTransaction(_ ctx: NSManagedObjectContext, event: CDEventEntity,
                                 product: CDProductEntity) -> CDTransactionEntity {
        let tx = CDTransactionEntity.make(from: transactionModel(eventId: event.id, product: product), in: ctx)
        tx.eventId = event.id
        return tx
    }

    @discardableResult
    private func makeQRCode(_ ctx: NSManagedObjectContext, name: String) -> CDQRCodeEntity {
        let qr = CDQRCodeEntity.make(from: QRCodeModel(name: name, imageData: Data([7]), sortOrder: 0,
                                    createdAt: t0), in: ctx)
        return qr
    }

    private func export(_ scope: BackupScope = .full) throws -> BackupSnapshot {
        if context.hasChanges { try context.save() }
        return try BackupExporter(context: context).snapshot(scope: scope, qrCodeIds: [],
                                                             deviceName: "另一台", appVersion: "1.0", now: t(10))
    }

    private func fetch<T: NSManagedObject>(_ type: T.Type) throws -> [T] {
        try context.fetch(NSFetchRequest<T>(entityName: String(describing: type)))
    }

    // MARK: - 覆蓋

    func testEventFileAllowsOverwrite() async throws {
        let nangang = makeEvent(context, title: "南港")
        let product = makeProduct(context, event: nangang)
        makeTransaction(context, event: nangang, product: product)
        let other = makeEvent(context, title: "北車")
        let file = try export(.event(nangang.id))
        // 這台多一筆檔案裡沒有的交易
        makeTransaction(context, event: nangang, product: product)
        try context.save()

        let vm = makeViewModel(try BackupCodec.encode(file))
        XCTAssertEqual(vm.scope, .event(nangang.id))
        vm.requestOverwrite()
        XCTAssertEqual(vm.overwriteConfirmation, .event(title: "南港", localOnlyTransactionCount: 1))

        await vm.confirmOverwrite()

        guard case .finished = vm.step else { return XCTFail("step = \(vm.step)") }
        let transactions = try fetch(CDTransactionEntity.self)
        XCTAssertEqual(transactions.count, 1)
        XCTAssertTrue(try fetch(CDEventEntity.self).contains { $0.id == other.id })
    }

    func testFullFileOverwriteConfirmationCoversEverything() throws {
        makeEvent(context, title: "南港")
        let vm = makeViewModel(try BackupCodec.encode(try export()))
        vm.requestOverwrite()
        XCTAssertEqual(vm.overwriteConfirmation, .full(LocalOnlyCounts(eventCount: 0, transactionCount: 0)))
    }

    /// 整個 App 的檔案只能覆蓋；單一場次檔可以合併
    func testFullFileCannotMerge() async throws {
        let nangang = makeEvent(context, title: "南港")
        let full = makeViewModel(try BackupCodec.encode(try export()))
        XCTAssertFalse(full.allowsMerge)
        await full.chooseMerge()
        XCTAssertEqual(full.step, .chooseMode, "整個 App 的檔案按合併沒有作用")
        XCTAssertTrue(makeViewModel(try BackupCodec.encode(try export(.event(nangang.id)))).allowsMerge)
    }

    /// 整個 App 覆蓋的確認視窗算出這台有、檔案沒有的場次與交易
    func testFullOverwriteMessageListsLocalOnlyEventsAndTransactions() throws {
        makeEvent(context, title: "南港")
        let file = try BackupCodec.encode(try export())
        let mine = makeEvent(context, title: "這台才有")
        makeTransaction(context, event: mine, product: makeProduct(context, event: mine))
        try context.save()

        let vm = makeViewModel(file)
        vm.requestOverwrite()
        XCTAssertEqual(vm.overwriteConfirmation, .full(LocalOnlyCounts(eventCount: 1, transactionCount: 1)))
        XCTAssertEqual(vm.overwriteMessage, String.localized("importOverwriteConfirmFull") + "\n"
                       + String.localized("importOverwriteLocalOnlyFull \(1) \(1)"))
    }

    func testCommitWritesPreRestoreBackupFirst() async throws {
        makeEvent(context, title: "南港")
        let file = try BackupCodec.encode(try export())
        makeEvent(context, title: "這台才有")
        try context.save()

        let vm = makeViewModel(file)
        vm.requestOverwrite()
        await vm.confirmOverwrite()
        guard case .finished = vm.step else { return XCTFail("step = \(vm.step)") }
        let localFiles = BackupStore(directory: localDir).files(kind: .beforeRestore)
        XCTAssertEqual(localFiles.count, 1)
        // 還原前備份是寫入前的資料（含「這台才有」）
        let saved = try BackupCodec.decode(try Data(contentsOf: localFiles[0].url))
        XCTAssertTrue(saved.events.contains { $0.title == "這台才有" })
        XCTAssertFalse(try fetch(CDEventEntity.self).contains { $0.title == "這台才有" })
    }

    /// 還原前備份只寫本機；自動備份開著也一樣（ViewModel 沒有 iCloud 的寫入位置）
    func testPreRestoreBackupIsLocalOnlyEvenWhenAutoBackupOn() async throws {
        AutoBackupSettings(defaults: defaults).isEnabled = true
        makeEvent(context, title: "南港")
        let vm = makeViewModel(try BackupCodec.encode(try export()))
        vm.requestOverwrite()
        await vm.confirmOverwrite()
        guard case .finished = vm.step else { return XCTFail("step = \(vm.step)") }
        XCTAssertEqual(BackupStore(directory: localDir).files(kind: .beforeRestore).count, 1)
    }

    /// 還原前備份的檔名帶這台的裝置名稱；保留 7 份，自動備份另外算
    func testPreRestoreBackupNamesDeviceAndKeepsSeven() async throws {
        DeviceName.set("小美的 iPhone", defaults: defaults)
        let local = BackupStore(directory: localDir)
        for i in 1...7 {
            try local.write(Data([1]), kind: .beforeRestore, createdAt: t(Double(-i) * 60), deviceName: "小美的 iPhone")
            try local.write(Data([2]), kind: .auto, createdAt: t(Double(-i) * 60 + 1), deviceName: "小美的 iPhone")
        }
        makeEvent(context, title: "南港")
        let vm = makeViewModel(try BackupCodec.encode(try export()))
        vm.requestOverwrite()
        await vm.confirmOverwrite()

        let expected = BackupStore.fileName(kind: .beforeRestore, date: now, deviceName: "小美的 iPhone")
        let files = local.files(kind: .beforeRestore)
        XCTAssertEqual(files.count, 7)
        XCTAssertEqual(files.first?.fileName, expected)
        XCTAssertEqual(local.files(kind: .auto).count, 7, "自動備份另外算，不受影響")
        XCTAssertEqual(AutoBackupSettings(defaults: defaults).lastPreRestoreFileName, expected,
                       "記下還原前備份的檔名給備份頁顯示")
    }

    /// 從最舊的還原前備份還原時，新寫的還原前備份不會把它清掉
    func testPreRestorePruneKeepsTheFileBeingImported() async throws {
        DeviceName.set("小美的 iPhone", defaults: defaults)
        makeEvent(context, title: "南港")
        let data = try BackupCodec.encode(try export())
        let local = BackupStore(directory: localDir)
        var names: [String] = []
        for i in 1...7 {
            names.append(try local.write(data, kind: .beforeRestore, createdAt: t(Double(-i) * 60),
                                         deviceName: "小美的 iPhone").lastPathComponent)
        }
        let oldest = try XCTUnwrap(names.last)
        // 檔案建立時間照寫入順序；最舊的時間戳記最晚寫，改成最早建立
        try FileManager.default.setAttributes([.creationDate: Date().addingTimeInterval(-3600)],
                                              ofItemAtPath: localDir.appendingPathComponent(oldest).path)

        let vm = makeViewModel(data, sourceFileName: oldest)
        vm.requestOverwrite()
        await vm.confirmOverwrite()
        guard case .finished = vm.step else { return XCTFail("step = \(vm.step)") }

        let remaining = local.files(kind: .beforeRestore).map(\.fileName)
        XCTAssertTrue(remaining.contains(oldest), "正在匯入的檔不刪")
        XCTAssertTrue(remaining.contains(BackupStore.fileName(kind: .beforeRestore, date: now,
                                                              deviceName: "小美的 iPhone")))
        XCTAssertEqual(remaining.count, 8, "其他的照樣只留 7 份")
    }

    // MARK: - 合併

    func testMergeWritesDirectlyWithoutLists() async throws {
        let nangang = makeEvent(context, title: "南港")
        let product = makeProduct(context, event: nangang)
        var incoming = try export(.event(nangang.id))
        incoming.transactions.append(transactionModel(eventId: nangang.id, product: product))

        let vm = makeViewModel(try BackupCodec.encode(incoming))
        await vm.chooseMerge()

        guard case .finished(let summary) = vm.step else { return XCTFail("step = \(vm.step)") }
        XCTAssertEqual(summary.newTransactionCount, 1)
        XCTAssertEqual(BackupStore(directory: localDir).files(kind: .beforeRestore).count, 1, "合併前也先備份")
    }

    func testCancelWritesNothing() async throws {
        let nangang = makeEvent(context, title: "南港")
        let vm = makeViewModel(try BackupCodec.encode(try export(.event(nangang.id))))
        vm.cancel()
        await vm.chooseMerge()

        XCTAssertTrue(vm.isCancelled)
        XCTAssertEqual(vm.step, .chooseMode)
        XCTAssertEqual(BackupStore(directory: localDir).files(kind: .beforeRestore).count, 0)
    }

    func testNoticeTextForEachNotice() {
        XCTAssertEqual(ImportFlowViewModel.noticeText(.mergedIntoDeletedEvent(eventName: "南港")),
                       String.localized("importNoticeDeletedEvent \("南港")"))
    }

    // MARK: - 結果與錯誤

    func testSummaryCarriesPriceMismatches() async throws {
        let nangang = makeEvent(context, title: "南港")
        let product = makeProduct(context, event: nangang, price: 70)
        var incoming = try export(.event(nangang.id))
        incoming.transactions.append(transactionModel(eventId: nangang.id, product: product, quantity: 3, price: 60))

        let vm = makeViewModel(try BackupCodec.encode(incoming))
        await vm.chooseMerge()

        guard case .finished(let summary) = vm.step else { return XCTFail("step = \(vm.step)") }
        XCTAssertEqual(summary.newTransactionCount, 1)
        XCTAssertEqual(summary.priceMismatches.count, 1)
        XCTAssertEqual(summary.priceMismatches.first?.difference, 30)
    }

    func testUnreadableAndNewerFormatSurfaceAsFailed() throws {
        XCTAssertEqual(makeViewModel(Data("not a backup".utf8)).step, .failed(.unreadable))

        var newer = try export()
        newer.manifest.formatVersion = BackupCodec.currentFormatVersion + 1
        XCTAssertEqual(makeViewModel(try BackupCodec.encode(newer)).step,
                       .failed(.newerFormat(BackupCodec.currentFormatVersion + 1)))
    }

    /// 還沒設定收銀裝置名稱：跳出填寫，沒填不能匯入
    func testDeviceNameRequiredBeforeImport() async throws {
        let nangang = makeEvent(context, title: "南港")
        let data = try BackupCodec.encode(try export(.event(nangang.id)))
        XCTAssertFalse(makeViewModel(data).showDeviceNamePrompt)

        defaults.removeObject(forKey: DeviceName.defaultsKey)
        let vm = makeViewModel(data)
        XCTAssertTrue(vm.showDeviceNamePrompt)
        XCTAssertFalse(vm.hasDeviceName)
        await vm.chooseMerge()
        XCTAssertEqual(vm.step, .chooseMode, "沒填不能匯入")
        XCTAssertEqual(BackupStore(directory: localDir).files(kind: .beforeRestore).count, 0)

        DeviceName.set("小幫手", defaults: defaults)
        vm.deviceNameSaved()
        XCTAssertFalse(vm.showDeviceNamePrompt)
        XCTAssertTrue(vm.hasDeviceName, "填好後畫面（匯入按鈕、收銀裝置標示）跟著更新")
        await vm.chooseMerge()
        guard case .finished = vm.step else { return XCTFail("step = \(vm.step)") }
    }

    /// 整個 App 的備份只能還原到同一個 Apple ID（或這台自己匯出的）：不行時直接顯示原因，什麼都不寫
    func testFullBackupFromOtherAppleIDFailsImmediately() throws {
        var file = try export()
        let account = UUID()
        file.manifest.deviceId = UUID()
        file.manifest.accountCode = account
        defer { AccountIdentity.override = [] }
        AccountIdentity.override = [UUID()]
        let vm = makeViewModel(try BackupCodec.encode(file))
        XCTAssertEqual(vm.step, .failed(.restoreNotAllowed(.differentAccount)))

        AccountIdentity.override = [account]
        XCTAssertEqual(makeViewModel(try BackupCodec.encode(file)).step, .chooseMode)
    }

    func testQRCodeRepositoryReloadsAfterImport() async throws {
        let repository = QRCodeRepository(container: container)
        XCTAssertTrue(repository.qrCodes.isEmpty)
        makeQRCode(context, name: "LINE Pay")
        try context.save()

        NotificationCenter.default.post(name: .localDataDidChange, object: nil)
        for _ in 0..<50 where repository.qrCodes.isEmpty {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertEqual(repository.qrCodes.map(\.name), ["LINE Pay"])
    }

    // MARK: - 畫面文字（由 ViewModel 組好）

    func testOverwriteMessageListsLocalOnlyTransactionsOnlyWhenAny() throws {
        let nangang = makeEvent(context, title: "南港")
        let product = makeProduct(context, event: nangang)
        let file = try BackupCodec.encode(try export(.event(nangang.id)))

        let clean = makeViewModel(file)
        clean.requestOverwrite()
        XCTAssertEqual(clean.overwriteMessage, String.localized("importOverwriteConfirmEvent \("南港")"))

        makeTransaction(context, event: nangang, product: product)
        makeTransaction(context, event: nangang, product: product)
        try context.save()
        let withLocal = makeViewModel(file)
        withLocal.requestOverwrite()
        XCTAssertEqual(withLocal.overwriteMessage,
                       String.localized("importOverwriteConfirmEvent \("南港")") + "\n"
                       + String.localized("importOverwriteLocalOnly \(2)"))

        let full = makeViewModel(try BackupCodec.encode(try export()))
        full.requestOverwrite()
        XCTAssertEqual(full.overwriteMessage, String.localized("importOverwriteConfirmFull"))
    }

    func testPriceRowTextForUnderAndOverCharge() {
        let under = PriceMismatch(eventName: "南港", productName: "抹茶大福", soldPrice: 60, currentPrice: 70,
                                  quantity: 3, difference: 30, currency: .twd)
        XCTAssertEqual(ImportFlowViewModel.priceRowText(under),
                       String.localized("importPriceRowUnder \("南港") \("抹茶大福") \("NT$60") \(3) \("NT$70") \("NT$30")"))

        let over = PriceMismatch(eventName: "南港", productName: "抹茶大福", soldPrice: 80, currentPrice: 70,
                                 quantity: 2, difference: -20, currency: .twd)
        XCTAssertEqual(ImportFlowViewModel.priceRowText(over),
                       String.localized("importPriceRowOver \("南港") \("抹茶大福") \("NT$80") \(2) \("NT$70") \("NT$20")"))
    }

    /// 金額依場次幣別顯示（含小數位與符號），文字不寫死「元」
    func testPriceRowTextUsesEventCurrency() {
        let usd = PriceMismatch(eventName: "紐約", productName: "貝果", soldPrice: Decimal(string: "6.5")!,
                                currentPrice: 7, quantity: 3, difference: Decimal(string: "1.5")!, currency: .usd)
        let text = ImportFlowViewModel.priceRowText(usd)
        XCTAssertEqual(text,
                       String.localized("importPriceRowUnder \("紐約") \("貝果") \("$6.50") \(3) \("$7") \("$1.50")"))
        XCTAssertTrue(text.contains("$6.50"))
        XCTAssertFalse(text.contains("元"))
    }

    func testPriceRowsComeFromFinishedSummary() async throws {
        let nangang = makeEvent(context, title: "南港")
        let product = makeProduct(context, event: nangang, price: 70)
        var incoming = try export(.event(nangang.id))
        incoming.transactions.append(transactionModel(eventId: nangang.id, product: product, quantity: 3, price: 60))
        let vm = makeViewModel(try BackupCodec.encode(incoming))
        XCTAssertEqual(vm.priceRows, [])
        await vm.chooseMerge()
        XCTAssertEqual(vm.priceRows.count, 1)
        XCTAssertFalse(vm.isWorking)
    }

    func testFileInfoCountsOnlyLiveEvents() throws {
        makeEvent(context, title: "南港")
        let gone = makeEvent(context, title: "已刪")
        gone.deletedAt = t(5)
        let product = makeProduct(context, event: gone)
        makeTransaction(context, event: gone, product: product)
        let vm = makeViewModel(try BackupCodec.encode(try export()))
        XCTAssertEqual(vm.fileEventCount, 1)
        XCTAssertEqual(vm.fileTransactionCount, 1)
        XCTAssertEqual(vm.fileDeviceName, "另一台")
        XCTAssertEqual(vm.overwriteHint, String.localized("importOverwriteHintFull"))
    }

    func testFailureMessages() {
        XCTAssertEqual(ImportFlowViewModel.failureMessage(.unreadable), String.localized("importErrorUnreadable"))
        XCTAssertEqual(ImportFlowViewModel.failureMessage(.newerFormat(2)), String.localized("importErrorNewerFormat"))
        XCTAssertEqual(ImportFlowViewModel.failureMessage(.eventNotInFile),
                       String.localized("importErrorEventNotInFile"))
        XCTAssertEqual(ImportFlowViewModel.failureMessage(.writeFailed), String.localized("importErrorWriteFailed"))
        XCTAssertEqual(ImportFlowViewModel.failureMessage(.eventPurged), String.localized("importPurgedTitle"))
    }

    // MARK: - 已永久刪除的場次

    /// 單一場次檔，而這個場次在這台已永久刪除（硬刪除後只剩刪除紀錄）
    private func purgedEventFile() throws -> (Data, UUID) {
        let nangang = makeEvent(context, title: "南港")
        let product = makeProduct(context, event: nangang)
        makeTransaction(context, event: nangang, product: product)
        let file = try BackupCodec.encode(try export(.event(nangang.id)))
        let eventId = nangang.id
        try EventPurge.purge(eventId, at: t(20), in: context)
        try context.save()
        return (file, eventId)
    }

    func testPurgedEventAsksBeforeOverwriteOrMergeAndWritesNothingYet() async throws {
        let (file, _) = try purgedEventFile()

        let overwrite = makeViewModel(file)
        overwrite.requestOverwrite()
        XCTAssertTrue(overwrite.showPurgedPrompt)
        XCTAssertNil(overwrite.overwriteConfirmation, "不跳覆蓋確認，改問要不要重新匯入")

        let merge = makeViewModel(file)
        await merge.chooseMerge()
        XCTAssertTrue(merge.showPurgedPrompt)
        XCTAssertEqual(merge.step, .chooseMode)
        XCTAssertTrue(try fetch(CDEventEntity.self).isEmpty)
        XCTAssertEqual(BackupStore(directory: localDir).files(kind: .beforeRestore).count, 0)
    }

    func testReimportRebuildsThePurgedEventFromTheFile() async throws {
        let (file, eventId) = try purgedEventFile()
        let vm = makeViewModel(file)
        await vm.chooseMerge()

        await vm.confirmReimport()

        guard case .finished(let summary) = vm.step else { return XCTFail("step = \(vm.step)") }
        XCTAssertFalse(vm.showPurgedPrompt)
        XCTAssertEqual(summary.newTransactionCount, 1)
        XCTAssertEqual(try fetch(CDEventEntity.self).map(\.id), [eventId])
        XCTAssertTrue(try fetch(CDPurgedEventEntity.self).isEmpty)
    }

    func testReimportFromOverwriteRebuildsThePurgedEventFromTheFile() async throws {
        let (file, eventId) = try purgedEventFile()
        let vm = makeViewModel(file)
        vm.requestOverwrite()
        XCTAssertTrue(vm.showPurgedPrompt)

        await vm.confirmReimport()

        guard case .finished = vm.step else { return XCTFail("step = \(vm.step)") }
        XCTAssertFalse(vm.showPurgedPrompt)
        XCTAssertEqual(try fetch(CDEventEntity.self).map(\.id), [eventId])
        XCTAssertEqual(try fetch(CDTransactionEntity.self).count, 1, "只有檔案裡的資料")
        XCTAssertTrue(try fetch(CDPurgedEventEntity.self).isEmpty)
    }

    func testDecliningReimportSkipsAndAsksAgainNextTime() async throws {
        let (file, _) = try purgedEventFile()
        let vm = makeViewModel(file)
        vm.requestOverwrite()

        vm.declineReimport()

        XCTAssertFalse(vm.showPurgedPrompt)
        XCTAssertTrue(vm.isCancelled)
        XCTAssertTrue(try fetch(CDEventEntity.self).isEmpty)
        XCTAssertEqual(try fetch(CDPurgedEventEntity.self).count, 1)
        let again = makeViewModel(file)
        await again.chooseMerge()
        XCTAssertTrue(again.showPurgedPrompt, "下次匯入同一個檔案仍會再問")
    }
}
