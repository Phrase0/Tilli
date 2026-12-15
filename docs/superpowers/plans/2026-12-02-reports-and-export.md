# 查看分析與 Excel 匯出 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task（使用者要求直接實作、中途可直接 commit；不開 subagent）。Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 把銷售分析、商品績效、交易明細三頁改成設計文件的最終版，數字由一份共用計算產生，匯出改成 Excel（各頁一個多分頁檔案），移除所有 CSV。

**Architecture:** `Service/Analytics/ReportCalculator`（純函式）從 `EventDataSource` 已載入的交易、作廢索引、商品、類別、套餐設定、收款碼算出所有數字；三個畫面的 ViewModel 與 Excel 工作簿都只讀它的結果。`Service/Export/XLSXWriter` 把工作簿結構輸出成 `.xlsx`（不壓縮 ZIP + XML，無第三方套件）。不新增 CoreData 欄位。

**Tech Stack:** Swift 5、SwiftUI、Swift Charts、CoreData、XCTest。最低 iOS 17.6。

**Spec:** `docs/superpowers/specs/2026-12-02-reports-and-export-design.md`（§5 數字算法、§10 Excel；對照畫面 `.superpowers/mockups/reports-compare.html`、`.superpowers/mockups/export-compare.html`）

## Global Constraints

- 金額一律 `MoneyHelper`，不用原生 `+ - * /`；顯示用 `MoneyHelper.format(_:currencyCode:)`。
- 使用者可見文字一律走 `Localizable.xcstrings`（lowerCamelCase key，上方註解中文原文，`zh-Hant` 與 `en` 都要有），用 `String.localized(_:)`。
- 場次工作區內的資料一律經 `EventDataSource`，不另外呼叫 Repository；切換時間範圍、金額／數量只在記憶體重算。
- 有效／作廢一律問 `TransactionVoidIndex`；同一筆交易多筆作廢紀錄取有效那一筆。
- 報表只讀交易快照（`actualRevenue`、`allocatedDiscount`、`bundleDiscount`、`bundleKind`、`bundleGroupCount`），不重算折扣。
- 不新增 CoreData 欄位、不改備份格式。
- 計算只准一份實作（`CONVENTIONS`「共用計算元件」）：畫面與 Excel 共用 `ReportCalculator`，不在 ViewModel／View 重寫。
- 程式註解只寫目前行為，不寫沿革；沿革寫進文件。
- 時間範圍：左閉右開（結尾 = 下一天 0 點）；每日／每月切換與「每月彙總」分頁都是範圍超過 60 天。
- 占比一律最大餘數法，合計 100；有值但算出 0 顯示「<1%」。
- 畫面樣式沿用 `DESIGN.md` 與 `DesignSystem`（四級字體、16／12 圓角、不用 `Divider()` 分卡片）。
- commit 訊息用繁體中文；每個 Task 結束 commit 一次；不 push。
- 測試：新測試檔放 `TilliTests/`（自動納入）；CoreData 測試用 `TestStore.makeInMemoryContainer()`；Mock 放 `TestHelpers.swift`；單一類別指令 `xcodebuild test -project Tilli.xcodeproj -scheme Tilli -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:TilliTests/<類別>`。

## Review Focus

1. **商品、類別、收款碼被刪除或改名** → 名稱用目前的、找不到用交易快照；已刪除商品的售價用最近一次賣出價（Task 5）。
2. **一筆交易沒有商品列、組合列缺 `bundleGroupCount`、同一筆有兩筆作廢** → 不當機、不重複計組數、取最早作廢（Task 5、10）。
3. **範圍內沒有任何交易／只有作廢** → 畫面空狀態、匯出按鈕停用、占比不除以零（Task 5、7、8）。
4. **幣別 JPY（0 位小數）、USD（2 位）** → 表頭幣別、Excel 數字格式小數位數、最大餘數法拆分都跟幣別走（Task 1、10、11）。
5. **場次名稱含 `/ : \ & < > "` 與表情符號、商品名稱含逗號與換行** → 檔名淨化、XML 逸出、分頁名稱不含 `/ \ ? * [ ] :` 且 ≤ 31 字（Task 10、11）。

---

## File Structure

| 檔案 | 責任 |
|------|------|
| `Service/Analytics/SharePercentage.swift`（新） | 最大餘數法占比、「<1%」顯示 |
| `Service/BundleServings.swift`（新） | 套餐份數、組合組數的唯一實作 |
| `Model/Analytics/ReportModels.swift`（新，取代 `SalesAnalyticsModel`／`ProductPerformanceModel` 的輸出結構） | `SalesReport`、`ProductReport` 等輸出結構 |
| `Service/Analytics/ReportCalculator.swift`（新，取代 `SalesAnalyticsService`／`ProductPerformanceService`） | 所有數字的計算 |
| `Service/Export/XLSXWriter.swift`、`ZipStoreWriter.swift`（新） | `.xlsx` 產生 |
| `Service/Export/ReportWorkbooks.swift`（新） | 四個檔案的工作簿內容 |
| `ViewModel/ReportsPage/SalesAnalyticsViewModel.swift`、`ProductPerformanceViewModel.swift`、`TransactionHistoryViewModel.swift`、`ReportsViewModel.swift`（改） | 只讀 `ReportCalculator`，不再有計算與 CSV |
| `View/ReportsPage/SalesAnalyticsView.swift`、`ProductPerformanceView.swift`、`ProductPerformanceComponents.swift`、`TransactionHistoryView.swift`（改） | 最終版畫面 |
| `Service/EventDataSource.swift`、`Data/Repositories/QRCodeRepository.swift`（改） | 載入收款碼（含已刪除） |
| `Model/Domain/ReportTimeRange.swift`（改） | 左閉右開、60 天規則 |

