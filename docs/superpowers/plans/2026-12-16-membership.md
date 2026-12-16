# 會員收費 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 用 StoreKit 2 做月＋年訂閱，5 項事後查帳／更正功能只有會員能用，「我的」頁改版，並拿掉沒有用的個人資料與舊的假會員開關。

**Architecture:** 會員狀態由純函式 `MembershipStatus.derive` 從一份單純的資料算出；`FeatureGate` 是「哪個功能能不能用」的唯一判斷；`MembershipStore`（`Data/Membership/`）是唯一碰 StoreKit 的地方，以 `environmentObject` 注入。每項會員功能都有兩層：畫面入口顯示付費牆，寫入／匯出路徑再守一次（守衛只拒絕）。結帳本身不經過任何會員判斷。

**Tech Stack:** Swift、SwiftUI、CoreData、StoreKit 2、XCTest。最低 iOS 17.6。

**Spec:** `docs/superpowers/specs/2026-12-16-membership-design.md`（簡稱「設計」）；畫面草稿 `docs/plans/membership-my-page-mockups.html`；範圍決定 `docs/plans/FEATURE_PLAN_V2.md` 第 4 批。

## Global Constraints

- 分支 `feature/Membership`（從 `develop` 開，已在這個分支）。**不經使用者明確同意不 commit、merge、push**（每個 Task 最後的 commit 步驟都是「請使用者同意後才做」）。
- 建置：`xcodebuild -project Tilli.xcodeproj -scheme Tilli -destination 'generic/platform=iOS Simulator' build`
- 測試：`xcodebuild test -project Tilli.xcodeproj -scheme Tilli -destination 'platform=iOS Simulator,name=iPhone 17'`；單一類別加 `-only-testing:TilliTests/<類別>`。目前基準：1060 個測試全過。
- 改 CoreData 或 `ARCHITECTURE.md` §4 後跑 `python3 scripts/check_field_classification.py`；新增資料夾或畫面後跑 `python3 scripts/build_docs.py`。
- `Tilli/` 與 `TilliTests/` 是 file-system-synchronized group，新檔放進資料夾即自動納入，不改 `project.pbxproj`。測試檔照 App 資料夾放。
- 使用者可見文字一律走 `Localizable.xcstrings`（lowerCamelCase key，上方註解中文原文），中英都要寫；用詞不用「解鎖」「賦能」這類行銷詞。
- 畫面照 `DESIGN.md`：只用墨黑、紙灰、卡片白、靜音灰、靜謐填色（`DesignSystem.ColorToken`）；綠色只給「進行中」；字級 12／16／22／28；圓角 12／16／膠囊；「會員中」用墨黑膠囊，已結束用靜謐填色膠囊。
- 金額一律 `MoneyHelper`；訂閱價格顯示用 `Product.displayPrice`。
- `assertionFailure` 在 Debug 測試會 trap：守衛判斷寫成純函式再測。
- 訂閱產品識別碼（設計 §9，暫定，需與 App Store Connect 一致）：群組 `tilli.membership`、月 `tilli.membership.monthly`、年 `tilli.membership.yearly`，集中在 `MembershipProductID` 一處。
- 試用 7 天；暫定價格月 NT$ 90、年 NT$ 790（只放在 StoreKit 設定檔與草稿，程式碼不寫死價格）。

## Review Focus

1. **離線**：飛航模式下已是會員者仍被判成會員（`currentEntitlements` 不需網路）；失敗就補本機快取（設計 §9）。→ Task 3 的手動測試 M36。
2. **到期瞬間**：到期時間剛好等於現在、差 1 秒前後，狀態與放行結果要一致（不能多放行也不能提早擋）。→ Task 2 `MembershipStatusTests`。
3. **一般結帳在任何狀態都成功**，包含 `unknown`、`expired`；只有補記帳會被擋，且被擋時不能偷偷改用現在時間存檔。→ Task 6 `CheckoutSubmitterTests`。
4. **作廢視窗開著時會員到期**：按下確認被拒絕、不寫任何資料、使用者填的原因與備註還在。→ Task 6 `VoidTransactionViewModelTests`。
5. **舊備份檔仍含 `profile` 欄位**：匯入不報錯、資料其他部分照常還原。→ Task 1 `BackupImporterTests`。

---

## File Structure

