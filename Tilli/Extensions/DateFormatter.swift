//
//  DateFormatter.swift
//  Tilli
//
//  Created by Peiyun on 2025/6/17.
//

import Foundation

extension DateFormatter {

    // MARK: - 一律西元年

    /// 固定格式；語言跟 `locale`，年份一律西元（手機行事曆設成民國曆、佛曆也一樣）
    static func gregorian(format: String, locale: Locale = .current) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = gregorianLocale(locale)
        formatter.dateFormat = format
        return formatter
    }

    /// 依語言排列的格式；年份一律西元
    static func gregorian(template: String, locale: Locale = .current) -> DateFormatter {
        let locale = gregorianLocale(locale)
        return gregorian(format: dateFormat(fromTemplate: template, options: 0, locale: locale) ?? template, locale: locale)
    }

    private static func gregorianLocale(_ locale: Locale) -> Locale {
        var components = Locale.Components(locale: locale)
        components.calendar = .gregorian
        return Locale(components: components)
    }

    // MARK: - 基本日期格式

    /// 標準日期：yyyy/MM/dd（例：2026/01/04）
    static let standardDate: DateFormatter = gregorian(format: "yyyy/MM/dd")

    /// 短日期：MM/dd（例：01/04）- 用於圖表
    static let shortDate: DateFormatter = gregorian(format: "MM/dd")

    // MARK: - 帶星期的日期格式

    /// 日期帶星期（根據系統語言）
    static let dateWithWeekday: DateFormatter = gregorian(template: "yyyy/MM/dd EEEE")

    /// 月日帶星期（根據系統語言）- 用於日曆選中日期
    static let monthDayWeekday: DateFormatter = gregorian(template: "MMMdEEE")

    // MARK: - 日期時間格式

    /// 時間：HH:mm（例：14:30）- 用於管理商品詳細頁的異動紀錄（日期在分組標題）
    static let timeOnly: DateFormatter = gregorian(format: "HH:mm")

    /// 日期時間：yyyy/MM/dd HH:mm（例：2026/01/04 14:30）
    static let dateTime: DateFormatter = gregorian(format: "yyyy/MM/dd HH:mm")

    /// 檔案名稱時間戳：yyyyMMdd_HHmmss（例：20260104_143012），手機所在地時區。
    /// 匯出檔名共用；固定 en_US_POSIX，佛曆、日本年號或 12 小時制都不會改變檔名
    static let fileTimestamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        return formatter
    }()

    // MARK: - 年月格式

    /// 年月（根據系統語言）- 用於日曆
    static let yearMonth: DateFormatter = gregorian(template: "yyyy MMMM")
}
