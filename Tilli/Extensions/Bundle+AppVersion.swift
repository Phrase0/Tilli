//
//  Bundle+AppVersion.swift
//  Tilli
//

import Foundation

extension Bundle {
    /// CFBundleShortVersionString，寫進備份檔的 manifest
    var appVersion: String {
        object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }
}