---

### Task 1: 占比取整 `SharePercentage`

**Files:**
- Create: `Tilli/Service/Analytics/SharePercentage.swift`
- Test: `TilliTests/SharePercentageTests.swift`

**Interfaces:**
- Produces: `enum SharePercentage { static func split(_ values: [Decimal]) -> [Int]; static func text(percent: Int, value: Decimal) -> String }`

- [ ] **Step 1: 寫測試** `SharePercentageTests`：`testThreeEqualValuesSplitAs34_33_33`（`split([1,1,1]) == [34,33,33]`）、`testAlwaysSumsToHundred`（隨機 50 組非負值，合計恆為 100）、`testZeroTotalReturnsZeros`、`testSingleValueIs100`、`testTinyValueShowsLessThanOnePercent`（`split([1, 10000]) == [0,100]`，`text(percent: 0, value: 1) == "<1%"`，`text(percent: 0, value: 0) == "0%"`，`text(percent: 32, value: 5) == "32%"`）、`testLargestRemainderTieKeepsListOrder`。
- [ ] **Step 2: 跑測試確認失敗**（編譯失敗即可）。
- [ ] **Step 3: 實作**。最大餘數法：各項 `value × 100 ÷ total` 先捨去，缺的點數依小數部分由大到小補 1，同額取前面的；全部用 Decimal，不經 Double。
- [ ] **Step 4: 跑測試確認通過。**
- [ ] **Step 5: Commit**「第 3 批：占比最大餘數法（SharePercentage）」

### Task 2: 套餐份數、組合組數 `BundleServings`

**Files:**
- Create: `Tilli/Service/BundleServings.swift`
- Modify: `Tilli/Service/TransactionBreakdown.swift`（份數改呼叫它）
- Test: `TilliTests/BundleServingsTests.swift`（`TransactionBreakdownTests` 應全部維持通過）

**Interfaces:**
- Produces: `enum BundleServings { static func fixedServings(of items: [SummaryItemModel]) -> Int; static func comboGroups(of items: [SummaryItemModel]) -> Int? }`。`items` 是**同一筆交易裡同一個 `bundleId`** 的列。`fixedServings` = 成員 `quantity` 最小值（空陣列 0）；`comboGroups` = 這些列中第一個非 nil 的 `bundleGroupCount`，全 nil 回傳 nil。

- [ ] **Step 1: 寫測試**：套餐兩成員（數量 2、2）→ 2；成員數量 [4,2]（大福 ×2 的舊資料）→ 2（取最小）；空陣列 → 0；組合兩列都帶 `bundleGroupCount: 3` → 3（不是 6）；全 nil → nil。
- [ ] **Step 2: 跑測試確認失敗。**
- [ ] **Step 3: 實作兩個函式，並把 `TransactionBreakdown` 中 `members.map(\.quantity).min() ?? 0` 換成 `BundleServings.fixedServings(of:)`。**
- [ ] **Step 4: 跑 `BundleServingsTests`、`TransactionBreakdownTests` 確認通過。**
- [ ] **Step 5: Commit**「第 3 批：套餐份數與組合組數共用（BundleServings）」

### Task 3: 時間範圍左閉右開

**Files:**
- Modify: `Tilli/Model/Domain/ReportTimeRange.swift`、`Tilli/Service/EventDataSource.swift`、`Tilli/ViewModel/InventoryPage/InventoryViewModel.swift`
- Test: `TilliTests/EventDataSourceTransactionRangeTests.swift`（改）、新增 `TilliTests/ReportTimeRangeTests.swift`

**Interfaces:**
- Produces: `ReportTimeRange.dateInterval` 的 `end` 改為 `actualEnd` 的**下一天 0 點**；`extension DateInterval { func containsHalfOpen(_ date: Date) -> Bool }`（`start <= date < end`）；`ReportTimeRange.exceedsSixtyDays: Bool`（`dayCount > 60`）。
- `EventDataSource.transactions(in:)`、`allTransactions(in:)`、`InventoryViewModel` 內的 `dateInterval.contains` 全部改走 `containsHalfOpen`。

