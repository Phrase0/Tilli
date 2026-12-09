# 管理商品頁第二輪試用調整 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 改價提醒補齊會改收款金額的改動；異動紀錄不分時間範圍、每個原因收合；增減數量可以直接打數字（方案 A）。

**Architecture:** 規則只改 `RepriceReminder`（唯一實作），VM 只接線。異動紀錄分組留在 `InventoryChangeHistory`（值型別），拿掉時間區間參數。增減輸入的狀態留在 `StockAdjustmentEditor`。

**Tech Stack:** SwiftUI、XCTest、`Localizable.xcstrings`

**Spec:** `docs/superpowers/specs/2026-12-09-inventory-ux-round2-design.md`

## Global Constraints

- 文字一律走 `Localizable.xcstrings`（lowerCamelCase key、上方註解中文原文）；程式註解只描述目前行為。
- 測試指令：`xcodebuild test -project Tilli.xcodeproj -scheme Tilli -destination 'platform=iOS Simulator,name=iPhone 17'`（單一類別加 `-only-testing:TilliTests/<Class>`）。
- 每個 Task 測試全綠後自己 commit（使用者 2026-12-09 授權本計畫內的 commit；不 push、不 merge）。commit 前 `python3 scripts/build_docs.py --check`。

## Review Focus

- 停用（不是刪除）類別存檔時不應提醒改價。
- 同一張場次表單刪兩個類別、兩個都影響同一個組合：影響只算一次、提醒一次。
- 套餐品項只換順序：不提醒。
- 增減數量：先按 ± 再打數字、打 0、刪光數字，正負與變化量都要對。
- 超賣商品：± 灰掉、提示行只顯示超賣提示。

---

### Task 1: `RepriceReminder` 規則

**Files:** Modify `Tilli/Service/Bundle/RepriceReminder.swift`；Test `TilliTests/Service/Bundle/RepriceReminderTests.swift`

**Interfaces — Produces:**
- `RepriceReminder.isNeeded(original: BundleModel?, saved: BundleModel, eventIsShared: @autoclosure () -> Bool) -> Bool`（規則擴充）
- `RepriceReminder.isNeeded(afterDeleting impact: BundleDeletionImpact, eventIsShared: @autoclosure () -> Bool) -> Bool`

- [ ] 測試（先紅）：`testBundleMembersChangedNeedsReminder`、`testBundleMembersReorderedNeedsNoReminder`、`testComboCountChangedNeedsReminder`、`testNewComboNeedsReminder`、`testNewFixedBundleNeedsNoReminder`、`testDeletionImpactNeedsReminderWhenShared`（刪套餐、刪組合、組合少品項各一）、`testEmptyImpactDoesNotReadSharedState`。
- [ ] 實作，跑 `RepriceReminderTests` 全綠。

### Task 2: 商品詳細頁刪商品（組合少品項也提醒）

**Files:** `InventoryProductDetailViewModel.swift`、`InventoryProductDetailView.swift`、`InventoryViewModel.swift`、`EventWorkspaceView.swift`；Test `InventoryProductDetailViewModelTests.swift`

- [ ] `didDeleteBundles` → `didAffectBundles`（`!impact.isEmpty`）；`onBundlesDeleted` → `onBundlesAffected`；`noteBundleDeleted` → `noteBundlesAffected`（裡面改用 `isNeeded(afterDeleting:)` 的共用中判斷；套餐詳細頁刪套餐照舊走 `isNeededAfterDeletingBundle`，名稱 `noteBundleDeleted` 留給它）。
- [ ] 改 `testDeleteThatOnlyTrimsComboDeletesNoBundle` → `testDeleteThatOnlyTrimsComboStillAffectsBundles`（紅豆：`didAffectBundles == true`），既有連帶刪除測試改用新名稱。跑該類別全綠。

### Task 3: 場次設定刪類別

**Files:** `Tilli/ViewModel/EventsPage/AddEventViewModel.swift`；Test：既有的 AddEventViewModel 測試檔（`TilliTests/ViewModel/EventsPage/`）

- [ ] 記 `originalCategoryIds`（init 時的類別）。`save()`：`removed = originalCategoryIds − categoryEditor.categories.ids`，從 Repository 讀商品與套餐算 `BundleDeletionImpact.impact(ofDeleting: 這些類別的商品, bundles:, activeProductIds: 全部商品)`；`showsRepriceReminder = 折扣規則 || RepriceReminder.isNeeded(afterDeleting:…)`。
- [ ] 測試（先紅）：`testDeletingCategoryUsedByBundleNeedsReminderWhenShared`、`testDeletingCategoryTrimmingComboNeedsReminderWhenShared`、`testDisablingCategoryNeedsNoReminder`、`testDeletingCategoryNeedsNoReminderWhenNotShared`、`testDeletingUnusedCategoryNeedsNoReminder`。跑該類別全綠。

