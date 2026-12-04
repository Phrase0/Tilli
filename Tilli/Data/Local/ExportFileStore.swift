//
//  ExportFileStore.swift
//  Tilli
//
//  交給分享面板的 Excel 匯出檔：寫進暫存目錄（檔名經 `XLSXWriter.sanitizedFileName` 淨化，同名覆蓋），
//  不再需要時刪除。內容由 `XLSXWriter.data(for:)` 產生。
//

import Foundation

enum ExportFileStore {

    /// 寫進暫存目錄並回傳 URL
    static func writeTemporary(_ data: Data, fileName: String,
                               fileManager: FileManager = .default) throws -> URL {
        let url = fileManager.temporaryDirectory.appendingPathComponent(XLSXWriter.sanitizedFileName(fileName))
        try data.write(to: url, options: .atomic)
        return url
    }

    /// 刪除匯出檔（不存在或刪不掉時略過）
    static func remove(_ url: URL, fileManager: FileManager = .default) {
        try? fileManager.removeItem(at: url)
    }
}
