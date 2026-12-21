//
//  TestHelpers.swift
//  TilliTests
//
//  Created by Peiyun on 2025/9/12.
//

import Foundation
import CoreData
import XCTest
import SwiftUI
@testable import Tilli

extension EventModel {
    static func mock(
        id: UUID = UUID(),
        title: String = "測試場次",
        startDate: Date = Date(),
        endDate: Date? = nil,
        dateType: EventDateType = .single,
        createdAt: Date = Date(),
        currency: String = "TWD",
        discounts: [DiscountModel] = []
    ) -> EventModel {
        EventModel(
            id: id,
            title: title,
            startDate: startDate,
            endDate: endDate,
            dateType: dateType,
            createdAt: createdAt,
            currency: currency,
            discounts: discounts
        )
    }
}

extension ProductModel {
    static func mock(
        id: UUID = UUID(),
        eventId: UUID = UUID(),
        name: String = "測試商品",
        price: Decimal = 100,
        stock: Int = 10,
        categoryId: UUID = UUID(),
        imageData: Data? = nil,
        isDisabled: Bool = false,
        createdAt: Date = Date()
    ) -> ProductModel {
        ProductModel(
            id: id,
            eventId: eventId,
            name: name,
            price: price,
            stock: stock,
            categoryId: categoryId,
            imageData: imageData,
            isDisabled: isDisabled,
            createdAt: createdAt
        )
    }
}

extension CategoryModel {
    static func mock(
        id: UUID = UUID(),
        name: String = "測試類別",
        isDisabled: Bool = false,
        sortOrder: Int = 0
    ) -> CategoryModel {
        CategoryModel(
            id: id,
            name: name,
            isDisabled: isDisabled,
            sortOrder: sortOrder
        )
    }
}

extension SummaryItemModel {
    static func mock(
        id: UUID = UUID(),
        productId: UUID = UUID(),
        name: String = "測試商品",
        price: Decimal = 100,
        categoryId: UUID = UUID(),
        category: String = "測試類別",
        quantity: Int = 1,
        timestamp: Date = Date(),
        bundleId: UUID? = nil,
        bundleName: String? = nil,
        bundleDiscount: Decimal = 0,
        bundleKind: BundleKind? = nil,
        bundleGroupCount: Int? = nil
    ) -> SummaryItemModel {
        SummaryItemModel(
            id: id,
            productId: productId,
            name: name,
            price: price,
            categoryId: categoryId,
            category: category,
            quantity: quantity,
            timestamp: timestamp,
            bundleId: bundleId,
            bundleName: bundleName,
            bundleDiscount: bundleDiscount,
            bundleKind: bundleKind,
            bundleGroupCount: bundleGroupCount
        )
    }
}

extension TransactionModel {
    static func mock(
        id: UUID = UUID(),
        eventId: UUID = UUID(),
        eventTitle: String = "測試場次",
        currency: String = "TWD",
        items: [SummaryItemModel] = [],
        totalAmount: Decimal = 0,
        paymentMethod: PaymentMethod = .cash,
        timestamp: Date = Date(),
        occurredAt: Date? = nil,
        appliedDiscounts: [AppliedDiscount] = []
    ) -> TransactionModel {
        TransactionModel(
            id: id,
            eventId: eventId,
            eventTitle: eventTitle,
            currency: currency,
            items: items,
            totalAmount: totalAmount,
            paymentMethod: paymentMethod,
            timestamp: timestamp,
            occurredAt: occurredAt,
            appliedDiscounts: appliedDiscounts
        )
    }
}

extension DiscountModel {
    /// 百分比折扣：`value` 是折掉的百分比（10 = 打九折）
    static func percentage(_ value: Decimal, id: UUID = UUID()) -> DiscountModel {
        DiscountModel(id: id, type: .percentage, value: value)
    }

    /// 定額折扣：`value` 是折抵的金額
    static func amount(_ value: Decimal, id: UUID = UUID()) -> DiscountModel {
        DiscountModel(id: id, type: .amount, value: value)
    }
}

// MARK: - CoreData

enum TestStore {
    /// 每次呼叫都建立一個獨立的 in-memory container，測試之間不互相污染
    /// 也把帳號代碼設成「沒開 iCloud 雲碟」：測試不讀寫模擬器真的 iCloud 鍵值儲存（要代碼的測試自己設）
    static func makeInMemoryContainer() -> NSPersistentContainer {
        AccountIdentity.override = []
        return PersistenceController(inMemory: true).container
    }

    /// 用來測「查詢失敗」：回傳的 container 與 `store` 共用同一個儲存區，
    /// 但 `viewContext` 是 `FetchFailingContext`，`shouldFail` 為 true 的查詢會 throw
    static func makeFetchFailingContainer(
        sharing store: NSPersistentContainer
    ) -> (container: NSPersistentContainer, context: FetchFailingContext) {
        let context = FetchFailingContext(concurrencyType: .mainQueueConcurrencyType)
        context.persistentStoreCoordinator = store.persistentStoreCoordinator
        return (ContextOverridingContainer(sharing: store, viewContext: context), context)
    }
}

