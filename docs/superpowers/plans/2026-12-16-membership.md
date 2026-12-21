# 會員收費：實作計畫

> **狀態：程式完成（2026-12-17），待手動測試 M29–M55。** 內容已改成實際做出來的樣子；和原計畫不同的地方集中在「實作後的調整」。
> 打勾 = 已完成；沒打勾的是只能用眼睛看的項目，併入手動測試。
> 設計：`docs/superpowers/specs/2026-12-16-membership-design.md`（簡稱「設計」）　畫面草稿：`docs/html/mockups/membership-my-page-mockups.html`　範圍與手動測試：`docs/plans/FEATURE_PLAN_V2.md` 第 4 批

**目標：** 用 StoreKit 2 做月＋年訂閱，5 項事後查帳／更正功能只有會員能用，「設定」頁（原「我的」頁）改版，並拿掉沒有用的個人資料與舊的假會員開關。

**做法：** 會員狀態由純函式 `MembershipStatus.derive` 算出；`FeatureGate` 是「哪個功能能不能用」的唯一判斷；`MembershipStore` 是會員狀態的唯一持有者，以 `environmentObject` 注入；碰 StoreKit 的只有 `StoreKitSubscriptionSource`。每項會員功能有兩層：畫面入口顯示付費牆，寫入／匯出路徑再守一次（守衛只拒絕）。一般結帳不經過任何會員判斷。

**技術：** Swift、SwiftUI、CoreData、StoreKit 2、XCTest。最低 iOS 17.6。

## 共同規則

- 分支 `feature/Membership`（從 `develop` 開）。不經使用者明確同意不 merge、不 push。
- 建置：`xcodebuild -project Tilli.xcodeproj -scheme Tilli -destination 'generic/platform=iOS Simulator' build`
- 測試：`xcodebuild test -project Tilli.xcodeproj -scheme Tilli -destination 'platform=iOS Simulator,name=iPhone 17'`；單一類別加 `-only-testing:TilliTests/<類別>`。
- 改 CoreData 或 `ARCHITECTURE.md` §4 後跑 `python3 scripts/check_field_classification.py`；新增資料夾或畫面後跑 `python3 scripts/build_docs.py`。
- 使用者可見文字一律走 `Localizable.xcstrings`，中英都要寫；不用「解鎖」「賦能」這類行銷詞。
- 畫面照 `DESIGN.md`：只用墨黑、紙灰、卡片白、靜音灰、靜謐填色；「會員中」用墨黑膠囊，已結束用靜謐填色膠囊。
- 金額一律 `MoneyHelper`；訂閱價格顯示用 `Product.displayPrice`，換算每月用 App Store 給的格式。
- `assertionFailure` 在 Debug 測試會 trap：守衛判斷寫成純函式再測。
- 產品識別碼集中在 `MembershipProductID`：月 `tilli.membership.monthly`、年 `tilli.membership.yearly`，要和 App Store Connect 一致。
- 試用 7 天；暫定月 NT$ 90、年 NT$ 790（只放在 StoreKit 設定檔，程式碼不寫死價格）。

## 審查重點

1. **離線**：飛航模式下會員仍是會員；讀不到訂閱時看記住的日期。→ `MembershipStoreTests`、M36、M50。
2. **到期瞬間**：到期時間剛好等於現在、差 1 秒前後，狀態與放行一致；App 開著時到期也要被擋。→ `MembershipStatusTests`、`MembershipStoreTests`、M51。
3. **一般結帳在任何狀態都成功**；只有補記帳會被擋，且不能偷偷改用現在時間存檔。→ `CheckoutSubmitterTests`、M38。
4. **作廢視窗開著時會員到期**：被拒絕、不寫入、填好的原因與備註還在。→ `VoidTransactionViewModelTests`、M39。
5. **舊備份檔仍含 `profile` 欄位**：匯入不報錯，其他資料照常還原。→ `BackupImporterTests`、M41。

---

## 檔案