### Task 4: 異動紀錄不分範圍、每個原因收合

**Files:** `InventoryChangeHistory.swift`、`InventoryProductDetailViewModel.swift`、`InventoryProductDetailView.swift`、`Localizable.xcstrings`；Test `InventoryChangeHistoryTests.swift`、`InventoryProductDetailViewModelTests.swift`

**Interfaces — Produces:**
- `InventoryChangeHistory.days(_ changes: [InventoryChangeModel], calendar: Calendar) -> [InventoryChangeDay]`
- `InventoryChangeDay { id: Date; groups: [InventoryChangeGroup] }`
- `InventoryChangeGroup: Identifiable, Equatable { day: Date; reason: InventoryChangeReason; total: Int; count: Int; first: Date; last: Date; changes: [InventoryChangeModel] /* 新到舊 */; id: String /* 天＋原因 */ }`
- VM：`isExpanded(_:)`、`toggle(_:)`、`countText(_:)`、`timeRangeText(_:)`；移除 `selectedTimeRange`、`expandedSalesDays`

- [ ] 測試改寫（先紅）：`testSameReasonOfADayMergesIntoOneGroup`、`testSingleChangeIsStillAGroup`、`testAdjustmentsWithDifferentCustomReasonsShareAGroup`、`testDaysAndGroupsAreNewestFirst`、`testGroupIdsAreUniqueAcrossDaysAndReasons`、`testAllChangesListedRegardlessOfEventDates`（VM：場次單日，前一天進貨也列出）；刪 `testChangesOutsideRangeAreDropped` 與 VM 的時間範圍測試。
- [ ] 實作；View 拿掉 `ReportTimeRangeSelector`，每組一列（原因膠囊＋合計＋共 N 筆＋箭頭＋時間），展開列顯示自訂原因（`displayReasonName` 不等於原因名稱時）、來自〈套餐〉、裝置、時間。
- [ ] 字串：`inventoryHistorySalesCount` → `inventoryHistoryCount`（共 %lld 筆）；`inventoryChangeNoRecord` 改「尚無異動紀錄」／No change records yet。跑兩個類別全綠。

### Task 5: 增減數量直接打數字

**Files:** `StockAdjustmentEditor.swift`、`StockAdjustmentViewModel.swift`、`StockAdjustmentView.swift`、`Localizable.xcstrings`；Test `StockAdjustmentEditorTests.swift`、`StockAdjustmentViewModelTests.swift`

**Interfaces — Produces:**
- Editor：`private(set) var isDeltaNegative: Bool`、`var deltaMagnitudeText: String`、`mutating func setDeltaMagnitude(_ text: String)`（只留數字、最多 9 位、保留方向）、`var canToggleSign: Bool`（`!isOversold`）、`mutating func toggleSign()`；`increment`／`decrement` 依結果更新方向；`canSave` 加「調整後 ≤ 999,999,999」。
- VM：`var hintText: String?`（超賣提示優先；否則調整後 < 0 時「最多只能減 N 件」），取代 `oversoldHint`。

- [ ] 測試（先紅）：`testTypedMagnitudeKeepsPositiveDirection`、`testToggleSignThenTypeGivesNegative`、`testToggleSignAtZeroIsRemembered`、`testTypingKeepsDigitsOnlyUpToNine`、`testDecreaseBeyondStockCannotSave`、`testOversoldCannotToggleToNegative`、`testStepButtonsUpdateDirection`、`testAboveMaxStockCannotSave`；VM：`testHintShowsMaxDecreaseWhenBeyondStock`、`testHintShowsOversoldFirst`。
- [ ] View：數字改成 `TextField`（`.numberPad`、`.focused(.delta)`，前面 `Text` 顯示 +／−），開始編輯時全選（`UITextField.textDidBeginEditingNotification` → `selectAll`）；鍵盤 `ToolbarItemGroup` 左邊 `focusedField == .delta` 時顯示「±」按鈕（`.disabled(!canToggleSign)`，accessibility「切換正負」）。
- [ ] 字串：`stockAdjustMaxDecrease`（最多只能減 %lld 件／You can remove at most %lld）、`stockAdjustToggleSign`（切換正負／Toggle sign）。跑兩個類別全綠。

### Task 6: 文件與收尾

- [ ] `docs/architecture/pages.md`（商品詳細頁、調整庫存頁）、`sequences/09-adjust-stock.md`（若流程有變）、`docs/features/oversold-stock.html`（調整面板段落、最後更新）、`CONVENTIONS.md` `RepriceReminder` 一列、`FEATURE_PLAN_V2.md` 差異表＋版本紀錄、`python3 scripts/build_docs.py`。
- [ ] 全部測試、建置；commit；更新記憶。
