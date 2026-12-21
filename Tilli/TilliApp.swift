//
//  TilliApp.swift
//  Tilli
//
//  Created by Peiyun on 2025/4/22.
//

import SwiftUI
import FirebaseCore

@main
struct TilliApp: App {
    @StateObject private var eventDataManager = EventRepository()
    @StateObject private var ledgerWriter = LedgerWriter()
    @StateObject private var eventDuplicator = EventDuplicator()
    @StateObject private var transactionDataManager = TransactionRepository()
    @StateObject private var productRepository = ProductRepository()
    @StateObject private var bundleRepository = BundleRepository()
    @StateObject private var inventoryChangeRepository = InventoryChangeRepository()
    @StateObject private var qRCodeDataManager = QRCodeRepository()
    @StateObject private var membershipStore = MembershipStore()
    @StateObject private var adPasses = AdPassStore()
    @StateObject private var adPlayer = RewardedAdPlayer()

    @Environment(\.scenePhase) private var scenePhase

    /// 跑測試時不連 App Store（測試的宿主也是這個 App）
    private static let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    /// 實機測試用：改成 true、用 Debug 建置執行，第一次開啟會匯入大量假資料（單日、多日、永久、美金、空場次；
    /// 含補記帳、作廢、超賣、改價、下架、收款碼改名與刪除）。已有「【範例】」場次就不會重複匯入。
    /// 只有 Debug 建置有效；測完改回 false。
    private static let seedSampleData = true

    @AppStorage("selectedLanguage") private var selectedLanguage = "zh-Hant"
    /// 從其他 App 點開的 .tilli（冷啟動也會經過 onOpenURL）
    @StateObject private var openedFile = OpenedFileViewModel()

    init() {
        FirebaseApp.configure()
        // 帳號代碼同步：整個 App 的備份只能還原到同一個 Apple ID 的手機
        AccountIdentity.startSync()

        // List/Form 底層是 UITableView，拖曳排序時「被搬走留下的空位」那一格
        // 系統會用 UITableView/UITableViewCell 預設的白色背景畫，不吃
        // .listRowBackground(Color.clear)。這裡把底層背景全域設透明，
        // 讓 .scrollContentBackground(.hidden) 搭配的自訂背景在拖曳中也能正確透出。
        UITableView.appearance().backgroundColor = .clear
        UITableViewCell.appearance().backgroundColor = .clear
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environment(\.locale, Locale(identifier: selectedLanguage))
                .environmentObject(eventDataManager)
                .environmentObject(transactionDataManager)
                .environmentObject(ledgerWriter)
                .environmentObject(eventDuplicator)
                .environmentObject(productRepository)
                .environmentObject(bundleRepository)
                .environmentObject(inventoryChangeRepository)
                .environmentObject(qRCodeDataManager)
                .environmentObject(membershipStore)
                .environmentObject(adPasses)
                .environmentObject(adPlayer)
                .task {
                    if !Self.isRunningTests { await membershipStore.start() }
                }
                .task { await eventDataManager.purgeExpiredDeletedEvents() }
                .task {
                    #if DEBUG
                    // 跑測試時不匯入（測試的宿主也是這個 App）
                    if Self.seedSampleData, ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
                        await SampleDataSeeder.seedIfNeeded(
                            eventRepository: eventDataManager,
                            ledgerWriter: ledgerWriter,
                            productRepository: productRepository,
                            bundleRepository: bundleRepository,
                            qrCodeRepository: qRCodeDataManager
                        )
                    }
                    #endif
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .background { AutoBackupScheduler.runInBackgroundTask() }
                    if phase == .active, !Self.isRunningTests { Task { await membershipStore.refreshStatus() } }
                }
                .onOpenURL { url in Task { await openedFile.open(url) } }
                // 讀檔與解碼中（大檔要一段時間）
                .overlay {
                    if openedFile.isOpening {
                        ProgressView()
                            .padding(DesignSystem.Spacing.lg)
                            .background(DesignSystem.ColorToken.cardSurface)
                            .clipShape(RoundedRectangle(cornerRadius: DesignSystem.Radius.md))
                    }
                }
                .sheet(item: $openedFile.importRequest) { request in
                    ImportFlowView(request: request)
                        .environment(\.locale, Locale(identifier: selectedLanguage))
                }
                // 檔案無法讀取
                .alert("importErrorUnreadable", isPresented: $openedFile.showUnreadableAlert) {
                    Button("commonOK", role: .cancel) { }
                }
        }
    }
}