| 檔案 | 動作 | 職責 |
|------|------|------|
| `Tilli/Service/Membership/MembershipStatus.swift` | 新增 | `MembershipStatus`、`EntitlementSnapshot`、`derive` |
| `Tilli/Service/Membership/FeatureGate.swift` | 新增 | `MembershipFeature`、`FeatureGate`、`FeatureAccess` |
| `Tilli/Data/Membership/MembershipStore.swift` | 新增 | 唯一碰 StoreKit：商品、購買、恢復、狀態、Debug 覆蓋 |
| `Tilli/Data/Membership/MembershipProductID.swift` | 新增 | 產品識別碼常數、`PaywallPlan` |
| `Tilli/Data/Membership/MembershipAnalytics.swift` | 新增 | `paywall_shown`／`purchase_success` 兩個事件的名稱、參數與記錄 |
| `Tilli/ViewModel/MyPage/PaywallViewModel.swift` | 新增 | 月／年切換、省多少、按鈕文字 |
| `Tilli/View/MyPage/PaywallView.swift`、`MembershipDetailView.swift`、`MembershipCard.swift` | 新增 | 付費牆、會員管理頁、「我的」頁會員卡 |
| `Tilli/View/Components/MembershipPaywallModifier.swift`、`MembershipLockedView.swift` | 新增 | 「被功能擋住時」開付費牆的 modifier、分頁鎖定畫面 |
| `StoreKit/Tilli.storekit` | 新增 | 本機測購買用的設定檔（放在 App 資料夾**外**，避免被打包進 Release） |
| `Tilli/View/MyPage/MyView.swift` | 改 | 方案 B 版面、Debug 測試區 |
| `Tilli/ViewModel/POSPage/CheckoutSubmitter.swift`、`EPaymentViewModel`、`CashPaymentViewModel`、`CheckoutSummaryViewModel` | 改 | 補記帳守衛與入口 |
| `Tilli/ViewModel/ReportsPage/VoidTransactionViewModel.swift`、`ReportsViewModel.swift`、`Tilli/ViewModel/InventoryPage/InventoryViewModel.swift` | 改 | 作廢、Excel 匯出守衛 |
| `Tilli/View/ReportsPage/ReportsView.swift`、`TransactionDetailView.swift`、`Tilli/View/POSPage/CheckoutSummaryView.swift`、`Tilli/View/EventsPage/EventWorkspaceView.swift` | 改 | 入口顯示付費牆、分頁鎖定 |
| 個人資料相關檔（Task 1 列出） | 刪除或改 | 拿掉個人資料 |
| `Tilli/View/MyPage/TilliProSheetView.swift` | 刪除 | 舊假會員 |

---

### Task 1: 拿掉個人資料（連資料層與備份格式）

**Files:**
- Delete: `Tilli/View/MyPage/ProfileEditView.swift`、`Tilli/ViewModel/MyPage/ProfileEditViewModel.swift`、`Tilli/Data/Repositories/UserRepository.swift`、`Tilli/Model/Domain/UserProfileModel.swift`、`Tilli/Data/CoreData/Entities/CDUserProfileEntity+{Mapping,CoreDataClass,CoreDataProperties}.swift`
- Modify: `Tilli/Data/CoreData/Tilli.xcdatamodeld/Tilli.xcdatamodel/contents`（刪 `CDUserProfileEntity`）、`Tilli/TilliApp.swift`、`Tilli/View/MyPage/MyView.swift`（只拿掉頭像卡與 `profileViewModel`，版面留到 Task 5）、`Tilli/Service/Backup/BackupSnapshot.swift`（移除 `profile`，保留 `CodingKeys` 不含它）、`Tilli/Data/Backup/BackupExporter.swift`、`Tilli/Data/Backup/BackupImporter.swift`、`Tilli/Debug/SampleDataSeeder.swift`（如有引用）、`Tilli/Localizable.xcstrings`（刪 `profileEdit*`、`myNoName`、`myEditProfile`）、`docs/ARCHITECTURE.md`（§4 刪 `CDUserProfileEntity` 區塊）、`docs/architecture/pages.md`（刪 `ProfileEditView`）
- Test: `TilliTests/Data/Backup/BackupImporterTests.swift`、`BackupExporterTests.swift`、`TilliTests/TilliSmokeTests.swift`、`TilliTests/ViewModel/ReportsAndMyPageViewLogicTests.swift`、`TilliTests/Data/CoreData/EntityMappingRoundTripTests.swift`

**Interfaces:**
- Produces: `BackupSnapshot` 沒有 `profile` 屬性；`TilliApp` 沒有 `UserRepository`；Task 5 重寫 `MyView` 時不再有個人資料。

- [ ] **Step 1: 寫失敗測試 `testImportIgnoresLegacyProfileField`**（`BackupImporterTests`）：用 `JSONSerialization` 把現有測試產生的備份 JSON 加上 `"profile": {"id": "<uuid>", "name": "舊的我"}` 欄位，匯入（覆蓋模式）後斷言匯入結果成功、場次與商品數量不變。另寫 `testExportHasNoProfileKey`（`BackupExporterTests`）：匯出的 JSON 頂層沒有 `profile` key。
- [ ] **Step 2: 跑這兩個測試，確認 `testExportHasNoProfileKey` 失敗**（匯入那個可能已通過，因為解碼本來就容忍多餘欄位；通過也保留，它是回歸保護）。
- [ ] **Step 3: 刪除上列檔案，移除所有 `profile`／`UserRepository`／`ProfileEditViewModel` 的引用**：`BackupExporter` 不再 fetch、`BackupImporter` 不再 `make(from:)`；`BackupSnapshot` 刪屬性、初始化參數、`CodingKeys.profile`、解碼那一行。
- [ ] **Step 4: 刪除或改寫舊測試裡的 profile 部分**：`makeProfile` helper 與它的所有呼叫、`BackupExporterTests` 的 `"CDUserProfileEntity": ("profile", …)` 對照列、`TilliSmokeTests.testUserRepositorySavesAndLoadsProfileLocally`、`ProfileSharedViewModelTests` 整個類別、`EntityMappingRoundTripTests` 的 profile 案例。
- [ ] **Step 5: 刪 `Localizable.xcstrings` 的上列 key**。xcstrings 是 JSON；用 Python 讀入、刪 key、以 `indent=2, separators=(',', ' : '), ensure_ascii=False` 寫回，並用 `git diff --stat Tilli/Localizable.xcstrings` 確認只有被刪的 key 有變動。
- [ ] **Step 6: 更新 `ARCHITECTURE.md` §4 與 `pages.md`，跑 `python3 scripts/check_field_classification.py`（預期通過）與 `python3 scripts/build_docs.py`。**
- [ ] **Step 7: 建置＋全部測試，預期通過**（測試總數會比 1060 少）。
- [ ] **Step 8: Commit（請使用者同意後才做）**：`移除個人資料：資料層、備份格式、畫面與測試`

