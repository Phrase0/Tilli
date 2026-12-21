# 觀看廣告免費解鎖 實作計畫

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 非會員看完一支廣告，可以用一次作廢、補記帳、匯出，或看 5 分鐘商品績效、銷售分析；會員完全看不到廣告。

**Architecture:** 看完廣告得到的「通行」由 `AdPassStore` 持有（只在記憶體），`FeatureGate` 多一個 `passes` 輸入，仍是唯一判斷。`RewardedAdPlayer` 是 App 唯一一份廣告播放器，包住廣告來源、追蹤詢問與網路檢查；`AdPromptViewModel` 管流程（載入、倒數、播放、發通行），提示頁與鎖定頁共用。通行在寫入成功的地方用掉。

**Tech Stack:** SwiftUI、GoogleMobileAds 13.13.0（SPM）、AppTrackingTransparency、Network、XCTest。

**Spec:** `docs/superpowers/specs/2026-12-17-rewarded-ads-design.md`

**執行方式（使用者已核准）：** 同一個 session 逐項做、每項 commit、中間不停、不開 subagent；最後自我審查。只 commit 到 `feature/RewardedAds`，不 push、不合併。

## Global Constraints

- iOS 17.6 以上；會員（`isEntitled`）與狀態未確認（`.unknown`）都不問追蹤、不載入、不播，也不啟動 SDK。
- 倒數 5 秒，載好才開始；載入最多等 10 秒；五分鐘從廣告關閉開始算，用 `ContinuousClock`；載好的廣告 1 小時過期。
- 一般結帳完全不查權限、沒有廣告；付款頁守衛拒絕補記帳時只開付費牆。
- 通行只放記憶體；每個功能分開，一次型最多一次、不累積。
- `import GoogleMobileAds` 只在 `GoogleRewardedAdSource`；`AppTrackingTransparency` 只在 `TrackingPermission`。
- 廣告一律用 Google 公開測試編號：App ID `ca-app-pub-3940256099942544~1458002511`、獎勵 `ca-app-pub-3940256099942544/1712485313`、插頁式獎勵 `ca-app-pub-3940256099942544/6978759866`。
- 正式程式碼不放只給測試用的東西；可以注入 `now`、`sleep` 這類依賴（預設值就是正式行為）。
- 註解只寫目前行為，不提文件章節；文字走 `Localizable.xcstrings`（中英文）；外觀只用 `DesignSystem` 與 `CardStyles`。
- 檔頭照現有格式（說明檔案內容）。
- 同一個測試修 2 次不過 → 查資料 → 再試最多 2 次 → 記到本文件「未解決的測試」，先做其他項。

測試指令（以下稱 TEST）：
`xcodebuild test -project Tilli.xcodeproj -scheme Tilli -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:TilliTests/<類別>`
全部測試拿掉 `-only-testing`。每次執行設 10 分鐘上限。

## Review Focus

1. 沒有東西可匯出時按匯出：不可以播廣告（看完卻不能用），維持開付費牆。→ Task 2
2. 倒數或載入中把提示頁往下滑關掉：之後不可以突然跳出廣告。→ Task 4
3. 等超過 10 秒、已經開付費牆後廣告才載好：不可以播，留給下一次用。→ Task 4
4. 鎖定頁載入中切到別的 App：回來才播，不在背景播失敗。→ Task 4
5. 廣告載好卻播不出來：開付費牆，不是卡在轉圈。→ Task 4

---

### Task 1：通行與唯一判斷

**Files:**
- Create: `Tilli/Service/Membership/AdReward.swift`、`Tilli/Data/Ads/AdPassStore.swift`
- Modify: `Tilli/Service/Membership/FeatureGate.swift`、`Tilli/Data/Membership/MembershipStore.swift`（`access` 改成方法）、呼叫 `membershipStore.access` 的 View、`Tilli/TilliApp.swift`（持有並注入 `AdPassStore`）
- Test: `TilliTests/Service/Membership/FeatureGateTests.swift`、`TilliTests/Data/Ads/AdPassStoreTests.swift`、`TilliTests/Data/Membership/MembershipStoreTests.swift`

