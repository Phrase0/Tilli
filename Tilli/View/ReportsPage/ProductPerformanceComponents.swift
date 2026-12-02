//
//  ProductPerformanceComponents.swift
//  Tilli
//
//  商品績效頁的元件：商品排行卡、套餐／組合卡、類別圓環與列。
//  占比一律寫在它計算的那個數字正下方，不與另一個數字並排。
//

import SwiftUI
import Charts

// MARK: - 展開後的金額拆解（商品與套餐／組合共用）

struct ReportBreakdownRows: View {
    let gross: Decimal
    let bundleDiscount: Decimal
    let orderDiscount: Decimal
    let net: Decimal
    let currency: String

    var body: some View {
        VStack(spacing: DesignSystem.Spacing.xs) {
            line("performanceGrossTotal", MoneyHelper.format(gross, currencyCode: currency), emphasized: false)
            line("performanceBundleDiscount", "−" + MoneyHelper.format(bundleDiscount, currencyCode: currency), emphasized: false)
            line("performanceOrderDiscount", "−" + MoneyHelper.format(orderDiscount, currencyCode: currency), emphasized: false)
            line("performanceActualRevenue", MoneyHelper.format(net, currencyCode: currency), emphasized: true)
        }
        .font(DesignSystem.Typography.body)
    }

    private func line(_ title: LocalizedStringKey, _ value: String, emphasized: Bool) -> some View {
        HStack {
            Text(title).foregroundColor(DesignSystem.ColorToken.muted)
            Spacer()
            Text(value).fontWeight(emphasized ? .bold : .regular)
        }
    }
}

// MARK: - 商品排行卡

struct ProductRankCard: View {
    let rank: Int
    let row: ProductRow
    let metric: ReportMetric
    /// 已寫好的占比文字，例如「32%」「<1%」
    let shareText: String
    /// 這一列的長條比例（0...1）
    let barFraction: Double
    let currency: String
    let isExpanded: Bool
    let onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            VStack(spacing: DesignSystem.Spacing.xs) {
                HStack(alignment: .top, spacing: DesignSystem.Spacing.sm) {
                    Circle()
                        .fill(DesignSystem.ColorToken.buttonFilled)
                        .frame(width: 32, height: 32)
                        .overlay(Text("\(rank)").font(DesignSystem.Typography.body).fontWeight(.bold).foregroundColor(DesignSystem.ColorToken.onButtonFilled))

                    VStack(alignment: .leading, spacing: DesignSystem.Spacing.xxs) {
                        HStack(spacing: DesignSystem.Spacing.xs) {
                            Text(row.name).font(DesignSystem.Typography.body).fontWeight(.medium)
                            TagLabel(verbatim: row.categoryName)
                        }
                        Text("performancePriceLabel \(MoneyHelper.format(row.price, currencyCode: currency))")
                            .font(DesignSystem.Typography.caption)
                            .foregroundColor(DesignSystem.ColorToken.muted)
                        Text(metric == .amount ? String.localized("performanceQuantityUnit \(row.quantity)") : MoneyHelper.format(row.net, currencyCode: currency))
                            .font(DesignSystem.Typography.caption)
                            .foregroundColor(DesignSystem.ColorToken.muted)
                    }

                    Spacer(minLength: DesignSystem.Spacing.xs)

                    VStack(alignment: .trailing, spacing: DesignSystem.Spacing.xxs) {
                        Text(metric == .amount ? MoneyHelper.format(row.net, currencyCode: currency) : String.localized("performanceQuantityUnit \(row.quantity)"))
                            .font(DesignSystem.Typography.body)
                            .fontWeight(.bold)
                        Text("salesShareLabel \(shareText)")
                            .font(DesignSystem.Typography.caption)
                            .foregroundColor(DesignSystem.ColorToken.muted)
                    }
                }

                ProgressBar(fraction: barFraction)

                if isExpanded {
                    VStack(spacing: DesignSystem.Spacing.sm) {
                        Rectangle().fill(DesignSystem.ColorToken.muted.opacity(0.2)).frame(height: 1)
                        VStack(spacing: DesignSystem.Spacing.xs) {
                            countLine("performanceSingle", row.single)
                            if row.inBundle > 0 { countLine("performanceInBundle", row.inBundle) }
                            if row.inCombo > 0 { countLine("performanceInCombo", row.inCombo) }
                        }
                        ReportBreakdownRows(gross: row.gross, bundleDiscount: row.bundleDiscount, orderDiscount: row.orderDiscount, net: row.net, currency: currency)
                    }
                    .padding(.top, DesignSystem.Spacing.xs)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, DesignSystem.Spacing.sm)
    }