---

### Task 2: 會員狀態與功能權限（純計算）

**Files:**
- Create: `Tilli/Service/Membership/MembershipStatus.swift`、`Tilli/Service/Membership/FeatureGate.swift`
- Test: `TilliTests/Service/Membership/MembershipStatusTests.swift`、`FeatureGateTests.swift`
- Modify: `TilliTests/TestHelpers.swift`（加 `FeatureAccess.allowAll`／`.denyAll`，僅測試用）

**Interfaces:**
- Produces（Task 3、4、6、7 使用）：
```swift
enum MembershipStatus: Equatable {
    case unknown, none, expired
    case trial(until: Date), member(renewsAt: Date)
    case cancelledActive(until: Date), gracePeriod(until: Date)
    var isEntitled: Bool   // trial、member、cancelledActive、gracePeriod 為 true
}
enum RenewalPhase: Equatable { case subscribed, inGracePeriod, inBillingRetry, expired, revoked }
struct EntitlementSnapshot: Equatable {
    var expiration: Date; var isInTrial: Bool; var willAutoRenew: Bool; var phase: RenewalPhase
}
extension MembershipStatus {
    /// nil = 這個 Apple ID 從沒訂閱過
    static func derive(from snapshot: EntitlementSnapshot?, now: Date) -> MembershipStatus
}
enum MembershipFeature: CaseIterable {
    case backfill, voidTransaction, exportReport, productPerformance, salesAnalytics
}
enum FeatureGate { static func isAllowed(_ feature: MembershipFeature, status: MembershipStatus) -> Bool }
struct FeatureAccess {   // 傳給 VM 用的唯一型別，VM 不直接碰 MembershipStore
    let isAllowed: (MembershipFeature) -> Bool
    static func live(status: @escaping () -> MembershipStatus) -> FeatureAccess
}
```

- [ ] **Step 1: 寫失敗測試 `MembershipStatusTests`**，每個一個方法，名稱說出預期：`testNilSnapshotIsNone`；`testSubscribedInTrialWillRenewIsTrial`；`testSubscribedPaidWillRenewIsMember`；`testSubscribedButCancelledIsCancelledActive`（含試用期內取消也是 `cancelledActive`）；`testGracePeriodIsEntitledGracePeriod`；`testBillingRetryIsExpired`、`testRevokedIsExpired`、`testExpiredPhaseIsExpired`；`testSubscribedButExpirationNotAfterNowIsExpired`（`expiration == now` → `.expired`；`expiration == now + 1 秒` → 仍為 `member`）。
- [ ] **Step 2: 寫失敗測試 `FeatureGateTests`**：`for feature in MembershipFeature.allCases`，`unknown`／`none`／`expired` → 全拒絕；`trial`／`member`／`cancelledActive`／`gracePeriod` → 全放行。另測 `FeatureAccess.live` 用 closure 回傳目前狀態（狀態改變後結果跟著變）。
- [ ] **Step 3: 跑測試確認失敗（型別不存在）。**
- [ ] **Step 4: 實作兩個檔案。** `derive` 規則：nil→`none`；`phase` 為 `expired`／`revoked`／`inBillingRetry`→`expired`；`inGracePeriod`→`gracePeriod(expiration)`；`subscribed` 時 `expiration <= now`→`expired`，否則 `!willAutoRenew`→`cancelledActive`，否則 `isInTrial`→`trial`，否則 `member`。`FeatureGate` 本批只看 `status.isEntitled`；檔頭註解寫明「第 5 批在這裡加廣告暫時放行的輸入，不要在別處另外判斷」。
- [ ] **Step 5: 跑測試確認通過。**
- [ ] **Step 6: Commit（請使用者同意後才做）**：`會員狀態與功能權限（純計算）`

---

### Task 3: MembershipStore（StoreKit 2）與 StoreKit 設定檔

> **2026-12-16 更正（以設計 §6.2、§8 為準）：** StoreKit 呼叫移到 `SubscriptionSource`／`StoreKitSubscriptionSource`，`MembershipStore` 用假來源測；加「記住會員有效到哪天」；沒有群組常數（群組 ID 從交易取得）；真實購買流程手動測；`.storekit` 的優惠碼在 Xcode 裡加。

**Files:**
- Create: `Tilli/Data/Membership/MembershipProductID.swift`、`Tilli/Data/Membership/MembershipStore.swift`、`StoreKit/Tilli.storekit`
- Modify: `Tilli/TilliApp.swift`（`@StateObject private var membershipStore = MembershipStore()`、`.environmentObject`、`.task { await membershipStore.start() }`）、`Tilli.xcodeproj/xcshareddata/xcschemes/Tilli.xcscheme`（Run 的 StoreKit Configuration 指向 `StoreKit/Tilli.storekit`，用 Xcode 的 Scheme › Run › Options 設定後確認 diff，不要手寫路徑）
- Test: `TilliTests/Data/MembershipStoreTests.swift`