extension EventDataSource {
    /// 接上 `container` 的各 Repository 並載入一次（場次工作區 `onAppear` 做的事）
    static func attached(_ event: EventModel, container: NSPersistentContainer) -> EventDataSource {
        let dataSource = EventDataSource(event: event)
        dataSource.attach(
            eventRepository: EventRepository(container: container),
            productRepository: ProductRepository(container: container),
            transactionRepository: TransactionRepository(container: container),
            inventoryChangeRepository: InventoryChangeRepository(container: container),
            bundleRepository: BundleRepository(container: container)
        )
        return dataSource
    }
}

/// 符合 `shouldFail` 的查詢一律 throw，其餘照常
final class FetchFailingContext: NSManagedObjectContext {
    var shouldFail: (NSFetchRequest<NSFetchRequestResult>) -> Bool = { _ in false }

    override func __execute(_ request: NSFetchRequest<NSFetchRequestResult>) throws -> [Any] {
        if shouldFail(request) {
            throw NSError(domain: "TilliTests.FetchFailingContext", code: 1)
        }
        return try super.__execute(request)
    }
}

/// `viewContext` 換成指定 context 的 container（只給 Repository 拿 context 用，不另外載入儲存區）
final class ContextOverridingContainer: NSPersistentContainer {
    private let overriddenContext: NSManagedObjectContext

    init(sharing store: NSPersistentContainer, viewContext: NSManagedObjectContext) {
        overriddenContext = viewContext
        super.init(name: store.name, managedObjectModel: store.managedObjectModel)
    }

    override var viewContext: NSManagedObjectContext { overriddenContext }
}

extension AppliedDiscount {
    static func mock(
        discountId: UUID = UUID(),
        type: DiscountType = .amount,
        value: Decimal = 10,
        amount: Decimal = 10
    ) -> AppliedDiscount {
        AppliedDiscount(discountId: discountId, type: type, value: value, amount: amount)
    }
}

extension BundleModel {
    static func mock(
        id: UUID = UUID(),
        name: String = "測試套餐",
        price: Decimal = 100,
        mode: BundleMode = .fixed,
        productIds: [UUID] = [UUID(), UUID()],
        isDisabled: Bool = false,
        createdAt: Date = Date(timeIntervalSince1970: 1_000),
        sortOrder: Int = 0
    ) -> BundleModel {
        BundleModel(
            id: id, name: name, price: price, mode: mode, productIds: productIds,
            isDisabled: isDisabled, createdAt: createdAt, sortOrder: sortOrder
        )
    }

    /// 固定套餐（成員全拿）
    static func fixedMock(
        id: UUID = UUID(),
        name: String = "固定套餐",
        price: Decimal = 100,
        productIds: [UUID] = [UUID(), UUID()]
    ) -> BundleModel {
        mock(id: id, name: name, price: price, mode: .fixed, productIds: productIds)
    }

    /// 任選組合（從候選中選 count 個）
    static func comboMock(
        id: UUID = UUID(),
        name: String = "任選組合",
        price: Decimal = 100,
        count: Int = 2,
        productIds: [UUID] = [UUID(), UUID(), UUID()]
    ) -> BundleModel {
        mock(id: id, name: name, price: price, mode: .chooseAny(count: count), productIds: productIds)
    }
}

extension CDEventEntity {
    /// 測試 fixture：直接建這個場次的 `CDBundleEntity`（不存檔；場次已刪除時標成跟著場次一起刪除）
    @discardableResult
    func insertBundles(_ bundles: [BundleModel]) -> [CDBundleEntity] {
        guard let context = managedObjectContext else { return [] }
        return bundles.map { bundle in
            let entity = CDBundleEntity.make(from: bundle, eventId: id, in: context)
            if let deletedAt {
                entity.deletedAt = deletedAt
                entity.deletedWithEvent = true
            }
            return entity
        }
    }

    /// 這個場次的套餐（含已刪除），依顯示順序
    func storedBundles(includeDeleted: Bool = false) throws -> [BundleModel] {
        guard let context = managedObjectContext else { return [] }
        return try context.fetchBundleEntities(forEventId: id, includeDeleted: includeDeleted)
            .map { $0.toModel() }.sortedForDisplay()
    }
}

extension CDEventEntity {
    /// 測試 fixture：把這個場次的套餐全部從 context 拿掉（不存檔）
    func removeAllBundles() throws {
        guard let context = managedObjectContext else { return }
        for entity in try context.fetchBundleEntities(forEventId: id, includeDeleted: true) {
            context.delete(entity)
        }
    }
}

extension ReportsViewModel {
    /// 等進報表頁時在背景預先算的分頁算完
    func waitForPrefetch() async {
        await prefetchTask?.value
    }
}

// MARK: - 會員功能

extension FeatureAccess {
    /// 會員：全部放行
    static let allowAll = FeatureAccess(isAllowed: { _ in true })
    /// 非會員：全部拒絕
    static let denyAll = FeatureAccess.denied
}

/// 記下哪些功能的通行被用掉
final class PassUseRecorder {
    private(set) var used: [MembershipFeature] = []

