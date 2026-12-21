//
//  ReportsView.swift
//  Tilli
//
//  Created by Peiyun.
//

import SwiftUI

struct ReportsView: View {

    @ObservedObject var viewModel: ReportsViewModel
    @EnvironmentObject private var membershipStore: MembershipStore
    @EnvironmentObject private var adPasses: AdPassStore
    @StateObject private var adPrompt = AdPromptViewModel()

    @Binding var showingShareSheet: Bool
    @Binding var selectedTransaction: TransactionModel?

    var body: some View {
        let event = viewModel.event
        let timeRange = viewModel.timeRange
        VStack(spacing: 0) {
            ReportTimeRangeSelector(event: event, now: viewModel.now(), selectedRange: $viewModel.timeRange)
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

                memberOnly(.productPerformance) {
                    ProductPerformanceView(
                        viewModel: viewModel.productPerformanceViewModel,
                        event: event,
                        timeRange: timeRange
                    )
                }
                .tag(ReportsTab.performance)

                memberOnly(.salesAnalytics) {
                    SalesAnalyticsView(
                        viewModel: viewModel.salesAnalyticsViewModel,
                        event: event,
                        timeRange: timeRange
                    )
                }
                .tag(ReportsTab.analytics)
            }
            .tabViewStyle(PageTabViewStyle(indexDisplayMode: .never))
        }
        .background(DesignSystem.ColorToken.paper)
        .onAppear {
            viewModel.reloadAllData()
        }
        .membershipPaywall(adPrompt)
        // 滑到別的分頁就不再等廣告
        .onChange(of: viewModel.selectedTab) { adPrompt.cancelWaiting() }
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

    /// 需要會員的分頁：非會員顯示說明，時間範圍與分頁切換照常可用；看完廣告顯示內容與剩餘時間，時間到回到說明
    @ViewBuilder
    private func memberOnly<Content: View>(_ feature: MembershipFeature, @ViewBuilder content: () -> Content) -> some View {
        if membershipStore.access(passes: adPasses).isAllowed(feature) {
            VStack(spacing: 0) {
                AdPassRemainingLabel(feature: feature)
                content()
            }
        } else {
            MembershipLockedView(feature: feature, isLoadingAd: adPrompt.isBusy(feature),
                                 onWatchAd: { adPrompt.start(feature) },
                                 onJoin: { adPrompt.showPaywall(feature) })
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
