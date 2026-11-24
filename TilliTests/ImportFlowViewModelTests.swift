//
//  ImportFlowViewModelTests.swift
//  TilliTests
//
//  匯入流程（覆蓋／合併、確認清單、還原前備份、結果摘要）。
//  測試名稱的編號對應 spec §12.1。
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
    private var iCloudDir: URL!

    override func setUp() {
        super.setUp()
        container = TestStore.makeInMemoryContainer()
        UserDefaults().removePersistentDomain(forName: suiteName)
        defaults = UserDefaults(suiteName: suiteName)
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("ImportFlowViewModelTests-\(UUID().uuidString)")
        localDir = base.appendingPathComponent("local")
        iCloudDir = base.appendingPathComponent("icloud")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: localDir.deletingLastPathComponent())
        UserDefaults().removePersistentDomain(forName: suiteName)
        defaults = nil
        container = nil
        super.tearDown()
    }

    private func t(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    private var stores: BackupStores {
        let local = BackupStore(directory: localDir)
        let iCloud = BackupStore(directory: iCloudDir)
        return BackupStores(local: local, iCloud: { iCloud })
    }

    private func makeViewModel(_ data: Data, sourceFileName: String? = nil) -> ImportFlowViewModel {
        let fixedNow = now
        return ImportFlowViewModel(decoded: BackupCodec.decodeResult(data), sourceFileName: sourceFileName,
                                   context: context, backupStores: stores,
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
        e.bundlesData = try? JSONEncoder().encode([BundleModel]())
        e.discountsData = try? JSONEncoder().encode([DiscountModel]())
        e.updatedAt = t0
        return e
    }

    @discardableResult
    private func makeProduct(_ ctx: NSManagedObjectContext, event: CDEventEntity, name: String = "抹茶大福",
                             price: Decimal = 70) -> CDProductEntity {
        let c = CDCategoryEntity(context: ctx)
        c.id = UUID()
        c.name = "甜點"
        c.createdAt = t0
        c.isDisabled = false
        c.sortOrder = 0
        c.event = event
        c.eventId = event.id
        c.updatedAt = t0

        let p = CDProductEntity(context: ctx)
        p.id = UUID()
        p.eventId = event.id
        p.name = name
        p.price = NSDecimalNumber(decimal: price)
        p.stock = 0
        p.categoryId = c.id
        p.category = c
        p.isDisabled = false
        p.sortOrder = 0
        p.createdAt = t0
        p.updatedAt = t0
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
        let tx = CDTransactionEntity(context: ctx)
        tx.update(from: transactionModel(eventId: event.id, product: product), context: ctx)
        tx.event = event
        tx.updatedAt = t(5)
        return tx
    }

    @discardableResult
    private func makeQRCode(_ ctx: NSManagedObjectContext, name: String) -> CDQRCodeEntity {
        let qr = CDQRCodeEntity(context: ctx)
        qr.update(from: QRCodeModel(name: name, imageData: Data([7]), sortOrder: 0,
                                    createdAt: t0, updatedAt: t0), context: ctx)
        qr.updatedAt = t0
        return qr
    }

    private func export(_ scope: BackupScope = .full) throws -> BackupSnapshot {
        if context.hasChanges { try context.save() }
        return try BackupExporter.snapshot(scope: scope, qrCodeIds: [], context: context,
                                           deviceName: "另一台", appVersion: "1.0", now: t(10))
    }

    private func fetch<T: NSManagedObject>(_ type: T.Type) throws -> [T] {
        try context.fetch(NSFetchRequest<T>(entityName: String(describing: type)))
    }

    /// B 有「南港」（大福，沒交易）、「北車」；A 刪了大福、北車與收款碼
    private func makeDeletionScenario() throws -> (data: Data, productId: UUID) {
        let nangang = makeEvent(context, title: "南港")
        let product = makeProduct(context, event: nangang)
        // 清單依這台的場次順序（createdAt）
        makeEvent(context, title: "北車", createdAt: t(1))
        makeQRCode(context, name: "LINE Pay")
        var incoming = try export()
        let later = t(100)
        for i in incoming.products.indices {
            incoming.products[i].deletedAt = later
            incoming.products[i].updatedAt = later
        }
        for i in incoming.events.indices where incoming.events[i].title == "北車" {
            incoming.events[i].deletedAt = later
            incoming.events[i].updatedAt = later
        }
        for i in incoming.qrCodes.indices {
            incoming.qrCodes[i].deletedAt = later
            incoming.qrCodes[i].updatedAt = later
        }
        return (try BackupCodec.encode(incoming), product.id)
    }

    // MARK: - 覆蓋

    func testEventFileAllowsOverwrite_77() async throws {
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
        XCTAssertEqual(vm.overwriteConfirmation, .full)
    }

    func testCommitWritesPreRestoreBackupFirst_75() async throws {
        makeEvent(context, title: "南港")
        let file = try BackupCodec.encode(try export())
        makeEvent(context, title: "這台才有")
        try context.save()

        // 自動備份開關關閉：只寫本機
        let vm = makeViewModel(file)
        vm.requestOverwrite()
        await vm.confirmOverwrite()
        guard case .finished = vm.step else { return XCTFail("step = \(vm.step)") }
        let localFiles = BackupStore(directory: localDir).files(kind: .beforeRestore)
        XCTAssertEqual(localFiles.count, 1)
        XCTAssertEqual(BackupStore(directory: iCloudDir).files(kind: .beforeRestore).count, 0)
        // 還原前備份是寫入前的資料（含「這台才有」）
        let saved = try BackupCodec.decode(try Data(contentsOf: localFiles[0].url))
        XCTAssertTrue(saved.events.contains { $0.title == "這台才有" })
        XCTAssertFalse(try fetch(CDEventEntity.self).contains { $0.title == "這台才有" })
    }

    func testCommitWritesPreRestoreBackupToICloudWhenAutoBackupOn_75() async throws {
        AutoBackupSetting.setEnabled(true, defaults: defaults)
        makeEvent(context, title: "南港")
        let vm = makeViewModel(try BackupCodec.encode(try export()))
        vm.requestOverwrite()
        await vm.confirmOverwrite()
        XCTAssertEqual(BackupStore(directory: localDir).files(kind: .beforeRestore).count, 1)
        XCTAssertEqual(BackupStore(directory: iCloudDir).files(kind: .beforeRestore).count, 1)
    }

    /// R17：還原前備份的檔名帶這台的裝置名稱；寫 iCloud 時只刪這台超過 7 份的舊檔
    func testPreRestoreBackupNamesDeviceAndPrunesOnlyThisDeviceInICloud() async throws {
        AutoBackupSetting.setEnabled(true, defaults: defaults)
        DeviceName.set("小美的 iPhone", defaults: defaults)
        let iCloud = BackupStore(directory: iCloudDir)
        for i in 1...7 {
            try iCloud.write(Data([1]), kind: .beforeRestore, createdAt: t(Double(-i) * 60), deviceName: "老闆的 iPad")
            try iCloud.write(Data([2]), kind: .beforeRestore, createdAt: t(Double(-i) * 60 + 1),
                             deviceName: "小美的 iPhone")
            try iCloud.write(Data([3]), kind: .auto, createdAt: t(Double(-i) * 60 + 2), deviceName: "小美的 iPhone")
        }
        makeEvent(context, title: "南港")
        let vm = makeViewModel(try BackupCodec.encode(try export()))
        vm.requestOverwrite()
        await vm.confirmOverwrite()

        XCTAssertEqual(BackupStore(directory: localDir).files(kind: .beforeRestore).first?.deviceName, "小美的 iPhone")
        let cloud = iCloud.files(kind: .beforeRestore)
        XCTAssertEqual(cloud.filter { $0.deviceName == "小美的 iPhone" }.count, 7)
        XCTAssertEqual(cloud.first { $0.deviceName == "小美的 iPhone" }?.fileName,
                       BackupStore.fileName(kind: .beforeRestore, date: now, deviceName: "小美的 iPhone"))
        XCTAssertEqual(cloud.filter { $0.deviceName == "老闆的 iPad" }.count, 7, "另一台的備份不動")
        XCTAssertEqual(iCloud.files(kind: .auto).count, 7, "自動備份另外算，不受影響")
        XCTAssertEqual(defaults.string(forKey: AutoBackupScheduler.lastPreRestoreFileNameKey),
                       BackupStore.fileName(kind: .beforeRestore, date: now, deviceName: "小美的 iPhone"),
                       "記下本機還原前備份的檔名給備份頁顯示")
    }

    /// 82c：從最舊的還原前備份還原時，新寫的還原前備份不會把它清掉
    func testPreRestorePruneKeepsTheFileBeingImported_82c() async throws {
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

    // MARK: - 合併：確認清單

    func testDeletionGroupsByEventWithQRCodesLast() async throws {
        let scenario = try makeDeletionScenario()
        let vm = makeViewModel(scenario.data)
        await vm.chooseMerge()

        XCTAssertEqual(vm.step, .confirmDeletions)
        XCTAssertEqual(vm.deletionGroups.map(\.eventName), ["南港", "北車", nil])
        XCTAssertEqual(vm.deletionGroups.last?.items.count, 1)
        if case .qrCode = vm.deletionGroups.last?.items.first?.ref {} else { XCTFail("收款碼要放最後一組") }
        // 初值：BackupMerger.defaultDecision
        XCTAssertTrue(vm.selectedDeletions.contains(.product(scenario.productId)))
        XCTAssertEqual(vm.selectedDeletions.count, 3)
    }

    func testCancelWritesNothing_71d() async throws {
        let scenario = try makeDeletionScenario()
        let vm = makeViewModel(scenario.data)
        await vm.chooseMerge()
        vm.cancel()

        XCTAssertTrue(vm.isCancelled)
        XCTAssertNil(try fetch(CDProductEntity.self).first?.deletedAt)
        XCTAssertTrue(try fetch(CDEventEntity.self).allSatisfy { $0.deletedAt == nil })
        XCTAssertEqual(BackupStore(directory: localDir).files(kind: .beforeRestore).count, 0)
        XCTAssertFalse(context.hasChanges)
    }

    func testKeepAllDeletesNothingAndFinishes() async throws {
        let scenario = try makeDeletionScenario()
        let vm = makeViewModel(scenario.data)
        await vm.chooseMerge()
        await vm.keepAllDeletions()

        guard case .finished = vm.step else { return XCTFail("step = \(vm.step)") }
        XCTAssertNil(try fetch(CDProductEntity.self).first?.deletedAt)
    }

    func testDeleteSelectedAppliesOnlyChecked() async throws {
        let scenario = try makeDeletionScenario()
        let vm = makeViewModel(scenario.data)
        await vm.chooseMerge()
        vm.toggleDeletion(.product(scenario.productId))
        await vm.deleteSelected()

        guard case .finished = vm.step else { return XCTFail("step = \(vm.step)") }
        XCTAssertNil(try fetch(CDProductEntity.self).first?.deletedAt)
        XCTAssertNotNil(try fetch(CDEventEntity.self).first { $0.title == "北車" }?.deletedAt)
    }

    func testRestoreListFollowsDeletionList() async throws {
        // B 已刪除南港；A 有南港的新交易 → 要復原嗎？
        let nangang = makeEvent(context, title: "南港")
        let product = makeProduct(context, event: nangang)
        var incoming = try export()
        incoming.transactions.append(transactionModel(eventId: nangang.id, product: product))
        nangang.deletedAt = t(50)
        nangang.updatedAt = t(50)
        try context.save()

        let vm = makeViewModel(try BackupCodec.encode(incoming))
        await vm.chooseMerge()
        XCTAssertEqual(vm.step, .confirmRestores)
        XCTAssertEqual(vm.restores.map(\.eventId), [nangang.id])
        XCTAssertEqual(vm.selectedRestores, [nangang.id])

        await vm.restoreSelected()
        guard case .finished(let summary) = vm.step else { return XCTFail("step = \(vm.step)") }
        XCTAssertEqual(summary.newTransactionCount, 1)
        XCTAssertNil(try fetch(CDEventEntity.self).first?.deletedAt)
    }

    // MARK: - 結果與錯誤

    func testSummaryCarriesPriceMismatches() async throws {
        let nangang = makeEvent(context, title: "南港")
        let product = makeProduct(context, event: nangang, price: 70)
        var incoming = try export()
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
        newer.manifest.formatVersion = 2
        XCTAssertEqual(makeViewModel(try BackupCodec.encode(newer)).step, .failed(.newerFormat(2)))
    }

    func testPromptsDeviceNameWhenNotCustomized() throws {
        let data = try BackupCodec.encode(try export())
        XCTAssertTrue(makeViewModel(data).shouldPromptDeviceName)
        DeviceName.set("小幫手", defaults: defaults)
        XCTAssertFalse(makeViewModel(data).shouldPromptDeviceName)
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

    // MARK: - 畫面文字（R16：由 ViewModel 組好）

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
        var incoming = try export()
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
    }
}