- [ ] **Step 1: 改測試**：`EventDataSourceTransactionRangeTests` 中「落在 end 上也包含」改成「落在 end（下一天 0 點）上**不**包含、23:59:59.5 包含」；`ReportTimeRangeTests`：`testEndIsStartOfNextDay`、`testLastSecondOfLastDayIsInside`、`testExceedsSixtyDays`（60 天 false、61 天 true）。
- [ ] **Step 2: 跑測試確認失敗。**
- [ ] **Step 3: 實作。** `exceedsSixtyDays` 取代畫面上所有 `dayCount > 90` 的判斷（Task 7 使用）。
- [ ] **Step 4: 跑 `EventDataSourceTransactionRangeTests`、`ReportTimeRangeTests`、`PageRefreshAfterImportTests`、`ProductPerformanceSplitTests` 確認通過。**
- [ ] **Step 5: Commit**「第 3 批：時間範圍改成下一天 0 點之前、超過 60 天規則」

### Task 4: `EventDataSource` 載入收款碼（含已刪除）

**Files:**
- Modify: `Tilli/Data/Repositories/QRCodeRepository.swift`、`Tilli/Service/EventDataSource.swift`、`Tilli/View/EventsPage/EventWorkspaceView.swift`（`attach` 傳入）
- Test: `TilliTests/EventDataSourceQRCodeTests.swift`

**Interfaces:**
- Produces: `QRCodeRepository.fetchAllIncludingDeleted() -> [QRCodeModel]`；`EventDataSource.qrCodes: [QRCodeModel]`（含已刪除，只用來查名稱）；`attach(..., qrCodeRepository: QRCodeRepository? = nil)`（預設 nil 維持既有測試）；`EventDataSource.qrCodeName(for id: UUID) -> String?`。

- [ ] **Step 1: 寫測試**：建立兩個收款碼、軟刪除其中一個、`attach(qrCodeRepository:)` 後 `qrCodes.count == 2`、`qrCodeName(for: deletedId)` 回傳它的名稱；不傳 repository 時 `qrCodes` 為空且不當機。
- [ ] **Step 2: 跑測試確認失敗。**
- [ ] **Step 3: 實作**：`fetchAllIncludingDeleted` 不加 `SoftDelete` predicate；`reload()` 一併載入；匯入後重載已涵蓋（`localDataDidChange`）。工作區 `attach` 傳入環境中的 `QRCodeRepository`。
- [ ] **Step 4: 跑測試確認通過，並建置整個專案。**
- [ ] **Step 5: Commit**「第 3 批：EventDataSource 載入收款碼（含已刪除）」

### Task 5: `ReportCalculator`（所有數字）

**Files:**
- Create: `Tilli/Model/Analytics/ReportModels.swift`、`Tilli/Service/Analytics/ReportCalculator.swift`
- Test: `TilliTests/ReportCalculatorTests.swift`（取代 `ProductSalesStatsTests` 的用途；`ReportRevenueConsistencyTests` 改為走新計算）

**Interfaces:**
- Consumes: `SharePercentage`（Task 1）、`BundleServings`（Task 2）、`ReportTimeRange`（Task 3）、`TransactionVoidIndex`。
- Produces:
```swift
struct ReportInput {
    let event: EventModel; let products: [ProductModel]; let categories: [CategoryModel]
    let transactions: [TransactionModel]      // 已套用時間範圍的全部交易（含作廢）
    let voidIndex: TransactionVoidIndex
    let qrCodes: [QRCodeModel]
    let range: ReportTimeRange
}
struct SalesReport {
    let net: Decimal; let count: Int; let voidCount: Int; let voidAmount: Decimal
    let payments: [PaymentRow]      // 現金一列、電子支付依收款碼各一列；PaymentRow(method, qrCodeId, name, count, amount)
    let daily: [DailyRow]           // 有交易或有作廢的日子；DailyRow(date, count, cash, ePayment, net, voidCount, voidAmount)
    let dailySeries: [DayPoint]     // 範圍內每一天（含 0），DayPoint(date, net, count)
    let monthly: [MonthlyRow]       // 同 DailyRow 但依年月；MonthlyRow(year, month, ...)
    let hourly: [HourRow]           // 只含有交易的小時；HourRow(hour, count, amount)
    let peakHour: HourRow?          // 金額最高，同額取較早
    let bestDay: DailyRow?          // 實收最高，同額取較早
}
struct ProductReport {
    let net: Decimal; let totalQuantity: Int
    let products: [ProductRow]      // 有賣出的，依實收降冪、同額依商品 sortOrder；ProductRow(productId, name, category, price, isDisabled, quantity, single, inBundle, inCombo, gross, bundleDiscount, orderDiscount, net)
    let unsold: [UnsoldRow]         // 商品與套餐／組合；UnsoldRow(id, name, categoryOrKind, isDisabled, isBundle)
    let bundles: [BundleRow]        // 含沒賣出的；BundleRow(id, name, kind, price, servings, gross, bundleDiscount, orderDiscount, net, members:[(name, quantity)])
    let categories: [CategoryRow]   // CategoryRow(categoryId, name, quantity, net)
}
enum ReportCalculator {
    static func sales(_ input: ReportInput) -> SalesReport
    static func products(_ input: ReportInput) -> ProductReport
}
```
- 規則全部照設計文件 §5：有效 = 不在 `voidIndex`；名稱用目前、找不到用快照；售價 = 目前價、商品不在 `products` 時用最近一筆交易單價；組合組數每筆交易只取一次；收款碼依 `paymentQRCodeId` 合併、名稱取 `input.qrCodes`，查不到用 `paymentQRCodeName`，兩者皆無為「未記錄」（文字走 `Localizable`）；每日用 `Calendar.current` 的日；熱門時段跨天合併。

