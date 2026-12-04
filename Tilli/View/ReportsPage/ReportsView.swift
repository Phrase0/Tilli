//
//  ReportsView.swift
//  Tilli
//
//  Created by Peiyun.
//

import SwiftUI

struct ReportsView: View {

    let event: EventModel

    @ObservedObject var viewModel: ReportsViewModel

    @State private var timeRange: ReportTimeRange
    @Binding var showingShareSheet: Bool
    @Binding var selectedTransaction: TransactionModel?

    init(event: EventModel, viewModel: ReportsViewModel, showingShareSheet: Binding<Bool>, selectedTransaction: Binding<TransactionModel?>) {
        self.event = event
        self.viewModel = viewModel
        self._timeRange = State(initialValue: ReportTimeRange(event: event, now: Date()))
        self._showingShareSheet = showingShareSheet
        self._selectedTransaction = selectedTransaction
    }

    var body: some View {
        VStack(spacing: 0) {
            ReportTimeRangeSelector(event: event, selectedRange: $timeRange)
                .padding(.horizontal, DesignSystem.Spacing.md)
                .padding(.top, DesignSystem.Spacing.xs)

            segmentedControl

            TabView(selection: $viewModel.selectedTab) {
                TransactionHistoryView(
                    transactionViewModel: viewModel.transactionViewModel,
                    event: event,
                    timeRange: timeRange,
                    selectedTransaction: $selectedTransaction
                )
                .tag(ReportsTab.transactions)

                ProductPerformanceView(
                    viewModel: viewModel.productPerformanceViewModel,
                    event: event,
                    timeRange: timeRange
                )
                .tag(ReportsTab.performance)

                SalesAnalyticsView(
                    viewModel: viewModel.salesAnalyticsViewModel,
                    event: event,
                    timeRange: timeRange
                )
                .tag(ReportsTab.analytics)
            }
            .tabViewStyle(PageTabViewStyle(indexDisplayMode: .never))
        }
        .background(DesignSystem.ColorToken.paper)
        .onAppear {
            viewModel.reloadAllData(timeRange: timeRange)
        }
        .onChange(of: timeRange.type) {
            viewModel.loadAllData(timeRange: timeRange)
        }
        .onChange(of: timeRange.customStart) {
            if timeRange.type == .custom {
                viewModel.loadAllData(timeRange: timeRange)
            }
        }
        .onChange(of: timeRange.customEnd) {
            if timeRange.type == .custom {
                viewModel.loadAllData(timeRange: timeRange)
            }
        }
        .shareSheet(
            isPresented: $showingShareSheet,
            activityItems: { viewModel.currentShareItems },
            excludedTypes: UIActivity.ActivityType.defaultExcludedTypes,
            onComplete: { completed in
                if completed {
                    viewModel.handleExportSuccess()
                }
            }
        )
        .alert("reportsExportSuccess", isPresented: $viewModel.showingExportSuccessAlert) {
            Button("commonConfirm") { }
        } message: {
            Text("reportsExportSuccessMessage")
        }
        .alert("exportFailedTitle", isPresented: $viewModel.showingExportFailed) {
            Button("commonConfirm") { }
        } message: {
            // 無法產生 Excel 檔案，請再試一次
            Text("exportFailedMessage")
        }
    }

    // MARK: - Segmented Control

    private var segmentedControl: some View {
        Picker("", selection: $viewModel.selectedTab) {
            // 交易明細
            Text("reportsTransactionTab").tag(ReportsTab.transactions)
            // 產品績效
            Text("reportsPerformanceTab").tag(ReportsTab.performance)
            // 銷售分析
            Text("reportsAnalyticsTab").tag(ReportsTab.analytics)
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, DesignSystem.Spacing.md)
        .padding(.vertical, DesignSystem.Spacing.sm)
    }
}