**Interfaces（Produces）:**
```swift
enum AdReward: Equatable { case once; case timed(Duration) }
extension MembershipFeature { var adReward: AdReward }   // backfill、void、export = .once；performance、analytics = .timed(.seconds(300))
enum FeatureGate {
    static func isAllowed(_: MembershipFeature, status: MembershipStatus, passes: Set<MembershipFeature>) -> Bool
    static func canWatchAd(status: MembershipStatus) -> Bool   // 確定不是會員才是 true；.unknown 是 false
}
struct FeatureAccess { let isAllowed: (MembershipFeature) -> Bool; var consume: (MembershipFeature) -> Void = { _ in } }
static func FeatureAccess.live(status:passes:consume:) -> FeatureAccess   // 會員呼叫 consume 不會用掉通行
@MainActor final class AdPassStore: ObservableObject {
    init(now: @escaping () -> ContinuousClock.Instant = { .now })
    @Published private(set) var active: Set<MembershipFeature>   // 變動時畫面重畫
    var current: Set<MembershipFeature>                          // 當下還有效的（檢查到期）
    func grant(_: MembershipFeature); func consume(_: MembershipFeature)   // consume 只對 .once 有作用
    func remaining(_: MembershipFeature) -> Duration?            // 計時型剩多久；沒有或到期為 nil
}
func MembershipStore.access(passes: AdPassStore) -> FeatureAccess
```

- [x] 先寫測試：
  - `testPassAllowsOnlyItsOwnFeature`：五個功能兩兩比對，非會員只有通行的那個能用；`.unknown` 有通行也能用。
  - `testAdsAreOnlyForKnownNonMembers`：`.none`、`.expired` true；`.unknown` 與所有會員狀態 false。
  - `testMemberActionsDoNotUseUpThePass`：會員呼叫 live access 的 consume，通行還在；非會員則用掉。
  - `testRewardPerFeature`：三個 `.once`、兩個 `.timed(.seconds(300))`。
  - AdPassStore：`testOnePassIsUsedOnce`、`testPassesDoNotAccumulate`（grant 兩次 consume 一次就沒了）、`testTimedPassEndsExactlyAfterFiveMinutes`（299.999 秒有效、300 秒無效且 remaining nil）、`testConsumeDoesNotEndATimedPass`、`testFeaturesAreTimedSeparately`、`testExpiryPublishesTheChange`（`now` 先回傳 299.9 秒前 grant，再回到真實時間，等 `active` 變空）、`testWatchingAgainRestartsTheFiveMinutes`。
- [x] 跑 TEST 看到失敗（找不到型別）。
- [x] 實作。到期通知用 `Task.sleep(until: 最早到期, clock: .continuous)`。
- [x] 跑 TEST 通過；commit。

### Task 2：在寫入成功的地方用掉、匯出前確認有東西

**Files:**
- Modify: `VoidTransactionViewModel.swift`、`CheckoutSubmitter.swift`、`ReportsViewModel.swift`、`InventoryViewModel.swift`
- Test: 對應的 `VoidTransactionViewModelTests`、`CheckoutSubmitterTests`、`ExportFlowTests`

**Interfaces:**
- Consumes: `FeatureAccess.consume`
- Produces: `ReportsViewModel.hasDataToExport: Bool`、`InventoryViewModel.hasDataToExport: Bool`（入口用：被擋而且有東西可匯出才播廣告）；`isCurrentTabExportDisabled`／`isExportDisabled` = 沒被擋而且沒有東西。

- [x] 先寫測試（用會記錄 consume 的 access）：
  - 作廢：成功 → `[.voidTransaction]`；被拒、存檔失敗、`.membershipRequired` → `[]`。
  - 結帳：補記帳成功 → `[.backfill]`；補記帳存檔失敗、日期不合 → `[]`；一般結帳 → `[]` 且不呼叫 `isAllowed`。
  - 匯出：`prepareExport()` 成功但沒分享 → `[]`；`handleExportSuccess()` → `[.exportReport]`（報表、庫存各一）。
  - `testLockedTabStillKnowsWhetherThereIsDataToExport`：只有匯出能用、績效鎖住：有交易時 `hasDataToExport` true 且按鈕可按；範圍內沒交易時 false。
- [x] 看到失敗 → 實作 → 通過 → commit。

鎖住的分頁沒有算報表，所以直接看資料源：績效看 `dataSource.transactions(in:)`（有效交易），銷售分析看 `allTransactions(in:)`（含作廢）。

### Task 3：廣告 SDK 與播放器

**Files:**
- Create（`Tilli/Data/Ads/`）: `RewardedAdSource.swift`、`RewardedAdPlayer.swift`、`AdCache.swift`、`GoogleRewardedAdSource.swift`、`TrackingPermission.swift`、`NetworkStatus.swift`、`AdUnitID.swift`；`Tilli/InfoPlist.xcstrings`
- Modify: `Tilli.xcodeproj/project.pbxproj`（SPM，13.13.0 起）、`Tilli/Info.plist`（`GADApplicationIdentifier`、50 個 `SKAdNetworkItems`、`NSUserTrackingUsageDescription`）、`TilliApp.swift`
- Test: `TilliTests/Data/Ads/AdCacheTests.swift`、`RewardedAdPlayerTests.swift`、`AdConfigurationTests.swift`；`TestHelpers.swift` 加 `FakeRewardedAdSource`、`FakeTrackingPermission`