**Interfaces:**
- Consumes: Task 2 的 `MembershipStatus`、`EntitlementSnapshot`、`FeatureAccess`。
- Produces（Task 4、5、7 使用）：
```swift
enum MembershipProductID { static let group: String; static let monthly: String; static let yearly: String }
struct PaywallPlan: Equatable, Identifiable {
    enum Period { case month, year }
    let id: String; let period: Period; let displayPrice: String; let price: Decimal
}
enum PurchaseResult: Equatable { case success, cancelled, pending, failed }
@MainActor final class MembershipStore: ObservableObject {
    @Published private(set) var status: MembershipStatus
    @Published private(set) var plans: [PaywallPlan]          // 讀不到商品時為空
    @Published private(set) var isIntroOfferEligible: Bool
    init(status: MembershipStatus = .unknown)                 // 測試與預覽可直接指定狀態
    var access: FeatureAccess { get }                         // 讀目前 status（不是建立當下的值）
    func start() async                                        // 讀商品、算狀態、開 Transaction.updates 長駐監聽
    func purchase(_ plan: PaywallPlan) async -> PurchaseResult
    func restore() async -> Bool                              // AppStore.sync() 後重算
    func openManageSubscriptions() async
    func presentOfferCodeRedeemSheet() async                  // AppStore.presentOfferCodeRedeemSheet；兌換結果走 Transaction.updates
    #if DEBUG
    var debugOverride: MembershipStatus? { get set }          // 存 UserDefaults；有值時 status 直接用它
    #endif
}
```

- [ ] **Step 1: 寫失敗測試 `MembershipStoreTests`**：`testAccessReadsCurrentStatusNotInitial`（`init(status: .none)` → `access.isAllowed(.salesAnalytics)` 為 false；改成已是會員後同一個 `access` 變 true——測試用 `@testable` 的內部 setter 或 Debug 覆蓋）；`testDebugOverrideWinsOverRealStatus`；`testClearingDebugOverrideRestoresRealStatus`；`testDebugOverrideIsPersisted`（用獨立的 `UserDefaults(suiteName:)`，`init` 加 `defaults: UserDefaults = .standard`）。
- [ ] **Step 2: 跑測試確認失敗。**
- [ ] **Step 3: 實作 `MembershipProductID` 與 `MembershipStore`。** `start()`：`Product.products(for: [monthly, yearly])` → `plans`；對訂閱群組取 `Product.SubscriptionInfo.status(for: group)` 與 `Transaction.currentEntitlements`，把 `RenewalState` 對應成 `RenewalPhase`、組 `EntitlementSnapshot`，餵 `MembershipStatus.derive`；`isIntroOfferEligible` 用 `Product.SubscriptionInfo.isEligibleForIntroOffer(for: group)`；`Task` 監聽 `Transaction.updates`，驗證通過 → `finish()` → 重算。`purchase`：`.success(.verified)` → finish、重算、回傳 `.success`；`.userCancelled`→`.cancelled`；`.pending`→`.pending`；驗證失敗或丟錯→`.failed`。讀不到商品不改變 `status`（已是會員者不受影響）。`presentOfferCodeRedeemSheet` 取目前 foreground 的 `UIWindowScene` 呼叫 `AppStore.presentOfferCodeRedeemSheet(in:)`；兌換成功後的訂閱由 `Transaction.updates` 監聽處理，這裡不另外算狀態。
- [ ] **Step 4: 建立 `StoreKit/Tilli.storekit`**：一個訂閱群組、月與年兩個產品（價格 90、790 TWD，7 天免費試用 intro offer，同群組），設定好後在 Xcode 的 Scheme 指定它。
- [ ] **Step 5: `TilliApp` 注入。** 建置，跑 `MembershipStoreTests`，預期通過。
- [ ] **Step 6: Commit（請使用者同意後才做）**：`MembershipStore：StoreKit 2 訂閱、Debug 覆蓋、StoreKit 設定檔`

---

### Task 4: 付費牆、會員管理頁、會員卡

**Files:**
- Create: `Tilli/ViewModel/MyPage/PaywallViewModel.swift`、`Tilli/View/MyPage/PaywallView.swift`、`MembershipDetailView.swift`、`MembershipCard.swift`、`Tilli/View/Components/MembershipPaywallModifier.swift`、`Tilli/Data/Membership/MembershipAnalytics.swift`
- Modify: `Tilli/Localizable.xcstrings`（`membership*`、`paywall*` 字串）
- Test: `TilliTests/ViewModel/MyPage/PaywallViewModelTests.swift`、`TilliTests/Data/MembershipAnalyticsTests.swift`

