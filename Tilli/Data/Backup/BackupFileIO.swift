//
//  BackupFileIO.swift
//  Tilli
//
//  手動匯出與從外部開啟 .tilli 檔：寫成分享用的暫存檔、讀取其他 App 或「檔案」給的檔案。
//

import Foundation
import UniformTypeIdentifiers

extension UTType {
    /// .tilli 備份檔（Info.plist 的 UTExportedTypeDeclarations）
    static let tilliBackup = UTType(exportedAs: "com.little.neroli.studio.tilli.backup")
}

/// 交給分享面板的暫存檔（sheet(item:) 用）
struct ShareFileItem: Identifiable {
    let id = UUID()
    let url: URL
}

/// 要匯入的檔案（sheet(item:) 用）：已解碼的內容，或讀不懂的原因（匯入流程顯示錯誤）
struct ImportFileRequest: Identifiable {
    let id = UUID()
    let decoded: Result<BackupSnapshot, BackupError>
    /// 檔名：寫還原前備份後清理舊檔時不刪這個檔（從最舊的還原前備份還原時）
    var sourceFileName: String?

    /// 在背景解碼後建立（大檔解碼要一段時間，不能卡主執行緒）
    static func decoding(
        _ data: Data,
        sourceFileName: String? = nil,
        decode: @escaping @Sendable (Data) -> Result<BackupSnapshot, BackupError> = { BackupCodec.decodeResult($0) }
    ) async -> ImportFileRequest {
        let decoded = await Task.detached(priority: .userInitiated) { decode(data) }.value
        return ImportFileRequest(decoded: decoded, sourceFileName: sourceFileName)
    }
}

/// 給分享面板與外部檔案用的 .tilli 讀寫
enum BackupFileIO {

    /// 檔名裡的一段文字：不能放進檔名的字元換成「-」，去掉頭尾空白（分享檔名、備份檔名共用）
    static func fileNameSafe(_ text: String) -> String {
        let unsafe = CharacterSet(charactersIn: "/\\:?%*|\"<>").union(.newlines)
        return text.components(separatedBy: unsafe).joined(separator: "-")
            .trimmingCharacters(in: .whitespaces)
    }

    /// 分享用檔名：「Tilli-<名稱>-yyyyMMdd_HHmmss.tilli」（手機所在地時間，spec §7.5）；名稱經 `fileNameSafe` 整理
    static func shareFileName(title: String, date: Date) -> String {
        "Tilli-\(fileNameSafe(title))-\(DateFormatter.fileTimestamp.string(from: date)).\(BackupCodec.fileExtension)"
    }

    /// 匯出整個 App 時檔名裡的名稱：「<裝置名稱>-all」
    static func fullExportTitle(deviceName: String) -> String {
        BackupStore.sanitizedDeviceName(deviceName) + "-all"
    }

    /// 換機檔：Tilli-<裝置名稱>-transfer-<時間>.tilli（spec §7.5、§9.6）
    static func transferExportTitle(deviceName: String) -> String {
        BackupStore.sanitizedDeviceName(deviceName) + "-transfer"
    }

    /// 寫進暫存目錄裡獨立的子資料夾（同名檔不互相覆蓋），回傳交給分享面板的 URL
    static func writeShareFile(_ data: Data, title: String, date: Date,
                               fileManager: FileManager = .default) throws -> URL {
        let folder = fileManager.temporaryDirectory
            .appendingPathComponent("BackupExport-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(shareFileName(title: title, date: date))
        try data.write(to: url, options: .atomic)
        return url
    }

    /// 在背景編碼快照並寫成分享用暫存檔（不卡主執行緒）
    static func writeShareFileInBackground(_ snapshot: BackupSnapshot, title: String,
                                           date: Date) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            try writeShareFile(try BackupCodec.encode(snapshot), title: title, date: date)
        }.value
    }

    /// 讀取其他 App 傳來或「檔案」選的檔案：有 security scope 就在讀取期間開啟存取。
    /// 原地開啟（LSSupportsOpeningDocumentsInPlace）的檔案是使用者的原檔，不動；
    /// 只有系統複製進這個 App `Documents/Inbox/` 的副本讀完即刪除。
    static func readExternal(_ url: URL, fileManager: FileManager = .default) throws -> Data {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        if isInAppInbox(url, fileManager: fileManager) {
            try? fileManager.removeItem(at: url)
        }
        return data
    }

    /// 是否在這個 App 的 `Documents/Inbox/` 裡（別的資料夾剛好叫 Inbox 不算）
    static func isInAppInbox(_ url: URL, fileManager: FileManager = .default) -> Bool {
        guard let documents = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first else { return false }
        let inbox = documents.appendingPathComponent("Inbox", isDirectory: true)
            .resolvingSymlinksInPath().standardizedFileURL.pathComponents
        let path = url.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        return path.count > inbox.count && Array(path.prefix(inbox.count)) == inbox
    }
}
