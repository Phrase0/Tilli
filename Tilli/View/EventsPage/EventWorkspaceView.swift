//
//  EventWorkspaceView.swift
//  Tilli
//
//  Created by Peiyun on 2026/9/5.
//

import SwiftUI

/// 場次工作區的三個分頁。
enum WorkspaceTab: Hashable {
    case inventory
    case pos
    case reports
}

/// 場次工作區：管理商品 / 開始收銀 / 查看分析 三個分頁並存
///
/// 三個子頁的 ViewModel 由這裡統一持有，以建構子參數傳給子頁，子頁用 @ObservedObject 接收。
/// nav bar 的 title / toolbar 也統一由容器層宣告，依 selectedTab 切換右上角內容，
/// 避免三個子頁各自宣告 toolbar 在切換分頁時互相殘留。
struct EventWorkspaceView: View {
    let event: EventModel

    // 三個分頁共用的單一資料源
    @StateObject private var dataSource: EventDataSource

    @EnvironmentObject private var eventRepository: EventRepository
    @EnvironmentObject private var productRepository: ProductRepository
    @EnvironmentObject private var transactionRepository: TransactionRepository
    @EnvironmentObject private var inventoryChangeRepository: InventoryChangeRepository
    @EnvironmentObject private var qrCodeRepository: QRCodeRepository
    @Environment(\.dismiss) private var dismiss

    @State private var selectedTab: WorkspaceTab
    @StateObject private var inventoryVM: InventoryViewModel
    @StateObject private var posVM: POSViewModel
    @StateObject private var reportsVM: ReportsViewModel

    // 匯出用的 share sheet 呈現狀態：匯出動作(Menu)在容器的 toolbar，
    // 所以呈現狀態也由容器持有，透過 Binding 傳給子頁。
    @State private var inventoryShowShareSheet = false
    @State private var reportsShowingShareSheet = false

    // 商品新增/編輯表單的導航目標，由容器持有並在這裡宣告 navigationDestination，
    // 子頁只透過 Binding 決定要不要開表單。
    @State private var inventoryFormTarget: InventoryFormTarget?
    // 交易明細頁的導航目標，理由同上（查看分析 → 交易紀錄卡片）
    @State private var selectedTransaction: TransactionModel?
    // 管理商品的排序畫面：「排序」按鈕在容器的 toolbar，呈現狀態也由容器持有
    @State private var isReordering = false
    // 改價提醒「重新匯出」打開的匯出畫面
    @State private var reexportingEvent: EventModel?