    /// 全部放行，或只放行指定的功能
    func access(allowing allowed: Set<MembershipFeature> = Set(MembershipFeature.allCases)) -> FeatureAccess {
        FeatureAccess(isAllowed: { allowed.contains($0) }, consume: { self.used.append($0) })
    }
}

/// 假的廣告來源：直接指定載不載得到、播完的結果；`isLoadStuck`／`isPlayStuck` 讓它停在半路
@MainActor
final class FakeRewardedAdSource: RewardedAdSource {
    var canLoad = true
    var playResult: AdPlayResult = .earned
    var isLoadStuck = false
    var isPlayStuck = false
    private(set) var loads: [AdFormat] = []
    private(set) var plays: [AdFormat] = []

    func load(_ format: AdFormat) async -> Bool {
        loads.append(format)
        while isLoadStuck { await Task.yield() }
        return canLoad
    }

    func play(_ format: AdFormat) async -> AdPlayResult {
        plays.append(format)
        while isPlayStuck { await Task.yield() }
        return playResult
    }
}

extension View {
    /// App 一定會給的會員狀態、通行與廣告播放器；測試用假來源，不碰 App Store 與廣告平台
    @MainActor
    func membershipEnvironment() -> some View {
        environmentObject(MembershipStore(status: .none, source: FakeSubscriptionSource()))
            .environmentObject(AdPassStore())
            .environmentObject(RewardedAdPlayer(source: FakeRewardedAdSource(), tracking: FakeTrackingPermission(), isOnline: { true }))
    }
}

/// 用手推進的時間：`sleep` 等到推進夠了才回來，測試不用真的等
@MainActor
final class ManualClock {
    private var now: Duration = .zero
    private var sleepers: [(until: Duration, continuation: CheckedContinuation<Void, Never>)] = []

    func sleep(_ duration: Duration) async {
        await withCheckedContinuation { sleepers.append((now + duration, $0)) }
    }

    /// 一次推進一秒，讓每一秒之後的工作都跑完
    func advance(seconds: Int) async {
        for _ in 0..<seconds {
            now += .seconds(1)
            wake { $0 <= now }
            await settle()
        }
    }

    /// 測試結束時放掉還在等的
    func finish() { wake { _ in true } }

    private func wake(_ isDue: (Duration) -> Bool) {
        let due = sleepers.filter { isDue($0.until) }
        sleepers.removeAll { isDue($0.until) }
        due.forEach { $0.continuation.resume() }
    }
}

/// 讓已經排進來的工作跑完
@MainActor
func settle() async {
    for _ in 0..<50 { await Task.yield() }
}

@MainActor
final class FakeTrackingPermission: TrackingPermission {
    var isDecided = false
    private(set) var requestCount = 0

    func request() async {
        requestCount += 1
        isDecided = true
    }
}

/// 假的訂閱來源：直接指定 App Store 會回什麼
@MainActor
final class FakeSubscriptionSource: SubscriptionSource {
    var active: EntitlementSnapshot?
    var detail: SubscriptionLookup = .neverSubscribed
    /// true = 續訂細節一直查不完
    var isDetailStuck = false
    var availablePlans: [PaywallPlan] = []
    var canUseIntroOffer = false
    var purchaseResponse: PurchaseResponse = .failed
    var syncSucceeds = true

    private let (stream, continuation) = AsyncStream<EntitlementSnapshot>.makeStream()

    func activeSubscription() async -> EntitlementSnapshot? { active }
    func renewalDetail() async -> SubscriptionLookup {
        while isDetailStuck, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(20)) }
        return detail
    }
    func plans() async -> [PaywallPlan] { availablePlans }
    func isIntroOfferEligible() async -> Bool { canUseIntroOffer }
    func purchase(planId: String) async -> PurchaseResponse { purchaseResponse }
    func sync() async -> Bool { syncSucceeds }
    func changes() -> AsyncStream<EntitlementSnapshot> { stream }
    func showManageSubscriptions() async {}
    func presentOfferCodeRedeemSheet() async {}

    /// App 開著時 App Store 送來一筆訂閱變動
    func send(_ snapshot: EntitlementSnapshot) { continuation.yield(snapshot) }
}

extension EntitlementSnapshot {
    static func mock(until expiration: Date, isInTrial: Bool = false, willAutoRenew: Bool = true,
                     phase: RenewalPhase = .subscribed) -> EntitlementSnapshot {
        EntitlementSnapshot(expiration: expiration, isInTrial: isInTrial, willAutoRenew: willAutoRenew, phase: phase)
    }
}

extension PaywallPlan {
    static let mockMonthly = PaywallPlan(id: MembershipProductID.monthly, period: .month, displayPrice: "$90", price: 90, priceFormat: twd)
    static let mockYearly = PaywallPlan(id: MembershipProductID.yearly, period: .year, displayPrice: "$790", price: 790, priceFormat: twd)
    private static let twd = Decimal.FormatStyle.Currency(code: "TWD", locale: Locale(identifier: "zh_TW"))
}

/// 只能在模擬器跑的測試：在實機上略過
func skipOnDevice(_ reason: String) throws {
    #if !targetEnvironment(simulator)
    throw XCTSkip(reason)
    #endif
}
