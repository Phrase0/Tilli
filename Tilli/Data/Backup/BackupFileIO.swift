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

    /// 在背景解碼後建立（大檔解碼要一段時間，不能卡主執行緒）
    static func decoding(
        _ data: Data,
        decode: @escaping @Sendable (Data) -> Result<BackupSnapshot, BackupError> = { BackupCodec.decodeResult($0) }
    ) async -> ImportFileRequest {
        let decoded = await Task.detached(priority: .userInitiated) { decode(data) }.value
        return ImportFileRequest(decoded: decoded)
    }
}

/// 給分享面板與外部檔案用的 .tilli 讀寫
enum BackupFileIO {

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd"
        return f
    }()

    /// 檔名裡的一段文字：不能放進檔名的字元換成「-」，去掉頭尾空白（分享檔名、備份檔名共用）
    static func fileNameSafe(_ text: String) -> String {
        let unsafe = CharacterSet(charactersIn: "/\\:?%*|\"<>").union(.newlines)
        return text.components(separatedBy: unsafe).joined(separator: "-")
            .trimmingCharacters(in: .whitespaces)
    }

    /// 分享用檔名：「Tilli-<名稱>-yyyyMMdd.tilli」；名稱經 `fileNameSafe` 整理
    static func shareFileName(title: String, date: Date) -> String {
        "Tilli-\(fileNameSafe(title))-\(dayFormatter.string(from: date)).\(BackupCodec.fileExtension)"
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
    /// 系統複製進 App `Inbox` 的檔案讀完即刪除。
    static func readExternal(_ url: URL, fileManager: FileManager = .default) throws -> Data {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        if url.pathComponents.contains("Inbox") {
            try? fileManager.removeItem(at: url)
        }
        return data
    }
}