**Interfaces:**
- Consumes: Task 3 的 `PaywallPlan`、`MembershipStore`、`PurchaseResult`、`MembershipStatus`。
- Produces（Task 5、7 使用）：
```swift
@MainActor final class PaywallViewModel: ObservableObject {
    init(plans: [PaywallPlan], isIntroOfferEligible: Bool)
    @Published var selectedPeriod: PaywallPlan.Period          // 預設 .year
    var selectedPlan: PaywallPlan? { get }
    var savingsPercent: Int? { get }                            // 年費相對 12 個月月費省多少 %，四捨五入；缺任一方案為 nil
    var primaryButtonTitleKey: String { get }                   // 有試用資格 "paywallStartTrial"，否則 "paywallSubscribe"
    var priceFootnoteKey: String { get }                        // 對應月／年、有無試用的說明字串 key
    var isUnavailable: Bool { get }                             // plans 為空 → 顯示「暫時無法取得價格」
}
enum MembershipAnalyticsEvent: Equatable {   // Data/Membership/MembershipAnalytics.swift
    case paywallShown(source: String), purchaseSuccess(plan: String)
    var name: String { get }                 // "paywall_shown"、"purchase_success"
    var parameters: [String: String] { get } // ["source": …]、["plan": …]（只有這一個參數）
}
extension MembershipFeature { var analyticsSource: String { get } }   // backfill、void、export_report、product_performance、sales_analytics
enum MembershipAnalytics { static func log(_ event: MembershipAnalyticsEvent) }   // 呼叫 Firebase Analytics.logEvent；來源為「我的」頁時 source 用 "my_page"
extension View { func membershipPaywall(feature: Binding<MembershipFeature?>) -> some View }
struct MembershipCard: View { init(status: MembershipStatus, action: @escaping () -> Void) }
```

- [ ] **Step 1: 寫失敗測試 `PaywallViewModelTests`**：`testDefaultsToYearly`；`testSavingsPercentFor90And790Is27`（月 90、年 790 → 27）；`testSavingsNilWhenMissingAPlan`；`testButtonTitleUsesTrialWhenEligible`／`…SubscribeWhenNotEligible`；`testEmptyPlansIsUnavailable`。另寫 `MembershipAnalyticsTests`：`testPaywallShownEventNameAndSource`（名稱 `paywall_shown`、`source` 為功能對應字串）、`testPurchaseSuccessCarriesOnlyPlan`（名稱 `purchase_success`、參數只有 `plan`，沒有價格或識別資料）、`testEverySourceStringIsUnique`（`MembershipFeature.allCases` 的 `analyticsSource` 不重複、不為空）。
- [ ] **Step 2: 跑測試確認失敗。**
- [ ] **Step 3: 實作 `PaywallViewModel`**（算 % 用 `MoneyHelper`，不用原生除法）與 `MembershipAnalytics`（`logEvent` 只在 `log` 內呼叫；事件名稱與參數是純值，測試不碰 Firebase）。
- [ ] **Step 4: 實作三個 View 與 modifier，照草稿：**
  - `PaywallView(reason: MembershipFeature?)`：`reason` 非 nil 時頂端多一張「<功能名>是會員功能」卡；5 項會員功能列表；月／年膠囊切換；價格與試用說明；黑色主按鈕（`purchase`，`.pending` 顯示等待確認提示、`.failed` 顯示失敗提示、`.cancelled` 不提示）；「恢復購買」次要按鈕；自動續訂說明、使用條款與隱私權政策連結（網址用常數集中一處，隱私權政策網址未定前先放佔位並在 §9 追蹤）。**沒有「永遠免費」那段**。`store.status.isEntitled` 變 true 時自動 dismiss。
  - `MembershipDetailView`：會員卡、狀態、下次扣款或結束日（用 `Date.formatted`）、管理訂閱（`openManageSubscriptions`）、恢復購買。
  - `MembershipCard`：依 `MembershipStatus` 切換標題、說明、膠囊、按鈕（文案表照草稿第三節）；「已結束」「非會員」主按鈕為黑色，其餘為次要按鈕。
  - `membershipPaywall(feature:)`：`feature` 非 nil 時以 sheet 開 `PaywallView(reason:)`。
  - 「兌換優惠碼」：付費牆（恢復購買下方）與會員管理頁各一個，呼叫 `membershipStore.presentOfferCodeRedeemSheet()`。
  - Analytics：`PaywallView` 出現時 `log(.paywallShown(source: reason?.analyticsSource ?? "my_page"))`；`purchase` 回傳 `.success` 時 `log(.purchaseSuccess(plan: "monthly" 或 "yearly"))`。
- [ ] **Step 5: 建置；以 SwiftUI Preview 或模擬器看六種狀態、深色模式、英文介面。跑 `PaywallViewModelTests`，預期通過。**
- [ ] **Step 6: Commit（請使用者同意後才做）**：`付費牆、會員管理頁、會員卡`

---

### Task 5: 「我的」頁改版、移除舊假會員、Debug 測試區

**Files:**
- Modify: `Tilli/View/MyPage/MyView.swift`、`Tilli/Localizable.xcstrings`（刪 `tilliPro*`、`myProLabel`、`myFreeLabel`、`myMembership`；加分組標題與 Debug 區用字串，Debug 區可不翻譯）
- Delete: `Tilli/View/MyPage/TilliProSheetView.swift`
- Modify: `docs/architecture/pages.md`（刪 `TilliProSheetView`，加 `PaywallView`、`MembershipDetailView`）

**Interfaces:**
- Consumes: Task 4 的 `MembershipCard`、`PaywallView`、`MembershipDetailView`；Task 3 的 `MembershipStore.debugOverride`。

