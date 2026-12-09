//
//  StockAdjustmentEditor.swift
//  Tilli
//
//  Created by Peiyun on 2026/12/7.
//
//  調整庫存面板的輸入（值型別，由 `StockAdjustmentViewModel` 以 `@Published var editor` 持有）。
//  兩種模式：增減數量（＋／− 一次 1 件，或直接打件數、± 切換正負）、盤點實際數量（變化量 = 實際數量 − 現有庫存）。
//  原因七個固定順序全部列出，依變化量正負決定能不能選（`InventoryChangeReason.availableReasons(for:)`）；
//  變化量 0、調整後是負數或超過 9 位數、「其他調整」沒填原因時不能存（打的數字不會被自動改掉）。
//

import Foundation

struct StockAdjustmentEditor: Equatable {
    enum Mode: Equatable {
        /// 增減數量
        case delta
        /// 盤點實際數量
        case count
    }

    /// 庫存數量最大位數
    static let maxDigits = 9
    /// 面板上原因的順序（手動能用的全部原因；銷售出庫、作廢回流是自動記錄，不列）
    static let reasonOrder: [InventoryChangeReason] = [
        .purchase, .returnIn, .inventoryLoss, .damaged, .expired, .internalUse, .adjustment
    ]
    private static let maxStock = 999_999_999

    /// 手動存檔的庫存要 ≥ 0；沒變的超賣原值（負數）可以照原值存。
    static func isManualStockAllowed(_ newStock: Int, originalStock: Int) -> Bool {
        newStock >= 0 || newStock == originalStock
    }

    /// 打開面板時的庫存；可以是負數（超賣）
    let originalStock: Int
    private(set) var mode: Mode = .delta
    /// 增減模式的件數（使用者打的數字，只有數字、最多 9 位；空白算 0）
    private(set) var deltaMagnitudeText = "0"
    /// 增減模式的方向；件數是 0 時也記得（先按 ± 再打數字）
    private(set) var isDeltaNegative = false
    /// 盤點模式填的實際數量
    private(set) var countText: String
    private(set) var reason: InventoryChangeReason = .purchase
    /// 「其他調整」的自訂原因
    var customReason = ""

    init(originalStock: Int) {
        self.originalStock = originalStock
        // 超賣時沒有可以預填的實際數量
        countText = originalStock >= 0 ? String(originalStock) : ""
    }

    // MARK: - 變化量

    /// 增減模式的變化量
    private var delta: Int {
        let magnitude = Int(deltaMagnitudeText) ?? 0
        return isDeltaNegative ? -magnitude : magnitude
    }

    /// 目前模式下的變化量；盤點欄位空白時為 0
    var stockDelta: Int {
        switch mode {
        case .delta: return delta
        case .count: return Int(countText).map { $0 - originalStock } ?? 0
        }
    }

    /// 調整後的庫存
    var newStock: Int { originalStock + stockDelta }

    var isOversold: Bool { originalStock < 0 }

    /// 「＋」：調整後不超過 9 位數
    var canIncrement: Bool { originalStock + delta < Self.maxStock }

    /// 「−」：調整後不會變負數
    var canDecrement: Bool { originalStock + delta - 1 >= 0 }

    mutating func increment() {
        guard canIncrement else { return }
        setDelta(delta + 1)
    }

    mutating func decrement() {
        guard canDecrement else { return }
        setDelta(delta - 1)
    }

    /// ＋／− 之後：方向跟著結果（結果是 0 時保留原方向）
    private mutating func setDelta(_ value: Int) {
        if value != 0 { isDeltaNegative = value < 0 }
        deltaMagnitudeText = String(abs(value))
        updateDefaultReasonIfNeeded()
    }

    /// 增減模式直接打的件數：只留數字、最多 9 位，方向不變
    mutating func setDeltaMagnitude(_ text: String) {
        deltaMagnitudeText = String(text.filter(\.isNumber).prefix(Self.maxDigits))
        updateDefaultReasonIfNeeded()
    }

    /// ±：超賣（現有庫存是負數）時不能切成減少
    var canToggleSign: Bool { !isOversold }

    mutating func toggleSign() {
        guard canToggleSign else { return }
        isDeltaNegative.toggle()
        updateDefaultReasonIfNeeded()
    }

    mutating func setMode(_ mode: Mode) {
        self.mode = mode
        updateDefaultReasonIfNeeded()
    }

    /// 盤點欄位：只留數字、最多 9 位（不能是負數）
    mutating func setCount(_ text: String) {
        countText = String(text.filter(\.isNumber).prefix(Self.maxDigits))
        updateDefaultReasonIfNeeded()
    }

    // MARK: - 原因

    func isReasonEnabled(_ reason: InventoryChangeReason) -> Bool {
        InventoryChangeReason.availableReasons(for: stockDelta).contains(reason)
    }

    /// 不能選的原因按了沒反應
    mutating func selectReason(_ reason: InventoryChangeReason) {
        guard isReasonEnabled(reason) else { return }
        self.reason = reason
    }

    /// 正負改變、目前的原因不能用時，改成可選清單的第一個
    private mutating func updateDefaultReasonIfNeeded() {
        let reasons = InventoryChangeReason.availableReasons(for: stockDelta)
        if !reasons.contains(reason), let first = reasons.first {
            reason = first
        }
    }

    private var trimmedCustomReason: String {
        customReason.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - 存檔

    var canSave: Bool {
        stockDelta != 0
            && Self.isManualStockAllowed(newStock, originalStock: originalStock)
            && newStock <= Self.maxStock
            && isReasonEnabled(reason)
            && (reason != .adjustment || !trimmedCustomReason.isEmpty)
    }

    /// 要記的異動；不能存時為 nil
    func change(productId: UUID, timestamp: Date) -> InventoryChangeModel? {
        guard canSave else { return nil }
        return InventoryChangeModel(
            productId: productId,
            change: stockDelta,
            reason: reason,
            customReason: reason == .adjustment ? trimmedCustomReason : nil,
            timestamp: timestamp
        )
    }
}