    private func countLine(_ title: LocalizedStringKey, _ count: Int) -> some View {
        HStack {
            Text(title).foregroundColor(DesignSystem.ColorToken.muted)
            Spacer()
            Text("performanceQuantityUnit \(count)")
        }
        .font(DesignSystem.Typography.body)
    }
}

struct ProgressBar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(DesignSystem.ColorToken.quietFill)
                Capsule().fill(DesignSystem.ColorToken.ink)
                    .frame(width: geometry.size.width * CGFloat(min(max(fraction, 0), 1)))
            }
        }
        .frame(height: 6)
    }
}

// MARK: - 套餐／組合卡

struct BundleResultCard: View {
    let row: BundleRow
    let currency: String
    let isExpanded: Bool
    let onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            VStack(spacing: DesignSystem.Spacing.xs) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: DesignSystem.Spacing.xxs) {
                        HStack(spacing: DesignSystem.Spacing.xs) {
                            Text(row.name).font(DesignSystem.Typography.body).fontWeight(.medium)
                            TagLabel(row.kind == .fixed ? "bundleChipFixed" : "bundleChipCombo")
                        }
                        Text(priceText)
                            .font(DesignSystem.Typography.caption)
                            .foregroundColor(DesignSystem.ColorToken.muted)
                        Text(countText)
                            .font(DesignSystem.Typography.caption)
                            .foregroundColor(DesignSystem.ColorToken.muted)
                    }
                    Spacer()
                    Text(MoneyHelper.format(row.net, currencyCode: currency))
                        .font(DesignSystem.Typography.body)
                        .fontWeight(.bold)
                }

                if isExpanded {
                    VStack(spacing: DesignSystem.Spacing.sm) {
                        Rectangle().fill(DesignSystem.ColorToken.muted.opacity(0.2)).frame(height: 1)
                        Text("performanceBundleIncludes \(row.members.map { "\($0.name) \($0.quantity)" }.joinedAsList())")
                            .font(DesignSystem.Typography.caption)
                            .foregroundColor(DesignSystem.ColorToken.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        ReportBreakdownRows(gross: row.gross, bundleDiscount: row.bundleDiscount, orderDiscount: row.orderDiscount, net: row.net, currency: currency)
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, DesignSystem.Spacing.sm)
    }

    private var priceText: String {
        let price = MoneyHelper.format(row.price, currencyCode: currency)
        return row.kind == .fixed ? String.localized("performanceBundlePrice \(price)") : String.localized("performanceComboPrice \(price)")
    }

    private var countText: String {
        row.kind == .fixed ? String.localized("performanceBundleServings \(row.count)") : String.localized("performanceComboGroups \(row.count)")
    }
}

// MARK: - 類別

enum ReportPalette {
    static let colors: [Color] = [.blue, .cyan, .purple, .pink, .orange, .teal, .indigo, .mint, .brown, .gray]

    static func color(at index: Int) -> Color { colors[index % colors.count] }
}

struct CategoryDonut: View {
    let categories: [CategoryRow]
    let metric: ReportMetric
    let currency: String

    var body: some View {
        let total = MoneyHelper.sum(categories.map(\.net))
        ZStack {
            Chart(Array(categories.enumerated()), id: \.element.id) { index, category in
                SectorMark(
                    angle: .value("chartAmount", metric == .amount ? MoneyHelper.toDouble(category.net) : Double(category.quantity)),
                    innerRadius: .ratio(0.6),
                    outerRadius: .ratio(1.0)
                )
                .foregroundStyle(ReportPalette.color(at: index))
            }
            .frame(height: 200)

            VStack(spacing: DesignSystem.Spacing.xxs) {
                Text("performanceTotalSales")
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.ColorToken.muted)
                Text(MoneyHelper.format(total, currencyCode: currency))
                    .font(DesignSystem.Typography.title2)
            }
        }
    }
}

struct CategoryRowView: View {
    let color: Color
    let category: CategoryRow
    let metric: ReportMetric
    let shareText: String
    let currency: String

    var body: some View {
        HStack(alignment: .top) {
            Circle().fill(color).frame(width: 10, height: 10).padding(.top, 5)
            VStack(alignment: .leading, spacing: 2) {
                Text(category.name).font(DesignSystem.Typography.body)
                Text(metric == .amount ? String.localized("performanceQuantityUnit \(category.quantity)") : MoneyHelper.format(category.net, currencyCode: currency))
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.ColorToken.muted)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(metric == .amount ? MoneyHelper.format(category.net, currencyCode: currency) : String.localized("performanceQuantityUnit \(category.quantity)"))
                    .font(DesignSystem.Typography.body)
                    .fontWeight(.semibold)
                Text("salesShareLabel \(shareText)")
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.ColorToken.muted)
            }
        }
    }
}