| 檔案 | 動作 | 職責 |
|------|------|------|
| `Tilli/Service/Membership/MembershipStatus.swift` | 新增 | `MembershipStatus`、`EntitlementSnapshot`、`derive`、續訂日緩衝長度 |
| `Tilli/Service/Membership/FeatureGate.swift` | 新增 | `MembershipFeature`、`FeatureGate`、`FeatureAccess` |
| `Tilli/Data/Membership/MembershipStore.swift` | 新增 | 會員狀態唯一持有者：狀態、方案、購買、恢復、記住有效日期、Debug 覆蓋 |
| `Tilli/Data/Membership/SubscriptionSource.swift` | 新增 | App Store 資料與動作的介面（測試換成假來源） |
| `Tilli/Data/Membership/StoreKitSubscriptionSource.swift` | 新增 | 唯一呼叫 StoreKit 的地方 |
| `Tilli/Data/Membership/MembershipProductID.swift` | 新增 | 產品識別碼、`PaywallPlan` |
| `Tilli/Data/Membership/MembershipAnalytics.swift` | 新增 | `paywall_shown`／`purchase_success` 兩個事件 |
| `Tilli/ViewModel/SettingPage/PaywallViewModel.swift` | 新增 | 月／年切換、省多少、按鈕文字、購買與恢復後的提示 |
| `Tilli/ViewModel/SettingPage/MembershipCardContent.swift` | 新增 | 會員卡依狀態顯示什麼 |
| `Tilli/View/SettingPage/PaywallView.swift`、`MembershipDetailView.swift`、`MembershipCard.swift` | 新增 | 付費牆、會員管理頁、會員卡 |
| `Tilli/View/Components/MembershipPaywallModifier.swift`、`MembershipLockedView.swift` | 新增 | 被功能擋住時開付費牆、分頁鎖定畫面 |
| `StoreKit/Tilli.storekit` | 新增 | 在 Xcode 測購買的設定檔（放在 App 資料夾**外**，不會打包進 App） |
| `Tilli/View/SettingPage/SettingView.swift` | 改 | 會員卡＋四組設定、Debug 測試區（原 `MyView`） |
| `Tilli/ViewModel/POSPage/` 的 `CheckoutSubmitter`、`EPaymentViewModel`、`CashPaymentViewModel`、`CheckoutSummaryViewModel` | 改 | 補記帳守衛與入口 |
| `Tilli/ViewModel/ReportsPage/` 的 `VoidTransactionViewModel`、`ReportsViewModel`；`InventoryPage/InventoryViewModel` | 改 | 作廢、Excel 匯出守衛 |
| `ReportsView`、`TransactionDetailView`、`VoidTransactionView`、`CheckoutSummaryView`、`CashPaymentView`、`EPaymentView`、`EventWorkspaceView` | 改 | 入口開付費牆、分頁鎖定 |
| 個人資料相關檔（Task 1）、`TilliProSheetView.swift` | 刪除 | 個人資料、舊假會員 |

---

### Task 1：拿掉個人資料（連資料層與備份格式）　`76fbf5b`

刪除 `ProfileEditView`、`ProfileEditViewModel`、`UserRepository`、`UserProfileModel`、`CDUserProfileEntity`（含 CoreData 模型），以及 `BackupSnapshot.profile` 與相關字串。

- [x] 先寫失敗測試：`testExportHasNoProfileKey`（匯出檔沒有 `profile`）、`testImportIgnoresLegacyProfileField`（含 `profile` 的舊檔匯入成功，其他資料不變）。
- [x] 刪檔，並移除匯出、匯入、`TilliApp` 的引用。
- [x] 刪除或改寫舊測試裡的個人資料部分。
- [x] 刪掉用不到的字串。
- [x] 更新 `ARCHITECTURE.md` §4 與 `pages.md`，兩支檢查腳本通過。
- [x] 全部測試通過後 commit。

### Task 2：會員狀態與功能權限（純計算）　`fbbfe7f`

```swift
enum MembershipStatus: Equatable {
    case unknown, none, expired
    case trial(until: Date), member(renewsAt: Date)
    case confirmingRenewal(until: Date)   // 到期日已過、還讀不到續訂（緩衝一天）
    case cancelledActive(until: Date), gracePeriod(until: Date)
    var isEntitled: Bool                  // unknown、none、expired 以外都是 true
    static func derive(from snapshot: EntitlementSnapshot?, now: Date) -> MembershipStatus
}
enum MembershipFeature: CaseIterable { case backfill, voidTransaction, exportReport, productPerformance, salesAnalytics }
enum FeatureGate { static func isAllowed(_ feature: MembershipFeature, status: MembershipStatus) -> Bool }
struct FeatureAccess { static func live(status: @escaping () -> MembershipStatus) -> FeatureAccess }   // VM 只拿這個
```

`derive` 規則：沒有資料 → `none`；已到期、已退款、扣款重試中 → `expired`；寬限期 → `gracePeriod`；訂閱中但日期已過 → `expired`，已取消 → `cancelledActive`，試用 → `trial`，其餘 → `member`。`confirmingRenewal` 由 `MembershipStore` 依記住的日期決定，不從 `derive` 來。

- [x] 先寫失敗測試 `MembershipStatusTests`：每種狀態、到期當下與差 1 秒、扣款重試、退款。
- [x] 先寫失敗測試 `FeatureGateTests`：每個功能 × 每種狀態；`live` 跟著目前狀態變。
- [x] 實作並通過後 commit。