- [ ] **Step 1: 寫測試**（共用 fixture：3 天、含套餐、組合、整筆折扣、現金與兩個收款碼、一筆作廢、一筆補記帳、一筆未售出商品與一個沒賣出的套餐）。測試名稱與斷言：
  - `testNetEqualsSumOfAllBreakdowns`：`net == Σ payments.amount == Σ products.net == Σ categories.net == Σ daily.net == Σ hourly.amount`。
  - `testProductRowIdentity`：每個 `ProductRow` 滿足 `gross − bundleDiscount − orderDiscount == net`；`single + inBundle + inCombo == quantity`。
  - `testVoidedTransactionsAreExcludedEverywhereButCounted`：`voidCount == 1`、`voidAmount == 該筆 totalAmount`、`count + voidCount == 全部交易數`、各分頁 net 不含它。
  - `testComboGroupsCountedOncePerTransaction`（兩列都帶組數 3 → 組數 3）、`testBundleServingsFromMinimumMember`。
  - `testRenamedQRCodeMergesById`：同一 id 兩種快照名稱 → 一列、名稱是目前名稱；已刪除的收款碼仍取得名稱；`testQRCodeWithoutIdOrNameGroupedAsUnrecorded` 且子項加總等於電子支付。
  - `testDeletedProductUsesLastSoldPriceAndSnapshotName`。
  - `testUnsoldIncludesBundlesAndFlagsDisabled`。
  - `testHourlyOnlyActiveHoursAndPeakTieBreaksEarlier`、`testDailyListOmitsEmptyDaysButSeriesKeepsThem`、`testMonthlyGroupsByCalendarMonth`。
  - `testEmptyRangeReturnsZerosWithoutDividingByZero`（只有作廢也一樣）。
  - `testBackdatedTransactionGroupedByOccurredDate`。
  - `testZeroDecimalCurrencyAmountsStayIntegers`（JPY）。
- [ ] **Step 2: 跑測試確認失敗。**
- [ ] **Step 3: 實作** `ReportCalculator`（沿用 `MoneyHelper`；與 `TransactionVoidIndex.effective` 一致）。把 `ReportModels.swift` 的型別都做成 `Equatable`、`Identifiable`（有 id 的列）。
- [ ] **Step 4: 把 `ReportRevenueConsistencyTests` 改成用 `ReportCalculator`；跑 `ReportCalculatorTests`、`ReportRevenueConsistencyTests` 確認通過。**
- [ ] **Step 5: Commit**「第 3 批：報表計算集中成一份（ReportCalculator）」

### Task 6: 匯出過的場次日期只能延長

**Files:**
- Modify: `Tilli/ViewModel/EventsPage/AddEventViewModel.swift`（`validateDates()`）、`Tilli/Utilities/SharedEventRegistry.swift`（若需讀取輔助）
- Test: `TilliTests/AddEventSharedDatesTests.swift`

**Interfaces:**
- Consumes: `SharedEventRegistry.lastSharedAt(_:defaults:)`。
- Produces: 編輯場次時，若 `lastSharedAt != nil`（匯出或匯入過，不論場次是否已結束）：不可把開始日期往後改、不可把結束日期往前改、不可從多日／永久改成範圍更小的類型（永久→多日、多日→單日）。違反時 `validateDates()` 回傳 `(false, 訊息)`，儲存鈕沿用既有的停用；訊息 key `addEventSharedDatesOnlyExtend`（「這個場次傳給過別台，日期只能延長，不能縮短」）。

- [ ] **Step 1: 寫測試**：標記共用後縮短結束日期 → 無效；延長結束日期 → 有效；開始日期提前 → 有效、延後 → 無效；多日改單日 → 無效；單日改多日 → 有效；沒標記共用時縮短仍照既有規則；場次已結束但曾共用仍受限。
- [ ] **Step 2: 跑測試確認失敗。**
- [ ] **Step 3: 實作並補多語言 key。**
- [ ] **Step 4: 跑 `AddEventSharedDatesTests`、`SharedEventRegistryTests`、`RepriceReminderTests` 確認通過。**
- [ ] **Step 5: Commit**「第 3 批：匯出過的場次日期只能延長」

### Task 7: 銷售分析（ViewModel、畫面、60 天）

**Files:**
- Modify: `Tilli/ViewModel/ReportsPage/SalesAnalyticsViewModel.swift`、`Tilli/View/ReportsPage/SalesAnalyticsView.swift`、`Tilli/Localizable.xcstrings`
- Delete: `Tilli/Service/Analytics/SalesAnalyticsService.swift`、`Tilli/Model/Analytics/SalesAnalyticsModel.swift`（被 `ReportModels` 取代）
- Test: `TilliTests/SalesAnalyticsViewModelTests.swift`

