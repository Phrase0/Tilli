//
//  ProductPerformanceView.swift
//  Tilli
//
//  商品績效：商品銷售排行 → 套餐／組合成效 → 本期未售出 → 類別銷售。
//  數字全部來自 `ProductPerformanceViewModel.report`，這裡只負責排版。
//

import SwiftUI

struct ProductPerformanceView: View {
    @ObservedObject var viewModel: ProductPerformanceViewModel
    let event: EventModel
    let timeRange: ReportTimeRange
    @State private var showUnsold = false

    init(viewModel: ProductPerformanceViewModel, event: EventModel, timeRange: ReportTimeRange) {
        self.viewModel = viewModel
        self.event = event
        self.timeRange = timeRange
    }

    var body: some View {
        Group {
            if viewModel.report == nil {
                // 還沒算（切到這一頁時才算）：不閃空狀態
                Color.clear
            } else if !viewModel.hasSalesInRange {
                ScrollView {
                    EmptyStateView(
                        systemImage: "chart.bar.fill",
                        title: String.localized("performanceEmptyTitle"),
                        message: String.localized("performanceEmptyMessage")
                    )
                }
            } else {
                ScrollView {
                    VStack(spacing: DesignSystem.Spacing.md) {
                        rankingCard
                        if viewModel.showsBundleSection {
                            bundleCard
                        }
                        if let unsold = viewModel.report?.unsold, !unsold.isEmpty {
                            unsoldCard(unsold)
                        }
                        categoryCard
                    }
                    .padding(DesignSystem.Spacing.md)
                }
            }
        }
        .refreshable {
            viewModel.loadData(timeRange: timeRange)
        }
        .background(DesignSystem.ColorToken.paper)
    }

    // MARK: - 共用

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
            content()
        }
        .padding(DesignSystem.Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DesignSystem.ColorToken.cardSurface)
        .cornerRadius(DesignSystem.Radius.md)
    }

    private func cardTitle(_ key: LocalizedStringKey) -> some View {
        Text(key)
            .font(DesignSystem.Typography.title2)
            .foregroundColor(DesignSystem.ColorToken.ink)
    }

    // MARK: - 商品銷售排行

    private var rankingCard: some View {
        let rows = viewModel.rankedProducts
        let percents = viewModel.rankingPercentages()
        let metric = viewModel.rankingMetric
        let maxValue = max(rows.map { metric == .amount ? MoneyHelper.toChartDouble($0.net) : Double($0.quantity) }.max() ?? 1, 1)

        return card {
            HStack {
                cardTitle("performanceTopProducts")
                Spacer()
                MetricSwitch(selection: $viewModel.rankingMetric, amountTitle: "salesMetricAmount", countTitle: "reportMetricQuantity")
            }
            Text("performanceTotalSold \(viewModel.totalQuantity)")
                .font(DesignSystem.Typography.caption)
                .foregroundColor(DesignSystem.ColorToken.muted)

            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                let value = metric == .amount ? row.net : Decimal(row.quantity)
                ProductRankCard(
                    rank: index + 1,
                    row: row,
                    metric: metric,
                    shareText: SharePercentage.text(percent: percents[index], value: value),
                    barFraction: (metric == .amount ? MoneyHelper.toChartDouble(row.net) : Double(row.quantity)) / maxValue,
                    currency: event.currency,
                    isExpanded: viewModel.expandedKeys.contains("p-\(row.id)"),
                    onToggle: { withAnimation(.easeInOut(duration: 0.2)) { viewModel.toggleExpansion("p-\(row.id)") } }
                )
                if index < rows.count - 1 { Divider() }
            }
        }
    }

    // MARK: - 套餐／組合成效

    private var bundleCard: some View {
        card {
            cardTitle("performanceBundleSection")
            Text("performanceBundleNote")
                .font(DesignSystem.Typography.caption)
                .foregroundColor(DesignSystem.ColorToken.muted)

            let rows = viewModel.visibleBundles
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                BundleResultCard(
                    row: row,
                    currency: event.currency,
                    isExpanded: viewModel.expandedKeys.contains("b-\(row.id)"),
                    onToggle: { withAnimation(.easeInOut(duration: 0.2)) { viewModel.toggleExpansion("b-\(row.id)") } }
                )
                if index < rows.count - 1 { Divider() }
            }
        }
    }

    // MARK: - 本期未售出

    private func unsoldCard(_ rows: [UnsoldRow]) -> some View {
        card {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { showUnsold.toggle() }
            } label: {
                HStack {
                    // 本期未售出（N 項）
                    Text("performanceUnsoldSection \(rows.count)")
                        .font(DesignSystem.Typography.title2)
                        .foregroundColor(DesignSystem.ColorToken.ink)
                    Spacer()
                    Image(systemName: showUnsold ? "chevron.up" : "chevron.down")
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.ColorToken.muted)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showUnsold {
                ForEach(rows) { row in
                    HStack(spacing: DesignSystem.Spacing.xs) {
                        Text(row.name).foregroundColor(DesignSystem.ColorToken.ink)
                        if let kind = row.bundleKind {
                            TagLabel(kind == .fixed ? "bundleChipFixed" : "bundleChipCombo")
                        }
                        if row.isDisabled {
                            // 已下架
                            TagLabel("performanceUnsoldDisabledTag")
                        }
                        Spacer()
                        if let category = row.categoryName {
                            Text(category)
                                .font(DesignSystem.Typography.caption)
                                .foregroundColor(DesignSystem.ColorToken.muted)
                        }
                    }
                    .padding(.vertical, DesignSystem.Spacing.xxs)
                }
            }
        }
    }

    // MARK: - 類別銷售

    private var categoryCard: some View {
        let rows = viewModel.rankedCategories
        let percents = viewModel.categoryPercentages()
        let metric = viewModel.categoryMetric

        return card {
            HStack {
                cardTitle("performanceCategorySales")
                Spacer()
                MetricSwitch(selection: $viewModel.categoryMetric, amountTitle: "salesMetricAmount", countTitle: "reportMetricQuantity")
            }

            CategoryDonut(categories: rows, metric: metric, currency: event.currency)

            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                CategoryRowView(
                    color: ReportPalette.color(at: index),
                    category: row,
                    metric: metric,
                    shareText: SharePercentage.text(percent: percents[index], value: metric == .amount ? row.net : Decimal(row.quantity)),
                    currency: event.currency
                )
            }
        }
    }
}
