//
//  ExportEventViewModel.swift
//  Tilli
//
//  「匯出這個場次」：選要一起帶上的收款碼（預設全勾），產生單一場次的 .tilli 檔交給分享面板。
//  還沒設定收銀裝置名稱時先跳出填寫，沒填不能匯出。
//  分享面板回報「完成」才把這個場次記為「共用中」（SharedEventRegistry）；取消分享不記。
//

import Foundation
import CoreData

@MainActor
final class ExportEventViewModel: ObservableObject {

    enum ExportError: Error, Equatable {
        /// 找不到這個場次（不產生空檔案）
        case eventNotFound
        case writeFailed
    }

    let event: EventModel
    /// 這台所有收款碼（清單順序）
    let qrCodes: [QRCodeModel]
    /// 勾選的收款碼，維持清單順序
    @Published private(set) var selected: [UUID]
    /// 產生檔案中
    @Published private(set) var isExporting = false
    /// 有值時打開分享面板
    @Published var shareItem: ShareFileItem?
    /// 分享完成後顯示「匯出成功」
    @Published var showExportSuccess = false
    /// 有值時顯示錯誤提示
    @Published var errorMessage: String?
    /// 匯出前要先填收銀裝置名稱
    @Published var showDeviceNamePrompt = false

    private let context: NSManagedObjectContext
    private let defaults: UserDefaults
    private let now: () -> Date

    init(event: EventModel, qrCodes: [QRCodeModel],
         context: NSManagedObjectContext = PersistenceController.shared.container.viewContext,
         defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
        self.event = event
        self.qrCodes = qrCodes
        self.selected = qrCodes.map(\.id)
        self.context = context
        self.defaults = defaults
        self.now = now
    }

    func isSelected(_ id: UUID) -> Bool {
        selected.contains(id)
    }

    /// 勾選或取消；勾回來時放回清單原本的位置
    func toggle(_ id: UUID) {
        var ids = Set(selected)
        if ids.contains(id) { ids.remove(id) } else { ids.insert(id) }
        selected = qrCodes.map(\.id).filter(ids.contains)
    }

    /// 「匯出」：還沒設定收銀裝置名稱就先跳出填寫；產生檔案後打開分享面板；失敗時顯示提示
    func export() async {
        guard !isExporting else { return }
        guard DeviceName.isCustomized(defaults: defaults) else {
            showDeviceNamePrompt = true
            return
        }
        isExporting = true
        defer { isExporting = false }
        await Task.waitForNextFrame()
        do {
            shareItem = ShareFileItem(url: try await makeFile())
        } catch ExportError.eventNotFound {
            // 找不到這個場次，無法匯出
            errorMessage = String.localized("exportEventNotFound")
        } catch {
            // 匯出失敗，請再試一次
            errorMessage = String.localized("backupExportFailed")
        }
    }

    /// 產生單一場次的 .tilli 暫存檔：讀資料在主執行緒（viewContext），編碼與寫檔在背景
    func makeFile() async throws -> URL {
        let date = now()
        let snapshot: BackupSnapshot
        do {
            snapshot = try BackupExporter.snapshot(scope: .event(event.id), qrCodeIds: selected, context: context,
                                                   deviceName: DeviceName.current(defaults: defaults),
                                                   appVersion: Bundle.main.appVersion, now: date)
        } catch {
            throw ExportError.writeFailed
        }
        guard !snapshot.events.isEmpty else { throw ExportError.eventNotFound }
        do {
            return try await BackupFileIO.writeShareFileInBackground(snapshot, title: event.title, date: date)
        } catch {
            throw ExportError.writeFailed
        }
    }

    /// 分享面板回報結果：真的送出（completed）才記為「共用中」並跳「匯出成功」（與 CSV 匯出同寫法），
    /// 提示按確定後關掉匯出畫面；取消都不做
    func shareFinished(completed: Bool) {
        shareItem = nil
        guard completed else { return }
        SharedEventRegistry.markShared(event.id, at: now(), defaults: defaults)
        showExportSuccess = true
    }
}