**Interfaces（Produces）:**
```swift
enum AdFormat: CaseIterable { case rewarded, rewardedInterstitial }       // AdReward.format：timed → rewarded；once → rewardedInterstitial
enum AdPlayResult { case earned, notFinished, failed }
@MainActor protocol RewardedAdSource: AnyObject {
    func load(_: AdFormat) async -> Bool          // 已有沒過期的就直接 true
    func play(_: AdFormat) async -> AdPlayResult  // 廣告關閉後才回來
}
@MainActor protocol TrackingPermission: AnyObject { var isDecided: Bool { get }; func request() async }
struct AdCache<Ad> { mutating func store(_: Ad, at: ContinuousClock.Instant); func hasFresh(at:) -> Bool; mutating func take(at:) -> Ad? }
@MainActor final class RewardedAdPlayer: ObservableObject {
    init(source:tracking:isOnline:)               // 預設為正式實作
    func prepare() async -> Bool                  // 沒網路回 false 且不問追蹤；有網路、還沒問過才問
    func load(_: AdFormat) async -> Bool
    func play(_: AdFormat) async -> AdPlayResult
    func preload(status: MembershipStatus) async  // 只有 canWatchAd 且問過追蹤才載入兩種
}
```

- [x] 先寫測試：AdCache 59:59 可用、60:00 不可用、take 之後沒有；prepare 的離線／第一次／已問過；preload 對會員、unknown、沒問過追蹤都不載入；`AdConfigurationTests` 讀 `Bundle.main`：App ID 存在、`SKAdNetworkItems` 50 筆不重複、追蹤說明中英文都有且內容是「用來顯示比較適合你的廣告。不允許也能看廣告。」。
- [x] 看到失敗 → 加套件與實作 → 通過 → 建置 Debug 與 Release → commit。

### Task 4：AdPromptViewModel

**Files:**
- Create: `Tilli/ViewModel/SettingPage/AdPromptViewModel.swift`
- Test: `TilliTests/ViewModel/SettingPage/AdPromptViewModelTests.swift`；`TestHelpers.swift` 加可手動推進的 `ManualClock`

**Interfaces（Produces）:**
```swift
@MainActor final class AdPromptViewModel: ObservableObject {
    enum Phase: Equatable { case idle, preparing, loading, countdown(Int), playing, paywall(showsAdHint: Bool) }
    @Published private(set) var phase: Phase
    @Published private(set) var feature: MembershipFeature?
    @Published private(set) var isPresented: Bool   // 一次型載入起；計時型只有付費牆
    init(sleep: @escaping (Duration) async -> Void = { try? await Task.sleep(for: $0) })
    func updateDataManagers(player:passes:status:)
    func start(_: MembershipFeature)     // 看廣告；不能看廣告的狀態開付費牆
    func showPaywall(_: MembershipFeature)  // 成為會員／不播廣告的付費牆
    func watchNow(); func joinMembership(); func close()
    func setActive(_: Bool)              // App 在前景
    func membershipChanged()
    func takeUnlocked() -> MembershipFeature?   // 視窗關閉後由畫面接著做
    func isBusy(_: MembershipFeature) -> Bool   // 鎖定頁按鈕轉圈
}
```

- [x] 先寫測試：
  - 一次型：載好前不倒數；倒數 5→播；看完 → 發通行、視窗關閉、`takeUnlocked()` 回傳該功能且只回一次。
  - `watchNow` 馬上播；連按只播一次；載入中按沒作用。
  - 背景時倒數停在原數字，回前景繼續。
  - 10 秒載不到／載入失敗／播放失敗 → `paywall(showsAdHint: true)`；逾時後才載好 → 不播。
  - 沒看完 → 沒通行、視窗關閉、沒有 unlocked。
  - `close()`（含往下滑）→ 停止，之後不播。
  - `joinMembership()` → 停止倒數、`paywall(showsAdHint: false)`；成為會員後 `takeUnlocked()` 回傳功能且不發通行。
  - 載入或倒數中變會員 → 不播、直接 unlocked。播放中變會員 → 沒看完也 unlocked。
  - `.unknown`、會員：`start` 不問追蹤、不載入；離線：不問追蹤、直接付費牆帶說明。
  - 計時型：不倒數、載入中 `isPresented` false 且 `isBusy` true；載入中進背景 → 回前景才播；看完發通行。