### Task 3：`MembershipStore` 與 StoreKit 設定檔　`5d1be27`

```swift
@MainActor protocol SubscriptionSource: AnyObject {
    func activeSubscription() async -> EntitlementSnapshot?   // 目前有效的訂閱
    func renewalDetail() async -> SubscriptionLookup          // 續訂細節，可能很慢
    func plans() async -> [PaywallPlan]
    func isIntroOfferEligible() async -> Bool
    func purchase(planId: String) async -> PurchaseResponse
    func sync() async -> Bool
    func changes() -> AsyncStream<EntitlementSnapshot>
    func showManageSubscriptions() async
    func presentOfferCodeRedeemSheet() async
}
@MainActor final class MembershipStore: ObservableObject {
    @Published private(set) var status: MembershipStatus
    @Published private(set) var plans: [PaywallPlan]
    @Published private(set) var didFailToLoadPlans: Bool      // 讀過但沒有結果
    @Published private(set) var isIntroOfferEligible: Bool
    var access: FeatureAccess { get }                         // 每次都讀當下狀態
    func start() async
    func refreshStatus() async
    func loadPlansIfNeeded() async
    func purchase(_ plan: PaywallPlan) async -> PurchaseResult
    func restore() async -> Bool
    func openManageSubscriptions() async
    func presentOfferCodeRedeemSheet() async
}
```

- [x] 先寫失敗測試 `MembershipStoreTests`（假來源、獨立的 `UserDefaults`）：狀態判斷、Debug 覆蓋、記住的日期、退款、細節查詢沒有回應、購買結果。
- [x] 實作：先用有效訂閱決定放不放行，續訂細節在背景補；記住會員有效到哪天；監聽交易變動；回到前景、關閉訂閱管理、到期當下各重讀一次。
- [x] 建立 `StoreKit/Tilli.storekit`（月、年兩個產品，各 7 天試用，同一群組），在 Scheme 的 Run 指定它。
- [x] `TilliApp` 注入；跑測試時不連 App Store。
- [x] 全部測試通過後 commit。

### Task 4：付費牆、會員管理頁、會員卡　`2b77efb`

- [x] 先寫失敗測試 `PaywallViewModelTests`（預設年、省 27%、缺方案、試用與訂閱按鈕）、`MembershipCardContentTests`（每種狀態的標籤與去處）、`MembershipAnalyticsTests`（事件名稱與唯一參數）。
- [x] `PaywallView(reason:)`：5 項功能、月／年切換、價格與試用說明、主按鈕、恢復購買、兌換優惠碼、續訂說明、使用條款與隱私權政策。被功能擋住時標題是「<功能名>是會員功能」。沒有「永遠免費」段落。成為會員後自己關閉。右上角 ✕ 關閉。
- [x] `MembershipDetailView`：會員卡、日期、管理訂閱、恢復購買、兌換優惠碼。
- [x] `MembershipCard`、`membershipPaywall(feature:)`、兩個 Analytics 事件。
- [x] 測試通過後 commit。
- [ ] 每種狀態在深色模式與英文介面的外觀 → M29、M30、M45。

### Task 5：「設定」頁改版、移除舊假會員、Debug 測試區　`8bd032c`、`0c451a8`

- [x] 頂部會員卡（非會員與已結束進付費牆，其餘進會員管理頁），下面四組：店家（收銀裝置名稱、我的收款碼）、資料、偏好、關於（App 版本、隱私權政策、使用條款）。
- [x] `#if DEBUG` 的「測試用」區：真實狀態＋七種會員狀態。Release 建置沒有這段程式，TestFlight 與 App Store 版因此都沒有。
- [x] 刪除 `TilliProSheetView`、`debugIsPro` 與相關字串。
- [x] 「我的」改名「設定」：齒輪圖示，`MyPage`／`MyView` → `SettingPage`／`SettingView`。
- [x] Release 設定建置通過，commit。
- [ ] 每種狀態的「設定」頁在深色模式與英文介面的外觀 → M29、M42、M43。

### Task 6：寫入邊界守衛（補記帳、作廢、Excel 匯出）　`bc52e36`

守衛一律只拒絕。`access` 沒有預設值，呼叫端一定要傳。

- [x] 先寫失敗測試 `CheckoutSubmitterTests`：沒有權限的補記帳被拒絕且什麼都不寫；有權限照常存；一般結帳完全不問會員。
- [x] 先寫失敗測試 `VoidTransactionViewModelTests`：沒有權限被拒絕；視窗開著時會員結束，送出被拒絕且欄位還在。
- [x] 先寫失敗測試 `ExportFlowTests`：報表三個分頁與庫存的匯出都被拒絕，不產生檔案。
- [x] 實作：`CheckoutSubmitter.submit`、`VoidTransactionViewModel.performVoid`、`ReportsViewModel`／`InventoryViewModel.prepareExport` 先檢查權限。非會員不計算鎖住的報表。
- [x] 全部測試通過（1122 個）後 commit。