    init(event: EventModel, initialTab: WorkspaceTab) {
        self.event = event
        _selectedTab = State(initialValue: initialTab)

        // 四者共用同一個 EventDataSource 實例
        let source = EventDataSource(event: event)
        _dataSource = StateObject(wrappedValue: source)
        _inventoryVM = StateObject(wrappedValue: InventoryViewModel(dataSource: source))
        _posVM = StateObject(wrappedValue: POSViewModel(dataSource: source))
        _reportsVM = StateObject(wrappedValue: ReportsViewModel(dataSource: source))
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            InventoryView(
                event: event,
                viewModel: inventoryVM,
                showShareSheet: $inventoryShowShareSheet,
                formTarget: $inventoryFormTarget
            )
                .tabItem {
                    Image(systemName: "shippingbox")
                    // 管理商品
                    Text(String.localized("workspaceInventoryButton"))
                }
                .tag(WorkspaceTab.inventory)

            POSView(viewModel: posVM)
                .tabItem {
                    Image(systemName: "dollarsign.circle")
                    // 開始收銀
                    Text(String.localized("workspacePosButton"))
                }
                .tag(WorkspaceTab.pos)

            ReportsView(
                event: event,
                viewModel: reportsVM,
                showingShareSheet: $reportsShowingShareSheet,
                selectedTransaction: $selectedTransaction
            )
                .tabItem {
                    Image(systemName: "chart.bar")
                    // 查看分析
                    Text(String.localized("workspaceReportsButton"))
                }
                .tag(WorkspaceTab.reports)
        }
        .onAppear {
            // Repository 走 @EnvironmentObject，在 init 取不到，這裡注入後立即載入
            dataSource.attach(
                eventRepository: eventRepository,
                productRepository: productRepository,
                transactionRepository: transactionRepository,
                inventoryChangeRepository: inventoryChangeRepository,
                qrCodeRepository: qrCodeRepository
            )
            // 從商品／套餐表單返回：表單已關閉，顯示待處理的改價提醒
            inventoryVM.presentPendingRepriceReminder()
        }
        .onChange(of: inventoryFormTarget) {
            if inventoryFormTarget == nil { inventoryVM.presentPendingRepriceReminder() }
        }
        // 這個場次已和其他手機共用，對方手機上還是舊價格。要現在重新傳給對方嗎？
        .alert("repriceReminderMessage", isPresented: $inventoryVM.showsRepriceReminder) {
            // 重新匯出
            Button("repriceReminderExport") { reexportingEvent = dataSource.event }
            // 稍後
            Button("repriceReminderLater", role: .cancel) { }
        }
        .sheet(item: $reexportingEvent) { event in
            ExportEventView(event: event, qrCodes: qrCodeRepository.qrCodes)
        }
        .onChange(of: dataSource.isEventDeleted) {
            // 場次被刪除 → 整個工作區退回上一頁
            if dataSource.isEventDeleted { dismiss() }
        }
        .navigationTitle(dataSource.event.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                trailingToolbarContent
            }
        }
        .navigationDestination(item: $inventoryFormTarget) { target in
            switch target {
            case .new:
                AddNewProductView(event: event, onSave: {
                    inventoryVM.loadData()
                }, onRepriceReminder: { inventoryVM.noteRepriceSaved() })
            case .edit(let product):
                AddNewProductView(event: event, productToEdit: product, onSave: {
                    inventoryVM.loadData()
                }, onRepriceReminder: { inventoryVM.noteRepriceSaved() })
            // 套餐／組合表單讀 dataSource 的最新快照（現有套餐、商品），不用進場時的 event
            case .newBundle(let kind):
                BundleFormView(kind: kind, event: dataSource.event, products: dataSource.products, onSave: {
                    inventoryVM.loadData()
                }, onRepriceReminder: { inventoryVM.noteRepriceSaved() })
            case .editBundle(let bundle):
                BundleFormView(kind: bundle.kind, editing: bundle, event: dataSource.event, products: dataSource.products, onSave: {
                    inventoryVM.loadData()
                }, onRepriceReminder: { inventoryVM.noteRepriceSaved() })
            }
        }
        // 交易紀錄卡片 → 交易明細頁（讀交易快照與 dataSource 的作廢狀態，可作廢）。
        // 與商品表單同樣用 item 形式：工作區本身是 navigationDestination(item:) 推進來的，
        // 混用 NavigationLink(value:) 會讓明細頁排到工作區下方、工作區被重建。
        // 排序畫面：寫入後管理頁重新載入（收銀頁進入分頁時本來就會重新載入）
        .sheet(isPresented: $isReordering) {
            InventoryReorderView(dataSource: dataSource) {
                inventoryVM.loadData()
            }
        }
        .navigationDestination(item: $selectedTransaction) { transaction in
            TransactionDetailView(transaction: transaction, dataSource: dataSource)
        }
    }

    // MARK: - 右上角 toolbar（依 selectedTab 切換內容）

    @ViewBuilder
    private var trailingToolbarContent: some View {
        switch selectedTab {
        case .inventory:
            HStack(spacing: DesignSystem.Spacing.sm) {
                inventoryReorderButton
                inventoryExportMenu
            }
        case .pos:
            posLayoutToggle
        case .reports:
            reportsExportMenu
        }
    }

    // MARK: - 開始收銀：list/grid 切換

    private var posLayoutToggle: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                posVM.layoutMode = posVM.layoutMode == .list ? .grid : .list
            }
        } label: {
            Image(systemName: posVM.layoutMode == .list ? "square.grid.2x2" : "list.bullet")
        }
    }

    // MARK: - 管理商品：排序

    /// 獨立的「排序」按鈕（不放在選單裡），打開排序畫面
    private var inventoryReorderButton: some View {
        Button {
            isReordering = true
        } label: {
            Image(systemName: "arrow.up.arrow.down")
        }
        // 排序
        .accessibilityLabel(Text("inventoryReorderButton"))
    }

    // MARK: - 管理商品：匯出 Menu

    @ViewBuilder
    private var inventoryExportMenu: some View {
        Menu {
            Button {
                inventoryVM.prepareExport(type: .all)
                inventoryShowShareSheet = true
            } label: {
                // 全部匯出
                Label("inventoryChangeExportAll", systemImage: "square.and.arrow.up.on.square")
            }

            Divider()

            Button {
                inventoryVM.prepareExport(type: .summary)
                inventoryShowShareSheet = true
            } label: {
                // 庫存總覽
                Label("inventoryChangeExportSummary", systemImage: "list.bullet.rectangle")
            }

            Button {
                inventoryVM.prepareExport(type: .detail)
                inventoryShowShareSheet = true
            } label: {
                // 庫存異動明細
                Label("inventoryChangeExportDetail", systemImage: "clock.arrow.circlepath")
            }
        } label: {
            Image(systemName: "square.and.arrow.up")
                .foregroundColor(inventoryVM.isExportDisabled ? DesignSystem.ColorToken.muted : DesignSystem.ColorToken.ink)
        }
        .disabled(inventoryVM.isExportDisabled)
    }

    // MARK: - 查看分析：匯出 Menu

    @ViewBuilder
    private var reportsExportMenu: some View {
        Menu {
            switch reportsVM.selectedTab {
            case .transactions:
                Button {
                    reportsVM.prepareExport(type: .transactionDetail)
                    reportsShowingShareSheet = true
                } label: {
                    // 交易明細
                    Label("reportsExportTransactionDetail", systemImage: "list.clipboard")
                }

            case .performance:
                Button {
                    reportsVM.prepareExport(type: .productPerformanceAll)
                    reportsShowingShareSheet = true
                } label: {
                    // 全部匯出
                    Label("reportsExportAll", systemImage: "square.and.arrow.up.on.square")
                }

                Divider()

                Button {
                    reportsVM.prepareExport(type: .topProducts)
                    reportsShowingShareSheet = true
                } label: {
                    // 熱門商品排行
                    Label("reportsExportTopProducts", systemImage: "chart.bar")
                }

                Button {
                    reportsVM.prepareExport(type: .categoryAnalysis)
                    reportsShowingShareSheet = true
                } label: {
                    // 類別銷售匯總
                    Label("reportsExportCategoryAnalysis", systemImage: "folder")
                }

            case .analytics:
                Button {
                    reportsVM.prepareExport(type: .salesAnalyticsAll)
                    reportsShowingShareSheet = true
                } label: {
                    // 全部匯出
                    Label("reportsExportAll", systemImage: "square.and.arrow.up.on.square")
                }

                Divider()

                Button {
                    reportsVM.prepareExport(type: .hourlyAnalysis)
                    reportsShowingShareSheet = true
                } label: {
                    // 時段銷售分析
                    Label("reportsExportHourlyAnalysis", systemImage: "clock")
                }

                Button {
                    reportsVM.prepareExport(type: .paymentMethod)
                    reportsShowingShareSheet = true
                } label: {
                    // 支付方式分析
                    Label("reportsExportPaymentMethod", systemImage: "creditcard")
                }

                Button {
                    reportsVM.prepareExport(type: .dailyRevenueTrend)
                    reportsShowingShareSheet = true
                } label: {
                    // 日營收趨勢
                    Label("reportsExportDailyRevenue", systemImage: "chart.line.uptrend.xyaxis")
                }

                if event.dateType == .permanent {
                    Button {
                        reportsVM.prepareExport(type: .monthlyRevenueTrend)
                        reportsShowingShareSheet = true
                    } label: {
                        // 月營收趨勢
                        Label("reportsExportMonthlyRevenue", systemImage: "calendar")
                    }
                }
            }
        } label: {
            Image(systemName: "square.and.arrow.up")
                .foregroundColor(
                    reportsVM.isCurrentTabExportDisabled()
                        ? DesignSystem.ColorToken.muted
                        : DesignSystem.ColorToken.ink
                )
        }
        .disabled(reportsVM.isCurrentTabExportDisabled())
    }
}