**Interfaces:**
- Consumes: `ReportCalculator.sales`、`SharePercentage`、`EventDataSource`。
- Produces: `SalesAnalyticsViewModel`：`@Published private(set) var report: SalesReport?`、`@Published var paymentMetric: ReportMetric`（`.amount` / `.count`）、`@Published var selectedHour: Int?`、`@Published var selectedDayIndex: Int?`、`@Published var trendMode: TrendMode`（`.daily` / `.monthly`）、`var showsDailyRevenue: Bool`（非單日場次且 `dayCount > 1`）、`var showsMonthToggle: Bool`（`range.exceedsSixtyDays`）、`func paymentPercentages() -> [Int]`、`func loadData(timeRange:)`、`var isExportDisabled: Bool`。`enum ReportMetric { case amount, count }` 放 `ReportModels.swift`（商品績效、類別也用）。

畫面（對照 demo「最終版」右欄）：① 實收金額卡（大字金額、「N 筆交易」、有作廢時「另有作廢 N 筆」）② 付款方式（金額／筆數切換、堆疊條、占比寫在被計算的數字下面、電子支付子項依收款碼）③ 每日營收（≤7 天：清單＋橫條；>7 天：折線圖＋最高的一天＋只列有營業日子的清單、點圖反白清單那一列並捲到該列；超過 60 天顯示每日／每月切換，每月用橫條＋清單）④ 熱門時段（大標「16:00–17:00」＋金額與筆數、只畫第一筆到最後一筆之間的長條、有交易的時段清單、點長條反白清單那一列）。單日場次沒有每日營收。空狀態沿用現有文字。

- [ ] **Step 1: 寫測試**：`testMonthToggleAppearsOnlyAfterSixtyDays`（60 天 false、61 天 true）、`testPaymentPercentagesFollowMetricAndSumToHundred`（切到筆數後占比依筆數、合計 100）、`testDailyRevenueHiddenForSingleDayEvent`、`testSelectingBarSelectsHour`、`testExportDisabledWhenNoTransactions`、`testRangeChangeResetsSelections`。
- [ ] **Step 2: 跑測試確認失敗。**
- [ ] **Step 3: 重寫 ViewModel**（拿掉所有累加器、CSV 函式、`TrendViewMode` 的 90 天規則）；**重寫 `SalesAnalyticsView`**（只用 Swift Charts，刪除 iOS 15／16 的備援分支）；新增文字 key（`salesNetAmount`、`salesTransactionCountLine`、`salesVoidedCountLine`、`salesPaymentMethods`、`salesMetricAmount`、`salesMetricCount`、`salesShareLabel` 等，上方註解中文原文，zh-Hant／en 都要）。
- [ ] **Step 4: 跑 `SalesAnalyticsViewModelTests` 並建置；在模擬器開啟畫面做一次目視確認（截圖）。**
- [ ] **Step 5: Commit**「第 3 批：銷售分析改成最終版畫面（共用報表計算、60 天切換）」

### Task 8: 商品績效（ViewModel、畫面）

**Files:**
- Modify: `Tilli/ViewModel/ReportsPage/ProductPerformanceViewModel.swift`、`Tilli/View/ReportsPage/ProductPerformanceView.swift`、`Tilli/View/ReportsPage/ProductPerformanceComponents.swift`、`Tilli/Localizable.xcstrings`
- Delete: `Tilli/Service/Analytics/ProductPerformanceService.swift`、`Tilli/Model/Analytics/ProductPerformanceModel.swift`
- Test: `TilliTests/ProductPerformanceViewModelTests.swift`（`ProductPerformanceTests.swift` 中舊的 `ProductSalesStatsTests`、洞察相關測試刪除，排行＋未售出的測試改走新 VM）

**Interfaces:**
- Consumes: `ReportCalculator.products`、`SharePercentage`、`ReportMetric`。
- Produces: `ProductPerformanceViewModel`：`@Published private(set) var report: ProductReport?`、`@Published var rankingMetric: ReportMetric`、`@Published var categoryMetric: ReportMetric`、`@Published var expandedKeys: Set<String>`、`var rankedProducts: [ProductRow]`（依 `rankingMetric` 排序，同額依 `sortOrder`）、`func rankingPercentages() -> [Int]`、`func categoryPercentages() -> [Int]`、`var totalQuantityText`、`var isExportDisabled: Bool`。

畫面順序：商品銷售排行（標題下「共售出 N 件」；每列：名稱＋類別標籤、「售價 NT$x」、金額或數量擇一為大字、占比寫在它正下方、進度條；展開：單點／套餐內／組合內件數＋原價合計、套餐／組合優惠、整筆折扣、實收金額）→ 套餐／組合成效（說明「這些金額已包含在上面的商品排行裡」；每列：名稱＋類型標籤、套餐／組合價、賣出份數／組數、實收；展開：內含商品與數量＋金額拆解；收合不顯示優惠）→ 本期未售出（維持位置、預設收合、含套餐與組合並標類型、已下架標籤）→ 類別銷售（圓環＋清單、金額／數量切換）。拿掉本期摘要、銷售洞察、平均單價。

