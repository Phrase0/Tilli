//
//  OpenedFileViewModel.swift
//  Tilli
//
//  從其他 App 點開的 .tilli（`onOpenURL`，冷啟動也會經過）：在背景讀檔與解碼（期間顯示忙碌中），
//  完成後打開匯入流程（內容讀不懂時由流程顯示錯誤）；檔案讀不到就提示。
//

import Foundation

@MainActor
final class OpenedFileViewModel: ObservableObject {
    /// 有值時打開匯入流程
    @Published var importRequest: ImportFileRequest?
    /// 「檔案無法讀取」提示
    @Published var showUnreadableAlert = false
    /// 讀檔與解碼中
    @Published private(set) var isOpening = false

    private let read: @Sendable (URL) throws -> Data
    private let decode: @Sendable (Data) -> Result<BackupSnapshot, BackupError>

    init(read: @escaping @Sendable (URL) throws -> Data = { try BackupFileIO.readExternal($0) },
         decode: @escaping @Sendable (Data) -> Result<BackupSnapshot, BackupError> = { BackupCodec.decodeResult($0) }) {
        self.read = read
        self.decode = decode
    }

    func open(_ url: URL) async {
        guard url.isFileURL, !isOpening else { return }
        isOpening = true
        defer { isOpening = false }
        let read = self.read
        do {
            let data = try await Task.detached(priority: .userInitiated) { try read(url) }.value
            importRequest = await ImportFileRequest.decoding(data, sourceFileName: url.lastPathComponent, decode: decode)
        } catch {
            showUnreadableAlert = true
        }
    }
}