- [ ] **Step 1: 重寫 `MyView` 版面（方案 B）**：頂部 `MembershipCard`（非會員／已結束 → sheet `PaywallView(reason: nil)`；其餘 → push `MembershipDetailView`）；其下四組卡片，組標題為 Caption 靜音灰：店家（我的收款碼、收銀裝置名稱）、資料（備份與還原、最近刪除）、偏好（語言、計算機、深色模式）、關於（App 版本）。移除 `@AppStorage("debugIsPro")`、`TilliProSheetView` 的 sheet。
- [ ] **Step 2: 加 `#if DEBUG` 的「測試用」區**（放在頁面最下方）：用 `Picker` 選「不覆蓋（用真實狀態）、非會員、試用中、會員、已取消未到期、扣款失敗、已結束」，寫入 `membershipStore.debugOverride`；Release 建置完全沒有這段程式。TestFlight 與 App Store 版都是 Release 設定，所以也沒有；刻意不加「執行時判斷是不是 TestFlight」（設計決定 11），TestFlight 用 Sandbox 帳號與一次性優惠碼測試。
- [ ] **Step 3: 刪除 `TilliProSheetView.swift`、其字串與 `pages.md` 條目；全專案 grep `debugIsPro`、`TilliProSheet`、`isPro` 確認 0 筆。**
- [ ] **Step 4: 建置（Debug 與 Release 設定各一次：`-configuration Release` 確認沒有測試區編譯錯誤）。模擬器看六種狀態的「我的」頁，包含深色模式與英文介面。**
- [ ] **Step 5: Commit（請使用者同意後才做）**：`「我的」頁改版（方案 B）；移除舊假會員；Debug 會員狀態測試區`

---

### Task 6: 寫入邊界守衛（補記帳、作廢、報表匯出）

**Files:**
- Modify: `Tilli/ViewModel/POSPage/CheckoutSubmitter.swift`、`EPaymentViewModel.swift`、`CashPaymentViewModel.swift`、`Tilli/ViewModel/ReportsPage/VoidTransactionViewModel.swift`、`ReportsViewModel.swift`、`Tilli/ViewModel/InventoryPage/InventoryViewModel.swift`
- Test: `TilliTests/ViewModel/POSPage/CheckoutSubmitterTests.swift`、`TilliTests/ViewModel/ReportsPage/VoidTransactionViewModelTests.swift`、`TilliTests/ViewModel/ReportsPage/ExportFlowTests.swift`、`TilliTests/ViewModel/InventoryPage/InventoryExportGateTests.swift`

**Interfaces:**
- Consumes: Task 2 的 `FeatureAccess`、`MembershipFeature`。
- Produces（Task 7 使用）：
```swift
// CheckoutSubmitter 新增必填欄位與結果；CheckoutAlerts 新增 showMembershipRequired
struct CheckoutSubmitter { …; let access: FeatureAccess }
enum CheckoutOutcome { …; case membershipRequired(MembershipFeature) }
// 付款 VM：updateDataManagers(…, access: FeatureAccess)
// VoidTransactionViewModel：updateDataManagers(ledgerWriter:, access: FeatureAccess)；VoidOutcome 新增 .membershipRequired
// ReportsViewModel 與 InventoryViewModel（兩者相同）
func updateAccess(_ access: FeatureAccess)
/// Excel 匯出被哪個會員功能擋住；放行時為 nil，被擋時一律是 `.exportReport`（報表頁每個分頁都一樣）
func exportBlockingFeature() -> MembershipFeature?
```

- [ ] **Step 1: 寫失敗測試（`CheckoutSubmitterTests`）**，沿用檔內 `submitter(in:)` helper 並加 `access` 參數：`testBackfillRejectedWhenNotAllowedAndWritesNothing`（`occurredAt` 在場次期間內、`access.denyAll` → `.membershipRequired(.backfill)`，交易數與庫存異動數不變、商品庫存不變）；`testBackfillSavedWhenAllowed`；`testRegularCheckoutSavedWhenAccessDenied`（`occurredAt == nil`、`denyAll` → `.saved`，驗證交易的時間是 `now` 而不是別的）；`testRejectedBackfillNeverFallsBackToNow`（拒絕時不存在任何新交易）；`CheckoutAlerts.apply(.membershipRequired…)` 設 `showMembershipRequired` 並回傳 false。
- [ ] **Step 2: 寫失敗測試（`VoidTransactionViewModelTests`）**：`testPerformVoidRejectedWhenNotAllowed`（`denyAll` → `.membershipRequired`，沒有新增作廢紀錄、庫存不變，且 `selectedReason`、`note`、`restockChoice` 維持原值）；`testPerformVoidDoneWhenAllowed`；`testAccessChangingToDeniedAfterSheetOpenedRejectsSubmit`（先 `allowAll` 設好欄位，再換成 `denyAll`，按確認 → 被拒絕）。
- [ ] **Step 3: 寫失敗測試**：`ExportFlowTests`——`denyAll` 時三個分頁（交易明細、績效、分析）的 `exportBlockingFeature` 都回 `.exportReport`，`allowAll` 回 nil；`testPrepareExportRefusedWhenBlocked`（回傳 false、`currentShareItems` 為空、沒有產生暫存檔）；`allowAll` 時照舊。`InventoryExportGateTests`——庫存的 `prepareExport` 在 `denyAll` 時同樣拒絕、不產生檔案，`allowAll` 時照舊。備份與場次檔匯出沒有任何 `access` 參數（不受影響，不需要測試）。
- [ ] **Step 4: 跑測試確認失敗。**
- [ ] **Step 5: 實作。** `CheckoutSubmitter.submit` 在日期檢查之前加：`if snapshot.occurredAt != nil, !access.isAllowed(.backfill) { return .membershipRequired(.backfill) }`（只有補記帳走這條；`occurredAt == nil` 完全不呼叫 `access`）。`VoidTransactionViewModel.performVoid` 最前面檢查 `.voidTransaction`。`ReportsViewModel.prepareExport` 與 `InventoryViewModel.prepareExport` 最前面都加 `guard exportBlockingFeature() == nil else { return false }`。三處的預設 `access` 一律**不給預設值**，編譯期強迫呼叫端傳入；既有測試的呼叫端補上 `.allowAll`。
- [ ] **Step 6: 跑上述三個測試類別與全部測試，預期通過。**
- [ ] **Step 7: Commit（請使用者同意後才做）**：`會員功能的寫入邊界守衛：補記帳、作廢、Excel 匯出`

