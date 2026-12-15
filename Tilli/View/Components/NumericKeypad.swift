//
//  NumericKeypad.swift
//  Tilli
//
//  自製數字鍵盤（畫在頁面裡，不用系統鍵盤）：現金收銀付款頁、調整庫存頁共用。
//  1–9 三排；最下面一排左邊那格依用途放小數點（有小數的幣別）、±（調整庫存的增減數量），
//  不放時「0」佔兩格；右下是刪除。
//

import SwiftUI

struct NumericKeypad: View {
    /// 最下面一排左邊那格
    enum LeadingKey: Equatable {
        case none
        case decimalPoint
        case toggleSign(isEnabled: Bool)
    }

    enum Key: Equatable {
        case digit(String)
        case decimalPoint
        case toggleSign
        case delete
    }

    struct Cell: Equatable {
        let key: Key
        let columns: Int
        let isEnabled: Bool
    }

    let leadingKey: LeadingKey
    let onDigit: (String) -> Void
    /// 按下小數點或 ±
    let onLeadingKey: () -> Void
    let onDelete: () -> Void

    private let digitRows: [[String]] = [
        ["1", "2", "3"],
        ["4", "5", "6"],
        ["7", "8", "9"]
    ]

    /// 最下面一排的按鍵與佔格數
    static func lastRow(for leadingKey: LeadingKey) -> [Cell] {
        let zero = Cell(key: .digit("0"), columns: 1, isEnabled: true)
        let delete = Cell(key: .delete, columns: 1, isEnabled: true)
        switch leadingKey {
        case .none:
            return [Cell(key: .digit("0"), columns: 2, isEnabled: true), delete]
        case .decimalPoint:
            return [Cell(key: .decimalPoint, columns: 1, isEnabled: true), zero, delete]
        case .toggleSign(let isEnabled):
            return [Cell(key: .toggleSign, columns: 1, isEnabled: isEnabled), zero, delete]
        }
    }

    var body: some View {
        Grid(horizontalSpacing: DesignSystem.Spacing.sm, verticalSpacing: DesignSystem.Spacing.sm) {
            ForEach(digitRows, id: \.self) { row in
                GridRow {
                    ForEach(row, id: \.self) { digit in
                        keyButton(Cell(key: .digit(digit), columns: 1, isEnabled: true))
                    }
                }
            }
            GridRow {
                ForEach(Array(Self.lastRow(for: leadingKey).enumerated()), id: \.offset) { _, cell in
                    keyButton(cell)
                        .gridCellColumns(cell.columns)
                }
            }
        }
    }

    private func keyButton(_ cell: Cell) -> some View {
        Button {
            switch cell.key {
            case .digit(let digit): onDigit(digit)
            case .decimalPoint, .toggleSign: onLeadingKey()
            case .delete: onDelete()
            }
        } label: {
            label(for: cell.key)
                .foregroundColor(cell.isEnabled ? DesignSystem.ColorToken.ink : DesignSystem.ColorToken.muted)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(DesignSystem.ColorToken.quietFill)
                .clipShape(RoundedRectangle(cornerRadius: DesignSystem.Radius.sm))
        }
        .disabled(!cell.isEnabled)
    }

    @ViewBuilder
    private func label(for key: Key) -> some View {
        switch key {
        case .digit(let digit):
            Text(verbatim: digit)
                .font(.system(size: 22, weight: .medium))
        case .decimalPoint:
            Text(verbatim: ".")
                .font(.system(size: 22, weight: .medium))
        case .toggleSign:
            Text(verbatim: "±")
                .font(.system(size: 22, weight: .medium))
                // 切換增加／減少
                .accessibilityLabel(Text("stockAdjustToggleSign"))
        case .delete:
            Image(systemName: "delete.left")
                .font(.system(size: 20, weight: .medium))
        }
    }
}
