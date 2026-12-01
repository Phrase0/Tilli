//
//  ExportEventViewModelTests.swift
//  TilliTests
//
//  「匯出這個場次」：收款碼勾選清單與匯出檔。
//

import XCTest
import CoreData
@testable import Tilli

@MainActor
final class ExportEventViewModelTests: XCTestCase {

    private var container: NSPersistentContainer!
    private var context: NSManagedObjectContext { container.viewContext }
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let suiteName = "ExportEventViewModelTests"
    private var defaults: UserDefaults!
    private var files: [URL] = []

    override func setUp() {
        super.setUp()
        container = TestStore.makeInMemoryContainer()
        UserDefaults().removePersistentDomain(forName: suiteName)
        defaults = UserDefaults(suiteName: suiteName)
        DeviceName.set("老闆", defaults: defaults)
    }

    override func tearDown() {
        for url in files { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        files = []
        UserDefaults().removePersistentDomain(forName: suiteName)
        defaults = nil
        container = nil
        super.tearDown()
    }

    private func makeEvent(title: String) throws -> EventModel {
        let e = CDEventEntity(context: context)
        e.id = UUID()
        e.title = title
        e.startDate = t0
        e.endDate = t0.addingTimeInterval(86_400)
        e.dateType = EventDateType.multi.rawValue
        e.createdAt = t0
        e.currency = "TWD"
        e.bundlesData = try? JSONEncoder().encode([BundleModel]())
        e.discountsData = try? JSONEncoder().encode([DiscountModel]())
        try context.save()
        return EventModel.mock(id: e.id, title: title)
    }

    private func makeQRCodes(_ names: [String]) throws -> [QRCodeModel] {
        let models = names.enumerated().map { index, name in
            QRCodeModel(name: name, imageData: Data([UInt8(index)]), sortOrder: index, createdAt: t0)
        }
        for model in models {
            CDQRCodeEntity(context: context).update(from: model, context: context)
        }
        try context.save()
        return models
    }

    private func makeViewModel(_ event: EventModel, qrCodes: [QRCodeModel]) -> ExportEventViewModel {
        let now = t0.addingTimeInterval(500)
        return ExportEventViewModel(event: event, qrCodes: qrCodes, context: context,
                                    defaults: defaults, now: { now })
    }

    /// 收款碼預設都不勾；勾選後依清單順序帶上
    func testExportEventDefaultsToNoQRCodesAndKeepsListOrder() throws {
        let event = try makeEvent(title: "南港")
        let qrCodes = try makeQRCodes(["LINE Pay", "街口", "台灣 Pay"])
        let vm = makeViewModel(event, qrCodes: qrCodes)
        XCTAssertTrue(vm.selected.isEmpty)

        // 不照勾選順序，維持清單順序
        vm.toggle(qrCodes[2].id)
        vm.toggle(qrCodes[0].id)
        XCTAssertEqual(vm.selected, [qrCodes[0].id, qrCodes[2].id])
        vm.toggle(qrCodes[2].id)
        XCTAssertEqual(vm.selected, [qrCodes[0].id])
    }

    func testExportWritesEventFileWithSelectedQRCodes() async throws {
        let event = try makeEvent(title: "南港")
        let qrCodes = try makeQRCodes(["LINE Pay", "街口"])
        let vm = makeViewModel(event, qrCodes: qrCodes)
        vm.toggle(qrCodes[1].id)

        await vm.export()
        let url = try XCTUnwrap(vm.shareItem?.url)
        files.append(url)

        XCTAssertFalse(vm.isExporting)
        XCTAssertEqual(url.pathExtension, "tilli")
        XCTAssertTrue(url.lastPathComponent.hasPrefix("Tilli-南港-"))
        let snapshot = try BackupCodec.decode(try Data(contentsOf: url))
        XCTAssertEqual(snapshot.manifest.scope, .event(event.id))
        XCTAssertEqual(snapshot.qrCodes.map(\.id), [qrCodes[1].id])
        // 檔案寫好還沒分享出去：不算共用中
        XCTAssertNil(SharedEventRegistry.lastSharedAt(event.id, defaults: defaults))
    }

    func testExportEventMarksEventSharedWhenShareCompleted() async throws {
        let event = try makeEvent(title: "南港")
        let vm = makeViewModel(event, qrCodes: [])
        await vm.export()
        files.append(try XCTUnwrap(vm.shareItem?.url))

        vm.shareFinished(completed: true)

        XCTAssertNil(vm.shareItem)
        XCTAssertEqual(SharedEventRegistry.lastSharedAt(event.id, defaults: defaults), t0.addingTimeInterval(500))
    }

    func testCancelledShareDoesNotMarkShared() async throws {
        let event = try makeEvent(title: "南港")
        let vm = makeViewModel(event, qrCodes: [])
        await vm.export()
        files.append(try XCTUnwrap(vm.shareItem?.url))

        vm.shareFinished(completed: false)

        XCTAssertNil(vm.shareItem)
        XCTAssertNil(SharedEventRegistry.lastSharedAt(event.id, defaults: defaults))
    }

    func testExportUnknownEventShowsErrorAndDoesNotShare() async {
        let ghost = EventModel.mock(id: UUID(), title: "不存在")
        let vm = makeViewModel(ghost, qrCodes: [])
        await vm.export()
        XCTAssertNil(vm.shareItem)
        XCTAssertEqual(vm.errorMessage, String.localized("exportEventNotFound"))
        XCTAssertNil(SharedEventRegistry.lastSharedAt(ghost.id, defaults: defaults))
    }

    /// 還沒設定收銀裝置名稱：先跳出填寫，不產生檔案
    func testExportRequiresDeviceName() async throws {
        defaults.removeObject(forKey: DeviceName.defaultsKey)
        let vm = makeViewModel(try makeEvent(title: "南港"), qrCodes: [])
        await vm.export()
        XCTAssertTrue(vm.showDeviceNamePrompt)
        XCTAssertNil(vm.shareItem)
    }
}