---

### Task 7: 畫面入口：付費牆提示與分頁鎖定

**Files:**
- Modify: `Tilli/View/POSPage/CheckoutSummaryView.swift`（補記帳按鈕）、`Tilli/ViewModel/POSPage/CheckoutSummaryViewModel.swift`、`Tilli/View/ReportsPage/TransactionDetailView.swift`（作廢按鈕）、`Tilli/View/EventsPage/EventWorkspaceView.swift`（`reportsExportMenu`）、`Tilli/View/ReportsPage/ReportsView.swift`（兩個分頁鎖定）；付款頁兩個 View 與 `VoidTransactionView` 注入 `access`、呼叫 `updateDataManagers` 的新參數
- Create: `Tilli/View/Components/MembershipLockedView.swift`
- Test: `TilliTests/ViewModel/POSPage/POSCartTests.swift` 同層新增 `CheckoutSummaryBackfillGateTests.swift`

**Interfaces:**
- Consumes: Task 4 的 `membershipPaywall(feature:)`；Task 6 的 `exportBlockingFeature()`、各 VM 的 `access` 參數；`@EnvironmentObject MembershipStore`。
- `CheckoutSummaryViewModel.toggleBackdatedMode(for:access:) -> MembershipFeature?`：要進入補記帳模式但 `access` 不放行時**不切換**並回傳 `.backfill`；關閉補記帳模式永遠放行（回傳 nil）。

- [ ] **Step 1: 寫失敗測試 `CheckoutSummaryBackfillGateTests`**：`testTurningOnBackdatedModeDeniedKeepsModeOff`（`denyAll` → 回傳 `.backfill`、`isBackdatedMode` 仍為 false）；`testTurningOnAllowed`；`testTurningOffAlwaysAllowed`（已在補記帳模式、換成 `denyAll`，關閉仍成功，回傳 nil）。
- [ ] **Step 2: 跑測試確認失敗；實作 `toggleBackdatedMode(for:access:)`。**
- [ ] **Step 3: 補記帳按鈕**：View 取得回傳值，非 nil 就設 `paywallFeature`，用 `.membershipPaywall(feature:)` 開付費牆。付款頁（現金、電子支付）把 `membership.access` 傳進 `updateDataManagers`，`CheckoutAlerts.showMembershipRequired` 也開付費牆（補記帳在摘要頁選好、之後才到期的情況）。
- [ ] **Step 4: 作廢按鈕**：`TransactionDetailView.voidButton` 點下去先看 `membership.access.isAllowed(.voidTransaction)`，不放行就開付費牆、不開作廢視窗；`VoidTransactionView` 把 `access` 傳給 VM，`.membershipRequired` 時開付費牆並保留視窗內欄位。
- [ ] **Step 5: 匯出按鈕**：`EventWorkspaceView` 的 `reportsExportMenu` 與庫存匯出按鈕，點下去先看各自 VM 的 `exportBlockingFeature()`，非 nil 開付費牆、不呼叫 `prepareExport`；按鈕外觀維持可點（放行後才套用既有的「沒有資料就停用」邏輯）。`ReportsViewModel`、`InventoryViewModel` 的 `updateAccess` 在工作區 `onAppear` 與會員狀態變動時更新。
- [ ] **Step 6: 分頁鎖定**：`ReportsView` 內 `ProductPerformanceView`／`SalesAnalyticsView` 外層，`membership.access.isAllowed(.productPerformance／.salesAnalytics)` 為 false 時改顯示 `MembershipLockedView(feature:)`（`EmptyStateView` 風格：標題「這是會員功能」、說明、黑色「成為會員」按鈕開付費牆）。分頁切換、時間範圍選擇器照常顯示。
- [ ] **Step 7: 建置，用 Debug 測試區切換各種狀態逐一操作五個入口；結帳全程（點餐、付款、完成）在「非會員」「已結束」狀態下不得出現任何付費牆。全部測試，預期通過。**
- [ ] **Step 8: Commit（請使用者同意後才做）**：`會員功能畫面入口：補記帳、作廢、匯出、績效與分析分頁鎖定`

---

### Task 8: 文件、手動測試腳本、最後檢查