- [x] 看到失敗 → 實作 → 通過 → commit。

### Task 5：畫面與入口

**Files:**
- Create: `Tilli/View/SettingPage/AdPromptView.swift`、`Tilli/View/ReportsPage/AdPassRemainingLabel.swift`
- Modify: `MembershipPaywallModifier.swift`（加 `membershipPaywall(_ prompt: AdPromptViewModel, onUnlocked:)`）、`MembershipLockedView.swift`、`MembershipFeature+Style.swift`、`PaywallView.swift`（`showsAdHint`）、`CardStyles.swift`（`ActionButtonLabel` 加 `isLoading`）、`TransactionDetailView.swift`、`CheckoutSummaryView.swift`、`EventWorkspaceView.swift`、`ReportsView.swift`、`Localizable.xcstrings`
- Test: `TilliTests/View/SettingPage/AdPromptViewTests.swift`（`InteractionHarness`：三個按鈕讀得到、按了有作用；文字中英文都在）

文字（key：中文／英文）：
| key | 中文 | 英文 |
|---|---|---|
| `adOfferOnce` | 觀看廣告免費解鎖一次 | Watch an ad to unlock this once for free |
| `adOfferTimed` | 觀看廣告免費解鎖五分鐘 | Watch an ad to unlock this for 5 minutes for free |
| `adStartingSoon` | 廣告即將開始 | The ad will start soon |
| `adCountdownAccessibility %lld` | 廣告 %lld 秒後開始 | Ad starts in %lld seconds |
| `adLoading` | 正在載入廣告 | Loading ad |
| `adWatch` | 觀看廣告 | Watch ad |
| `adSkipWithMembership` | 成為會員，跳過廣告 | Become a member and skip ads |
| `adBack` | 返回 | Back |
| `adOfflineOnce` | 開啟網路，觀看廣告免費解鎖一次 | Go online and watch an ad to unlock this once for free |
| `adOfflineTimed` | 開啟網路，觀看廣告免費解鎖五分鐘 | Go online and watch an ad to unlock this for 5 minutes for free |
| `adTimeLeft %@` | 還可以看 %@ | Time left: %@ |

- [x] 先寫測試 → 失敗 → 實作 → 通過。
- [x] 入口：作廢鈕 → 看完打開作廢視窗；補記帳鈕 → 看完直接打開補記帳；匯出鈕 → 看完直接產生 Excel（沒東西可匯出 → 付費牆不播廣告）；鎖定頁「觀看廣告」「成為會員」。
- [x] `EventWorkspaceView`：`adPasses.active` 改變時更新兩個 VM 的權限；`onAppear` 與會員狀態改變時預先載入。
- [x] 全部測試通過；commit。

### Task 6：在模擬器確認真的測試廣告

- [x] 用不 commit 的暫時程式，確認兩種測試廣告能載入、從 sheet 上蓋出來、截圖；檢查提示頁、鎖定頁、付費牆淺色／深色／英文截圖。
- [x] 暫時程式刪掉，`git status` 乾淨。

### Task 7：文件與隱私

- [x] `CONVENTIONS.md`（共用元件表、View↔ViewModel 表、資料夾結構、版本記錄）、`pages.md`、`folders.md`、循序圖 `01`、`02` 與新增 `11-rewarded-ad.md`、`PRODUCT.md` 用詞例外、`CLAUDE.md` 的元件清單、`ARCHITECTURE.md`（若有列非 CoreData 狀態）。
- [x] `membership-sandbox-testing.html` 的政策草稿與問卷（設計 §7.4）；`admob-setup.html` 換編號的檔案位置與程式一致。
- [x] `FEATURE_PLAN_V2.md` 第 5 批：進度、差異表、手動測試 M56 起、M45 改寫。
- [x] `python3 scripts/build_docs.py --check` 通過；commit。

### Task 8：自我審查與兩批規範檢視（設計 §8.3）

- [x] 自我審查整個分支（逐條對 Review Focus），修正重要問題（先寫會失敗的測試）。
- [x] 檢視 `feature/Membership` 切出以來的所有改動：九項檢查，清單寫進 `FEATURE_PLAN_V2.md`（有問題的與沒問題的都列）；逐項修正，會改變畫面或行為的只記下來問使用者。
- [x] 全部測試、Release 建置、兩個檢查腳本通過；commit。

## 未解決的測試

（沒有）
