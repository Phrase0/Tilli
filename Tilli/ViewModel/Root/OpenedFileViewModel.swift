//
//  OpenedFileViewModel.swift
//  Tilli
//
//  從其他 App 點開的 .tilli（`onOpenURL`，冷啟動也會經過）：讀檔後打開匯入流程，讀不到就提示。
//

import Foundation

@MainActor
final class OpenedFileViewModel: ObservableObject {
    /// 有值時打開匯入流程
    @Published var importRequest: ImportFileRequest?
    /// 「檔案無法讀取」提示
    @Published var showUnreadableAlert = false

    private let read: (URL) throws -> Data

    init(read: @escaping (URL) throws -> Data = { try BackupFileIO.readExternal($0) }) {
        self.read = read
    }

    func open(_ url: URL) {
        guard url.isFileURL else { return }
        do {
            importRequest = ImportFileRequest(data: try read(url))
        } catch {
            showUnreadableAlert = true
        }
    }
}