- [ ] **Step 1: 寫測試**：`testRankingSortsByChosenMetricAndRecomputesPercentages`、`testRankingPercentagesSumToHundred`、`testEmptyStateWhenNoSalesInRange`、`testUnsoldListIncludesBundlesAndDisabledFlag`、`testBundleSectionHiddenWhenNoBundlesInEvent`（沒有套餐／組合設定時整區不顯示）、`testCategoryMetricSwitch`。
- [ ] **Step 2: 跑測試確認失敗。**
- [ ] **Step 3: 重寫 ViewModel 與畫面、元件**（`ProductRankingCard` 改成新版；刪除 `InsightCard` 與洞察文字；圓環占比用 `SharePercentage`）；新增文字 key。
- [ ] **Step 4: 跑測試、建置、模擬器截圖目視確認。**
- [ ] **Step 5: Commit**「第 3 批：商品績效改成最終版畫面（套餐／組合成效、金額／數量切換）」

### Task 9: 交易明細（篩選、卡片、作廢標題）

**Files:**
- Modify: `Tilli/ViewModel/ReportsPage/TransactionHistoryViewModel.swift`、`Tilli/View/ReportsPage/TransactionHistoryView.swift`、`Tilli/Localizable.xcstrings`
- Test: `TilliTests/TransactionHistoryFilterTests.swift`（`TransactionHistoryVoidTests` 維持並補）

**Interfaces:**
- Consumes: `EventDataSource.qrCodes`／`qrCodeName(for:)`。
- Produces: `PaymentMethodFilter` 改為 `enum TransactionFilter: Hashable { case all, cash, ePayment, qrCode(UUID), voided }`；`TransactionHistoryViewModel.filterOptions: [(filter: TransactionFilter, title: String)]`（全部、現金、電子支付、本場次出現過的各收款碼——依 id 合併、目前名稱、已作廢）；`DailyTransactionGroup` 在篩選「已作廢」時標題顯示「作廢 N 筆」與作廢金額（`headerText`／`headerAmount` 由 VM 決定）；卡片付款標籤顯示收款碼名稱（現金寫「現金」；查不到收款碼名稱時寫「電子支付」）；補記帳用文字標籤 `TagLabel`（`transactionBackdatedTag`）取代橘色小圖示。分頁名稱維持「交易明細」。

- [ ] **Step 1: 寫測試**：`testFilterByQRCodeMergesRenamedCodes`、`testVoidedFilterShowsOnlyVoided`、`testVoidedFilterDayHeaderShowsVoidCountAndAmount`、`testOtherFiltersDayHeaderCountsEffectiveOnly`、`testFilterOptionsListOnlyQRCodesUsedInEvent`、`testCardPaymentLabelUsesQRCodeName`。
- [ ] **Step 2: 跑測試確認失敗。**
- [ ] **Step 3: 實作**（匯出 CSV 函式在 Task 12 一併刪除，這裡不動）；新增文字 key。
- [ ] **Step 4: 跑 `TransactionHistoryFilterTests`、`TransactionHistoryVoidTests`、建置。**
- [ ] **Step 5: Commit**「第 3 批：交易明細篩選收款碼與已作廢、卡片寫收款碼名稱」

### Task 10: Excel 產生器 `XLSXWriter`

**Files:**
- Create: `Tilli/Service/Export/XLSXWriter.swift`、`Tilli/Service/Export/ZipStoreWriter.swift`
- Test: `TilliTests/XLSXWriterTests.swift`、`TilliTests/ZipTestReader.swift`（測試用的簡易 ZIP 讀取器，只支援 store）

**Interfaces:**
- Produces:
```swift
struct XLSXWorkbook { var sheets: [XLSXSheet] }
struct XLSXSheet { var name: String; var columns: [XLSXColumn]; var rows: [XLSXRow] }
struct XLSXColumn { var header: String; var kind: Kind; enum Kind { case text, wrappedText, number(decimals: Int), date, dateTime, percent } }
struct XLSXRow { var cells: [XLSXCell]; var style: Style = .normal; enum Style { case normal, voided, total } }
enum XLSXCell { case text(String), number(Decimal), dateTime(Date), percent(Decimal), empty }
enum XLSXWriter {
    static func data(for workbook: XLSXWorkbook) throws -> Data
    static func write(_ workbook: XLSXWorkbook, fileName: String) throws -> URL   // 暫存目錄
    static func sanitizedSheetName(_ name: String) -> String                      // 拿掉 / \ ? * [ ] :，截成 31 字
    static func sanitizedFileName(_ name: String) -> String                        // / : \ 換成 -
}
```
- 格式：第一列表頭（粗體、淺藍底）；凍結第一列；啟用 autoFilter（含 `_xlnm._FilterDatabase` 定義名稱）；欄寬依內容自動（`<cols>`，以字元寬度估計，中文算 2）；`.voided` 整列淺紅底紅字；`.total` 粗體淺灰底；日期時間為 Excel 序號（以本機時區換算）＋ `yyyy/mm/dd hh:mm` 格式；數字千分位、小數位數依 `decimals`；百分比 `0%`；文字用 inline string 並做 XML 逸出（`& < > " '` 與不合法控制字元）。`Decimal` → 數字不經 `Double` 字串化誤差（用 `NSDecimalNumber` 的 `description`）。

