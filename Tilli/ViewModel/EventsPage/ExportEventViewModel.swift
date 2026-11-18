//
//  ExportEventViewModel.swift
//  Tilli
//
//  「匯出這個場次」：選要一起帶上的收款碼（預設全勾），產生單一場次的 .tilli 檔交給分享面板。
//  產生成功後把這個場次記為「共用中」（SharedEventRegistry）。
//

import Foundation
import CoreData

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

    /// 產生單一場次的 .tilli 暫存檔；成功後記為「共用中」
    func makeFile() throws -> URL {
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

        let url: URL
        do {
            url = try BackupFileIO.writeShareFile(try BackupCodec.encode(snapshot), title: event.title, date: date)
        } catch {
            throw ExportError.writeFailed
        }
        SharedEventRegistry.markShared(event.id, at: date, defaults: defaults)
        return url
    }
}
