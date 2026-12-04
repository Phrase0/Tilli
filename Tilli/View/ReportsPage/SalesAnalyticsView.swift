//
//  SalesAnalyticsView.swift
//  Tilli
//
//  銷售分析：實收金額 → 付款方式 → 每日營收（多日場次）→ 熱門時段。
//  數字全部來自 `SalesAnalyticsViewModel.report`，這裡只負責排版。
//

import SwiftUI
import Charts

struct SalesAnalyticsView: View {
    @ObservedObject var viewModel: SalesAnalyticsViewModel
    let event: EventModel
    let timeRange: ReportTimeRange

    init(viewModel: SalesAnalyticsViewModel, event: EventModel, timeRange: ReportTimeRange) {
        self.viewModel = viewModel
        self.event = event
        self.timeRange = timeRange
    }

    var body: some View {
        Group {
            if viewModel.report == nil {
                // 還沒算（切到這一頁時才算）：不閃空狀態
                Color.clear
            } else if viewModel.isEmpty {
                ScrollView {
                    EmptyStateView(
                        systemImage: "chart.line.uptrend.xyaxis",
                        // 尚無銷售分析
                        title: String.localized("analyticsEmptyTitle"),
                        // 完成結帳後，銷售分析會顯示在這裡
                        message: String.localized("analyticsEmptyMessage")
                    )
                }
            } else if let report = viewModel.report {
                ScrollView {
                    VStack(spacing: DesignSystem.Spacing.md) {
                        netCard(report)
                        // 只有作廢、沒有有效交易時只留最上面的卡（顯示作廢筆數），不畫空的圖表
                        if report.count > 0 {
                            paymentCard(report)
                            if viewModel.showsDailyRevenue {
                                dailyCard(report)
                            }
                            hourCard(report)
                        }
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

    private func money(_ value: Decimal) -> String {
        MoneyHelper.format(value, currencyCode: event.currency)
    }

    private func hourText(_ hour: Int) -> String {
        String(format: "%02d:00", hour)
    }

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
            .font(DesignSystem.Typography.body)
            .fontWeight(.semibold)
            .foregroundColor(DesignSystem.ColorToken.ink)
    }

    private func methodColor(_ method: PaymentMethod) -> Color {
        method == .cash ? DesignSystem.ChartColor.cashMethod : DesignSystem.ChartColor.ePaymentMethod
    }

    // MARK: - ① 實收金額

    private func netCard(_ report: SalesReport) -> some View {
        card {
            VStack(spacing: DesignSystem.Spacing.xs) {
                Text("salesNetAmount")
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.ColorToken.muted)
                Text(money(report.net))
                    .font(DesignSystem.Typography.display)
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                HStack(spacing: DesignSystem.Spacing.xs) {
                    Text("salesTransactionCountLine \(report.count)")
                        .font(DesignSystem.Typography.body)
                    if report.voidCount > 0 {
                        Text("salesVoidedCountLine \(report.voidCount)")
                            .font(DesignSystem.Typography.caption)
                            .foregroundColor(DesignSystem.ColorToken.muted)
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: - ② 付款方式

    private func paymentCard(_ report: SalesReport) -> some View {
        let groups = viewModel.paymentGroups
        let percents = viewModel.paymentPercentages()
        let byCount = viewModel.paymentMetric == .count

        return card {
            HStack {
                cardTitle("salesPaymentMethods")
                Spacer()
                MetricSwitch(selection: $viewModel.paymentMetric, amountTitle: "salesMetricAmount", countTitle: "salesMetricCount")
            }

            paymentBar(groups)

            ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                VStack(spacing: DesignSystem.Spacing.xxs) {
                    HStack(alignment: .top) {
                        Circle().fill(methodColor(group.method)).frame(width: 10, height: 10).padding(.top, 5)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(group.method.displayName)
                                .font(DesignSystem.Typography.body)
                                .fontWeight(.semibold)
                            Text(byCount ? money(group.amount) : String.localized("salesCountUnit \(group.count)"))
                                .font(DesignSystem.Typography.caption)
                                .foregroundColor(DesignSystem.ColorToken.muted)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(byCount ? String.localized("salesCountUnit \(group.count)") : money(group.amount))
                                .font(DesignSystem.Typography.body)
                                .fontWeight(.semibold)
                            Text("salesShareLabel \(SharePercentage.text(percent: percents[index], value: byCount ? Decimal(group.count) : group.amount))")
                                .font(DesignSystem.Typography.caption)
                                .foregroundColor(DesignSystem.ColorToken.muted)
                        }
                    }
                    ForEach(group.rows) { row in
                        HStack {
                            Text(row.name ?? "")
                                .font(DesignSystem.Typography.caption)
                                .foregroundColor(DesignSystem.ColorToken.muted)
                            Spacer()
                            Text(byCount ? String.localized("salesCountUnit \(row.count)") : money(row.amount))
                                .font(DesignSystem.Typography.caption)
                                .foregroundColor(DesignSystem.ColorToken.muted)
                        }
                        .padding(.leading, DesignSystem.Spacing.md)
                    }
                }
            }
        }
    }

    private func paymentBar(_ groups: [PaymentGroup]) -> some View {
        let values = groups.map { MoneyHelper.toChartDouble(viewModel.paymentMetric == .amount ? $0.amount : Decimal($0.count)) }
        let total = max(values.reduce(0, +), 0.0001)
        return GeometryReader { geometry in
            HStack(spacing: 2) {
                ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                    Capsule()
                        .fill(methodColor(group.method))
                        .frame(width: max(geometry.size.width * values[index] / total - 2, 0))
                }
            }
        }
        .frame(height: 12)
    }

    // MARK: - ③ 每日營收

    private func dailyCard(_ report: SalesReport) -> some View {
        card {
            HStack {
                cardTitle("salesDailyRevenue")
                Spacer()
                if viewModel.showsMonthToggle {
                    PillSwitch(selection: $viewModel.trendMode, options: [
                        // 每日
                        (.daily, "analyticsDailyView"),
                        // 每月
                        (.monthly, "analyticsMonthlyView")
                    ])
                }
            }

            if viewModel.isMonthly {
                monthlyRows(report)
            } else if report.dailySeries.count <= 7 {
                dailyBars(report)
            } else {
                dailyLine(report)
            }
        }
    }

    private func dailyBars(_ report: SalesReport) -> some View {
        let maxNet = max(report.daily.map { MoneyHelper.toChartDouble($0.net) }.max() ?? 1, 1)
        return VStack(spacing: DesignSystem.Spacing.xs) {
            ForEach(report.daily) { row in
                VStack(spacing: DesignSystem.Spacing.xxs) {
                    HStack {
                        Text(DateFormatter.dateWithWeekday.string(from: row.date))
                            .font(DesignSystem.Typography.body)
                        Text("salesCountUnit \(row.count)")
                            .font(DesignSystem.Typography.caption)
                            .foregroundColor(DesignSystem.ColorToken.muted)
                        Spacer()
                        Text(money(row.net))
                            .font(DesignSystem.Typography.body)
                            .fontWeight(.semibold)
                    }
                    proportionBar(MoneyHelper.toChartDouble(row.net) / maxNet)
                }
            }
        }
    }

    private func proportionBar(_ fraction: Double) -> some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(DesignSystem.ColorToken.quietFill)
                Capsule().fill(DesignSystem.ChartColor.primary)
                    .frame(width: geometry.size.width * CGFloat(min(max(fraction, 0), 1)))
            }
        }
        .frame(height: 6)
    }

    private func monthlyRows(_ report: SalesReport) -> some View {
        let maxNet = max(report.monthly.map { MoneyHelper.toChartDouble($0.net) }.max() ?? 1, 1)
        return VStack(spacing: DesignSystem.Spacing.xs) {
            ForEach(report.monthly) { row in
                VStack(spacing: DesignSystem.Spacing.xxs) {
                    HStack {
                        Text("analyticsYearMonthFormat \(row.year) \(row.month)")
                            .font(DesignSystem.Typography.body)
                        Text("salesCountUnit \(row.count)")
                            .font(DesignSystem.Typography.caption)
                            .foregroundColor(DesignSystem.ColorToken.muted)
                        Spacer()
                        Text(money(row.net))
                            .font(DesignSystem.Typography.body)
                            .fontWeight(.semibold)
                    }
                    proportionBar(MoneyHelper.toChartDouble(row.net) / maxNet)
                }
            }
        }
    }

    /// 超過 7 天：最高的一天、折線圖、只列有營業日子的清單（新的在上，點圖反白那一列）
    private func dailyLine(_ report: SalesReport) -> some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
            if let best = report.bestDay {
                VStack(alignment: .leading, spacing: 2) {
                    Text("salesBestDay")
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.ColorToken.muted)
                    Text(DateFormatter.dateWithWeekday.string(from: best.date))
                        .font(DesignSystem.Typography.title2)
                    Text("\(money(best.net))・\(String.localized("salesCountUnit \(best.count)"))")
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.ColorToken.muted)
                }
            }