- [ ] **Step 1: 寫測試**（用 `ZipTestReader` 讀回）：`testZipContainsRequiredParts`（`[Content_Types].xml`、`_rels/.rels`、`xl/workbook.xml`、`xl/_rels/workbook.xml.rels`、`xl/styles.xml`、每個分頁一個 `xl/worksheets/sheetN.xml`）、`testCRC32MatchesKnownVector`（"123456789" → 0xCBF43926）、`testCellsRoundTrip`（文字、數字、百分比、日期序號）、`testXMLEscapingAndControlCharacters`（`A&B <x> "q"`、換行、表情符號）、`testSheetNameSanitizing`（含 `/ \ ? * [ ] :` 與 40 字長名稱；全形「／」保留）、`testFileNameSanitizing`、`testFreezeAndAutoFilterPresent`、`testDecimalsFollowColumnKind`（JPY 0 位、USD 2 位）、`testVoidedAndTotalRowsUseDifferentStyles`、`testEmptySheetStillValid`。
- [ ] **Step 2: 跑測試確認失敗。**
- [ ] **Step 3: 實作**：`ZipStoreWriter`（local header／central directory／end record，store 方法、CRC32 自己算、檔名 UTF-8 旗標）；`XLSXWriter` 組各個 XML part。
- [ ] **Step 4: 跑測試確認通過。另外用一支暫時的腳本把一份工作簿寫到暫存目錄，以 `python3 -I -c "import zipfile…"` 檢查 zip 與 XML 可解析（沒有 Excel，結構驗證而已）。**
- [ ] **Step 5: Commit**「第 3 批：Excel 產生器（XLSXWriter，不壓縮 ZIP、無第三方套件）」

### Task 11: 四個工作簿 `ReportWorkbooks`

**Files:**
- Create: `Tilli/Service/Export/ReportWorkbooks.swift`
- Modify: `Tilli/Localizable.xcstrings`（分頁名、表頭、說明文字）
- Test: `TilliTests/ReportWorkbooksTests.swift`

**Interfaces:**
- Consumes: `ReportCalculator`（Task 5）、`XLSXWorkbook`（Task 10）、`TransactionVoidIndex`、`EventDataSource` 的資料。
- Produces:
```swift
struct WorkbookContext { let event: EventModel; let range: ReportTimeRange; let exportedAt: Date; let currency: Currency }
enum ReportWorkbooks {
    static func transactions(_ input: ReportInput, context: WorkbookContext) -> (fileName: String, workbook: XLSXWorkbook)
    static func products(_ input: ReportInput, context: WorkbookContext) -> (fileName: String, workbook: XLSXWorkbook)
    static func sales(_ input: ReportInput, context: WorkbookContext) -> (fileName: String, workbook: XLSXWorkbook)
    static func inventory(items: [InventoryProductItem], changes: [InventoryChangeModel], voidIndex: TransactionVoidIndex, products: [ProductModel], categories: [CategoryModel], context: WorkbookContext) -> (fileName: String, workbook: XLSXWorkbook)
}
```
- 分頁、欄位、順序、合計列、作廢規則、說明分頁內容完全照設計文件 §10.3～§10.6；金額欄表頭帶幣別（`實收金額(TWD)`，`Currency` 的代碼）；金額欄 `decimals` = 幣別小數位數；占比欄用 `SharePercentage`（金額占比）；檔名 `<標籤>_<場次>_<起>_<迄>.xlsx`（單日只一個日期）；每月彙總只在 `range.exceedsSixtyDays`；庫存狀態沿用 `InventoryProductItem`（超賣／低庫存 `< 3`／正常）；庫存異動只列有效作廢對應的回流（`InventoryLedger` 規則，沿用其判斷函式，不自己重寫）；庫存檔不含摘要、不列收銀裝置。交易明細／商品明細的商品與類別名稱用交易快照。

- [ ] **Step 1: 寫測試**：
  - `testTransactionSheetColumnOrderAndVoidRows`（欄位標題順序 17 欄；作廢列 `style == .voided`、實收空、作廢金額有值；恆等式 `原價 − 優惠 − 折扣 == 實收 + 作廢金額` 對每列成立）。
  - `testLineSheetSumsEqualTransactionSheetSums`（商品明細各金額欄加總 == 交易明細對應欄）。
  - `testDuplicateVoidUsesEarliestRecord`（作廢時間、裝置、原因取最早；庫存異動只列一次回流）。
  - `testProductsWorkbookSheetsAndTotals`（分頁名稱順序、合計列 == 摘要實收、套餐／組合分頁名「套餐／組合（已含於商品）」、沒賣出的列為 0）。
  - `testSalesWorkbookMonthlySheetOnlyOverSixtyDays`、`testSalesWorkbookSheetsTotalsMatchSummary`。
  - `testInventoryWorkbookHasNoDeviceColumnAndListsTransactionNumbers`。
  - `testSummaryRowsHaveCurrencyAndRange`、`testHeadersCarryCurrencyCode`（JPY、USD）。
  - `testFileNames`（單日／多日／場次名稱含特殊字元）。
  - `testSheetNamesAreExcelSafe`（所有分頁名稱 ≤ 31 字且不含禁用字元）。
  - `testEveryWorkbookEndsWithNotesSheetExceptInventorySummary`（庫存檔也有「說明」最後一頁；其他檔第一頁「摘要」最後一頁「說明」）。