**Files:**
- Modify: `docs/CONVENTIONS.md`（「共用計算元件」表加 `MembershipStatus`／`FeatureGate`／`FeatureAccess`、`MembershipStore`；MVVM 注入清單加 `MembershipStore`；版本記錄一行）、`docs/architecture/folders.md`（`Service/Membership/`、`Data/Membership/`）、`docs/architecture/pages.md`（`PaywallView`、`MembershipDetailView`）、`docs/architecture/sequences/`（結帳與作廢各補一段守衛；新增 `membership.md`：啟動讀商品與狀態、購買、`Transaction.updates`）、`docs/features/backup.html`（刪個人資料相關說明，更新「最後更新」）、`docs/plans/FEATURE_PLAN_V2.md`（第 4 批 4.1–4.10 狀態、差異表、手動測試 M29–M47、版本記錄）、`CLAUDE.md`（共用計算元件清單加 `FeatureGate`）

- [ ] **Step 1: 更新上列文件。** 差異表要記實作與設計不同之處（若有）。
- [ ] **Step 2: 在 `FEATURE_PLAN_V2.md` 第 4 批寫手動測試腳本，欄位同第 3 批（#、內容、狀態、日期、備註），狀態先 ⬜：**

| # | 內容 |
|---|------|
| M29 | 「我的」頁六種會員狀態的會員卡文字、膠囊、按鈕（Debug 測試區切換）；淺色、深色、英文 |
| M30 | 付費牆：月／年切換、預設年、省 27%（StoreKit 設定檔價格）、審核必備文字齊全、無「永遠免費」段落 |
| M31 | 購買年訂閱（StoreKit 設定檔）：試用開始、會員卡變「試用中」、付費牆自動關閉 |
| M32 | 取消訂閱：會員卡「將結束」、到期前功能全開；到期後變「已結束」、功能被擋 |
| M33 | 扣款失敗：寬限期內功能全開；寬限期後被擋 |
| M34 | 恢復購買：刪 App 重裝、或換模擬器後恢復；已用過試用者不再看到「免費試用」 |
| M35 | 非會員補記帳、作廢、匯出 Excel（報表頁三個分頁、庫存）：各自出現付費牆，資料不動；備份與場次檔匯出照常 |
| M36 | **飛航模式**：已是會員，重開 App 後會員功能照常可用 |
| M37 | 績效與銷售分析分頁：非會員顯示鎖定畫面；成為會員後立即顯示內容 |
| M38 | **結帳全程不被擋**：非會員與已結束狀態下，點餐、折扣、現金、電子支付、完成，不出現任何付費牆 |
| M39 | 作廢視窗開著時把狀態切成已結束再按確認：被拒絕、不寫入、欄位還在 |
| M40 | 降級後資料完整：會員期間建立的多日／永久場次、補記帳與作廢紀錄、報表資料都還在；備份、場次檔匯出匯入、最近刪除都能用 |
| M41 | 拿掉個人資料：舊版備份檔（含個人資料）匯入成功；新匯出的備份不含個人資料 |
| M42 | 「我的」頁各項目入口都能進（收款碼、收銀裝置名稱、備份、最近刪除、語言、計算機、深色模式） |
| M43 | Release 設定建置的 App 沒有「測試用」區 |
| M44 | 管理訂閱、恢復購買、使用條款、隱私權政策連結都能開 |
| M45 | 中英文介面各看一次付費牆、鎖定畫面、會員管理頁，沒有截斷或「解鎖」這類用詞 |
| M46 | 優惠碼：付費牆與會員管理頁的「兌換優惠碼」能開兌換視窗；用 Sandbox／StoreKit 設定檔的優惠碼兌換後，會員卡立即變會員 |
| M47 | Analytics：用 Firebase DebugView 看到 `paywall_shown`（各入口的 `source` 正確）與 `purchase_success`（`plan` 正確），沒有其他參數 |

- [ ] **Step 3: 跑 `python3 scripts/build_docs.py --check`、`python3 scripts/check_field_classification.py`、建置、全部測試，確認通過並記下測試總數到 `FEATURE_PLAN_V2.md` 版本記錄。**
- [ ] **Step 4: 回報使用者：程式部分完成，手動測試 M29–M47 待你執行；上架前還需要的事（隱私權政策網址、App Store Connect 訂閱產品與優惠碼、付費 App 合約）見設計 §9。**
- [ ] **Step 5: Commit（請使用者同意後才做）**：`第 4 批文件與手動測試腳本`

---

## Self-Review

- **Spec coverage**：設計 §6.1 → Task 2；§6.2 → Task 3；§6.3 → Task 6、7；§6.4 → Task 5；§6.5 → Task 4；§6.6 → Task 3（StoreKit 設定檔、Debug 覆蓋）與 Task 5（刪假會員、測試區）；§6.7 → Task 1；§6.8 → Task 8；§7 備份相容 → Task 1；§8 測試與手動測試 → 各 Task 與 Task 8。§9 的待確認事項不是程式任務，列在 Task 8 Step 4 提醒使用者。
- **型別一致**：`FeatureAccess`、`MembershipFeature`、`MembershipStatus`、`PaywallPlan`、`PurchaseResult` 在 Task 2、3、4、6、7 的名稱與簽名一致；`updateDataManagers` 的新參數名都是 `access`。
- **設計裡的我的判斷**（`unknown` 視為未放行、預設年訂閱、離線不另做快取）都有對應：`FeatureGate` 測試涵蓋 `unknown`；`PaywallViewModel` 預設年；M36 驗證離線。使用者後來決定的事（所有 Excel 匯出鎖會員、優惠碼、Analytics 兩事件、TestFlight 沒有測試開關）對應 Task 6、7（匯出）、Task 3、4（優惠碼、Analytics）、Task 5（測試開關）、M35、M46、M47。