            dailyChart(report)

            Text("salesOpenDays \(report.daily.filter { $0.count > 0 }.count)")
                .font(DesignSystem.Typography.caption)
                .foregroundColor(DesignSystem.ColorToken.muted)

            dailyList(report)
        }
    }

    private func dailyChart(_ report: SalesReport) -> some View {
        Chart {
            ForEach(report.dailySeries) { point in
                LineMark(x: .value("chartDate", point.date), y: .value("chartAmount", MoneyHelper.toChartDouble(point.net)))
                    .foregroundStyle(DesignSystem.ChartColor.primary)
                AreaMark(x: .value("chartDate", point.date), y: .value("chartAmount", MoneyHelper.toChartDouble(point.net)))
                    .foregroundStyle(DesignSystem.ChartColor.primary.opacity(0.1))
            }
            if let selected = viewModel.selectedDay,
               let point = report.dailySeries.first(where: { $0.date == selected }) {
                RuleMark(x: .value("chartSelected", selected))
                    .foregroundStyle(DesignSystem.ColorToken.muted.opacity(0.3))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 3]))
                PointMark(x: .value("chartDate", selected), y: .value("chartAmount", MoneyHelper.toChartDouble(point.net)))
                    .foregroundStyle(DesignSystem.ChartColor.primary)
                    .symbolSize(100)
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .day, count: max(1, (report.dailySeries.count + 3) / 4))) { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.month().day())
            }
        }
        .chartYAxis { AxisMarks(position: .leading) }
        .frame(height: 180)
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onTapGesture { location in
                        guard let plotFrame = proxy.plotFrame else { return }
                        let x = location.x - geometry[plotFrame].origin.x
                        guard let date: Date = proxy.value(atX: x) else { return }
                        let nearest = report.dailySeries.min {
                            abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date))
                        }
                        if let nearest { viewModel.selectDay(nearest.date) }
                    }
            }
        }
    }

    private func dailyList(_ report: SalesReport) -> some View {
        let rows = report.daily.filter { $0.count > 0 }.reversed()
        return ScrollViewReader { scrollProxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(rows)) { row in
                        HStack {
                            Text(DateFormatter.dateWithWeekday.string(from: row.date))
                                .font(DesignSystem.Typography.body)
                            Text("salesCountUnit \(row.count)")
                                .font(DesignSystem.Typography.caption)
                                .foregroundColor(DesignSystem.ColorToken.muted)
                            Spacer()
                            Text(money(row.net)).font(DesignSystem.Typography.body)
                        }
                        .padding(.vertical, DesignSystem.Spacing.xs)
                        .padding(.horizontal, DesignSystem.Spacing.xs)
                        .background(viewModel.selectedDay == row.date ? DesignSystem.ColorToken.quietFill : Color.clear)
                        .cornerRadius(DesignSystem.Radius.sm)
                        .contentShape(Rectangle())
                        .onTapGesture { viewModel.selectDay(row.date) }
                        .id(row.date)
                    }
                }
            }
            .frame(maxHeight: 233)
            .onChange(of: viewModel.selectedDay) { _, day in
                guard let day else { return }
                withAnimation(.easeInOut(duration: 0.3)) { scrollProxy.scrollTo(day, anchor: .center) }
            }
        }
    }

    // MARK: - ④ 熱門時段

    private func hourCard(_ report: SalesReport) -> some View {
        card {
            cardTitle("salesHourDistribution")

            if let peak = report.peakHour, let first = report.hourly.first?.hour, let last = report.hourly.last?.hour {
                let rows = (first...last).map { hour in
                    report.hourly.first { $0.hour == hour } ?? HourRow(hour: hour, count: 0, amount: 0)
                }
                // 熱門時段放在標題下方
                VStack(alignment: .leading, spacing: 2) {
                    Text("salesPeakHours")
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.ColorToken.muted)
                    Text("\(hourText(peak.hour))–\(hourText(peak.hour + 1))")
                        .font(DesignSystem.Typography.title2)
                    HStack(spacing: 0) {
                        Text("\(money(peak.amount))・\(String.localized("salesCountUnit \(peak.count)"))")
                        if let days = viewModel.currentTimeRange?.dayCount(now: viewModel.now()), days > 1 {
                            Text("salesPeakDaysTotal \(days)")
                        }
                    }
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.ColorToken.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                hourChart(rows, peakHour: peak.hour)

                Text("salesActiveHours \(report.hourly.count)")
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.ColorToken.muted)

                hourList(report)
            }
        }
    }

    /// 時段多時圖上只標每 3 小時與熱門時段（熱門時段粗體；緊鄰它的整點讓位，免得黏在一起），
    /// 完整時間在下方清單；8 個以內全部標示
    private func shouldLabel(hour: Int, count: Int, peakHour: Int) -> Bool {
        count <= 8 || hour == peakHour || (hour % 3 == 0 && abs(hour - peakHour) > 1)
    }

    private func hourChart(_ rows: [HourRow], peakHour: Int) -> some View {
        Chart(rows) { row in
            BarMark(x: .value("chartTime", hourText(row.hour)), y: .value("chartAmount", MoneyHelper.toChartDouble(row.amount)))
                .foregroundStyle(
                    viewModel.selectedHour == nil || viewModel.selectedHour == row.hour
                        ? DesignSystem.ChartColor.primary
                        : DesignSystem.ChartColor.primary.opacity(0.3)
                )
        }
        .chartXAxis {
            AxisMarks(values: rows.map { hourText($0.hour) }) { value in
                if let label = value.as(String.self), let hour = Int(label.prefix(2)),
                   shouldLabel(hour: hour, count: rows.count, peakHour: peakHour) {
                    AxisValueLabel {
                        Text(String(label.prefix(2)))
                            .fontWeight(hour == peakHour ? .bold : .regular)
                    }
                }
            }
        }
        .chartYAxis { AxisMarks(position: .leading) }
        // 兩端留白，第一個與最後一個時段的標籤才不會被截成「…」
        .chartXScale(range: .plotDimension(padding: 10))
        .frame(height: 160)
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onTapGesture { location in
                        guard let plotFrame = proxy.plotFrame else { return }
                        let x = location.x - geometry[plotFrame].origin.x
                        let nearest = rows.min {
                            abs((proxy.position(forX: hourText($0.hour)) ?? .infinity) - x)
                                < abs((proxy.position(forX: hourText($1.hour)) ?? .infinity) - x)
                        }
                        if let nearest { viewModel.selectHour(nearest.hour) }
                    }
            }
        }
    }

    private func hourList(_ report: SalesReport) -> some View {
        ScrollViewReader { scrollProxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(report.hourly) { row in
                        HStack {
                            Text(hourText(row.hour)).font(DesignSystem.Typography.body)
                            Text("salesCountUnit \(row.count)")
                                .font(DesignSystem.Typography.caption)
                                .foregroundColor(DesignSystem.ColorToken.muted)
                            Spacer()
                            Text(money(row.amount)).font(DesignSystem.Typography.body)
                        }
                        .padding(.vertical, DesignSystem.Spacing.xs)
                        .padding(.horizontal, DesignSystem.Spacing.xs)
                        .background(viewModel.selectedHour == row.hour ? DesignSystem.ColorToken.quietFill : Color.clear)
                        .cornerRadius(DesignSystem.Radius.sm)
                        .contentShape(Rectangle())
                        .onTapGesture { viewModel.selectHour(row.hour) }
                        .id(row.hour)
                    }
                }
            }
            .frame(maxHeight: 233)
            .onChange(of: viewModel.selectedHour) { _, hour in
                guard let hour else { return }
                withAnimation(.easeInOut(duration: 0.3)) { scrollProxy.scrollTo(hour, anchor: .center) }
            }
        }
    }
}