### Task 7：畫面入口：付費牆與分頁鎖定　`ab86572`

- [x] 先寫失敗測試 `CheckoutSummaryBackfillGateTests`：沒有權限不切換成補記帳模式；關閉補記帳永遠可以。
- [x] 補記帳、作廢、匯出按鈕：沒有權限就開付費牆。付款頁與作廢視窗在中途到期時也開付費牆，填好的內容保留。
- [x] 商品績效、銷售分析：非會員整個分頁顯示 `MembershipLockedView`；成為會員後不用離開頁面就顯示內容。
- [x] 全部測試通過（1125 個）後 commit。
- [ ] 逐一操作五個入口，並確認非會員與已結束時結帳全程沒有付費牆 → M35、M37、M38、M39。

### Task 8：文件、手動測試腳本、最後檢查　`703a715`、`3f5be27`

- [x] 更新 `CONVENTIONS.md`、`folders.md`、`pages.md`、循序圖（新增 `10-membership.md`）、`backup.html`、`FEATURE_PLAN_V2.md`、`CLAUDE.md`。
- [x] 手動測試腳本寫在 `FEATURE_PLAN_V2.md` 第 4 批（只維護那一份）。
- [x] 一位審查員檢查整個分支：沒有嚴重問題，2 個重要問題已先寫失敗測試再修（App 開著時到期沒有重讀、已知取消的狀態被重讀蓋掉）；1131 個測試通過。
- [ ] 手動測試 M29–M55（使用者執行）。

---

## 實作後的調整

| 日期 | 調整 | 原因 |
|------|------|------|
| 2026-12-16 | StoreKit 呼叫移到 `SubscriptionSource`／`StoreKitSubscriptionSource` | `MembershipStore` 的判斷可以用假來源自動測 |
| 2026-12-16 | 記住會員有效到哪天 | 手機用非西曆時，舊版 iOS 可能讀不到訂閱 |
| 2026-12-16 | 真正的購買流程改手動測 | Xcode 26.3 的 iOS 26.3 模擬器不能用 `SKTestSession` |
| 2026-12-16 | 「我的」改名「設定」；收銀裝置名稱放在我的收款碼上面 | 使用者決定 |
| 2026-12-17 | 續訂日讀不到續訂時多用一天（`confirmingRenewal`）；已知取消、退款、寬限期結束的沒有 | 市集常離線 |
| 2026-12-17 | 換成沒訂閱過的 Apple ID 立刻停止 | 不能沿用上一個帳號的會員 |
| 2026-12-17 | 付費牆：年方案加「約每月 $66」；讀取價格時轉圈，讀不到才顯示錯誤 | 使用者決定；避免一打開就閃錯誤 |
| 2026-12-17 | 恢復購買最多等續訂細節 5 秒 | 避免先說「沒有訂閱」才變成會員 |
| 2026-12-17 | 場次開始日前不顯示補記帳 | 沒有過去的日期可選，按了會閃退 |
| 2026-12-17 | 共用的日期格式一律西元年 | 手機用民國曆時會顯示「0115/12/17」 |
| 2026-12-17 | `backupCard` 等樣式改名 `cardContainer()` 等（`CardStyles.swift`） | 九個畫面共用，不只備份 |
| 2026-12-17 | StoreKit 設定檔加優惠碼 `FREE1MONTH`（月方案免費 1 個月） | 測 M46 |
| 2026-12-17 | 付費牆的「關閉」改成右上角 ✕ | 和調整庫存、結帳頁一致 |
| 2026-12-17 | 設定頁「關於」加隱私權政策與使用條款 | 會員打不開付費牆，找不到連結 |
| 2026-12-17 | 上架前測兌換用沙箱優惠碼，不發一次性碼給 TestFlight 測試者 | 一次性碼要等 App 上架才能兌換 |

2026-12-17 的調整先寫失敗測試再實作（純畫面與設定檔除外），commit `07f8280`，1148 個測試通過；✕ 在那之後。

## 設計與 Task 的對應

設計 §6.1 → Task 2；§6.2 → Task 3；§6.3 → Task 6、7；§6.4 → Task 5；§6.5、§6.9、§6.10 → Task 4；§6.6 → Task 3、5；§6.7、§7 → Task 1；§6.8 → Task 8；§8 → 各 Task 與手動測試。設計 §9 是上架前要準備的事，不是程式任務。