- [ ] **Step 2: 跑測試確認失敗。**
- [ ] **Step 3: 實作四個函式與文字 key（`excel` 前綴；zh-Hant／en 都要）。**
- [ ] **Step 4: 跑測試確認通過。**
- [ ] **Step 5: Commit**「第 3 批：四個 Excel 工作簿（交易明細、商品績效、銷售分析、庫存）」

### Task 12: 匯出接線、移除 CSV

**Files:**
- Modify: `Tilli/ViewModel/ReportsPage/ReportsViewModel.swift`、`Tilli/ViewModel/InventoryPage/InventoryViewModel.swift`、`Tilli/View/EventsPage/EventWorkspaceView.swift`、`Tilli/ViewModel/ReportsPage/TransactionHistoryViewModel.swift`、`Tilli/Localizable.xcstrings`
- Delete: `Tilli/Service/CSVExporter.swift`、`TilliTests/CSVExporterTests.swift`
- Test: `TilliTests/ExportFlowTests.swift`

**Interfaces:**
- Consumes: `ReportWorkbooks`（Task 11）、`XLSXWriter.write`。
- Produces: `ReportsViewModel.prepareExport()`（依 `selectedTab` 產生對應檔案，把 URL 放進 `currentShareItems`；失敗時不分享並設 `showingExportFailed`）；`InventoryViewModel.prepareExport()`；移除 `ReportExportType`、`InventoryExportType`、`selectedExportType`、所有 `generate*CSV`／`create*CSVFileURL`、`ReportTimeRange.csvDateRangeText`（若已無使用）。報表頁與管理商品頁的匯出選單各改成**單一按鈕**「匯出 Excel」（`reportsExportExcel`／`inventoryChangeExportExcel`）；沒有資料時停用的規則不變；匯出成功提示不變。

- [ ] **Step 1: 寫測試**：`testPrepareExportProducesXlsxPerTab`（三個分頁各自的檔名前綴與分頁數）、`testInventoryPrepareExportProducesInventoryWorkbook`、`testExportUsesSelectedTimeRange`、`testNoCSVLeftInCode`（用 `git grep` 的等價：檢查 `Bundle` 內沒有 `CSVExporter` 符號不可行，改在 Step 4 用 grep 驗證）。
- [ ] **Step 2: 跑測試確認失敗。**
- [ ] **Step 3: 實作接線、刪除 CSV 程式與測試、清掉 `csv*` 文字 key（用腳本刪除沒有使用的 key；`reportsExport*`、`inventoryChangeExport*` 舊選項 key 一併清）。**
- [ ] **Step 4: 驗證**：`git grep -nE 'CSVExporter|generate[A-Za-z]*CSV|csvDateRangeText|\.csv"' -- Tilli TilliTests` 應無結果；跑 `ExportFlowTests`、建置。
- [ ] **Step 5: Commit**「第 3 批：匯出接上 Excel，移除所有 CSV」

### Task 13: 文件與全面驗證

**Files:**
- Modify: `docs/architecture/pages.md`、`docs/CONVENTIONS.md`、`docs/plans/FEATURE_PLAN_V2.md`、`CLAUDE.md`（若提到 `CSVExporter`）、`docs/superpowers/specs/2026-12-02-reports-and-export-design.md`（狀態與實作差異）

- [ ] **Step 1: 更新文件**：`pages.md`（交易明細、商品績效、銷售分析、管理商品頁的匯出說明）；`CONVENTIONS` 共用計算元件表（新增 `ReportCalculator`、`SharePercentage`、`BundleServings`、`XLSXWriter`／`ReportWorkbooks`，移除 `CSVExporter`，附版本記錄一列）；`FEATURE_PLAN_V2` 第 3 批狀態與「實作與計畫的差異」；設計文件加「實作與計畫的差異」小節。
- [ ] **Step 2: 檢查** `python3 scripts/build_docs.py --check` 與 `python3 scripts/check_field_classification.py` 通過。
- [ ] **Step 3: 全部測試** `xcodebuild test -project Tilli.xcodeproj -scheme Tilli -destination 'platform=iOS Simulator,name=iPhone 17'`，全數通過（模擬器卡在啟動時 `xcrun simctl shutdown all` 後重跑）。
- [ ] **Step 4: 模擬器目視**：三個報表分頁（單日、三天、超過 60 天的永久場次）、匯出一次每種檔案，確認分享視窗出現 `.xlsx`；把檔案用 Python（`zipfile`＋XML 解析）驗證結構；請使用者用 Excel／Numbers 實機驗收。
- [ ] **Step 5: Commit**「第 3 批：文件更新與驗證紀錄」
