# 管理商品頁改版 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 管理商品頁不再 lag，改成「清單 → 商品／套餐詳細頁 → 調整庫存面板」。

**Architecture:** 清單資料在 `InventoryViewModel` 算好存起來；商品、套餐詳細頁與調整面板各有自己的 ViewModel，資料從 `EventDataSource` 取、寫入經既有 Repository API；庫存調整經 `ProductRepository.updateProduct(stockChange:)` 一次存檔。

**Tech Stack:** SwiftUI、CoreData、XCTest（iOS Simulator iPhone 17）。

**Spec:** `docs/superpowers/specs/2026-12-07-inventory-ux-design.md`

## Global Constraints

- 遵守 `CLAUDE.md`、`docs/CONVENTIONS.md`（一頁一 VM、`EventDataSource`、寫入邊界、`<頁>AlertKind`、`String.localized`、檔案標頭 `Created by Peiyun on 2026/12/7.`）、`DESIGN.md`（圓角 12／16、間距 4／8／12／16／24、只用 DesignSystem token）。
- 使用者可見文字一律加進 `Tilli/Localizable.xcstrings`（zh-Hant＋en，`comment` 寫中文），程式裡 key 上方加中文註解；英文介面套餐 = Set、組合 = Combo。
- 不新增「只寫異動」「只改庫存」的公開 API；不改 CoreData。
- 測試：`xcodebuild test -project Tilli.xcodeproj -scheme Tilli -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:TilliTests/<Class>`；測試檔放 `TilliTests/ViewModel/InventoryPage/`。
- 每個 Task 結束 commit（使用者已同意這一批自行 commit）；commit 前 `python3 scripts/build_docs.py`（pre-commit 會 `--check`）。

## Review Focus

1. 超賣商品（庫存為負）打開調整面板：「−」不能按、按 ＋ 到 0 以上才能存、盤點填 0 以上可存。→ Task 1 `testOversoldNeedsZeroOrMoreToSave`。
2. 正負切換時原因自動換、選「其他調整」後又切方向仍保留（其他調整兩邊都可選）。→ Task 1 `testAdjustmentReasonSurvivesDirectionChange`。
3. 刪除商品／套餐後詳細頁要返回（VM 的 `product`／`bundle` 變 nil）。→ Task 4、5 的刪除測試。
4. 匯入覆蓋後停在詳細頁：資料要更新（`didReloadAfterImport`）。→ Task 4 `testDetailRefreshesAfterImportReload`。
5. 搜尋中隱藏 chip 列、清空後恢復；搜尋不到顯示空狀態。→ Task 6 `testSearchHidesChipRowAndFiltersSections`。

---

### Task 1: `StockAdjustmentEditor`；`StockChangeEditor` 只剩初始庫存；編輯表單拿掉庫存

**Files:**
- Create: `Tilli/ViewModel/InventoryPage/StockAdjustmentEditor.swift`
- Modify: `Tilli/ViewModel/InventoryPage/StockChangeEditor.swift`、`AddNewProductViewModel.swift`、`Tilli/View/InventoryPage/AddNewProductView.swift`
- Test: `TilliTests/ViewModel/InventoryPage/StockAdjustmentEditorTests.swift`；改 `InventoryValueTypeTests.swift`、`InventoryOversoldTests.swift`

**Interfaces — Produces:**
```swift
struct StockAdjustmentEditor: Equatable {
    enum Mode: Equatable { case delta, count }
    static let maxDigits = 9
    static let reasonOrder: [InventoryChangeReason]   // purchase, returnIn, inventoryLoss, damaged, expired, internalUse, adjustment
    static func isManualStockAllowed(_ newStock: Int, originalStock: Int) -> Bool  // 從 StockChangeEditor 搬來，規則不變
    let originalStock: Int
    var mode: Mode            // 預設 .delta
    private(set) var delta: Int
    private(set) var countText: String   // 初值：原庫存 ≥ 0 時為原庫存，否則 ""
    private(set) var reason: InventoryChangeReason   // 預設 .purchase
    var customReason: String
    init(originalStock: Int)
    var stockDelta: Int; var newStock: Int
    var canIncrement: Bool; var canDecrement: Bool
    mutating func increment(); mutating func decrement()
    mutating func setMode(_ mode: Mode); mutating func setCount(_ text: String)  // 只留數字、最多 9 位
    func isReasonEnabled(_ reason: InventoryChangeReason) -> Bool
    mutating func selectReason(_ reason: InventoryChangeReason)  // 不可選時不變
    var isOversold: Bool      // originalStock < 0
    var canSave: Bool
    func change(productId: UUID, timestamp: Date) -> InventoryChangeModel?  // canSave 才有
}
```
`StockChangeEditor` 改成 `init()`，只留 `quantity`、`formatQuantity`、`newStock`（≥ 0）、`stockDigits`／`shouldShowStockHint`、`change(productId:timestamp:)`（> 0 記進貨入庫）。

- [x] Step 1：寫 `StockAdjustmentEditorTests`：
  - `testPlusEnablesInboundReasonsOnly`（+1 後進貨、退貨、其他可選，盤損不可）
  - `testMinusSwitchesDefaultReasonToInventoryLoss`（選進貨後按 − 兩次 → reason == .inventoryLoss）
  - `testZeroDeltaDisablesAllReasonsAndSave`
  - `testAdjustmentReasonSurvivesDirectionChange`
  - `testAdjustmentNeedsNonBlankCustomReason`（"  " 不能存，"送樣品" 可以）
  - `testDecrementStopsAtZero`（原 1：按 − 一次後 canDecrement == false）
  - `testOversoldNeedsZeroOrMoreToSave`（原 −2：canDecrement false；+1 不能存；+2 可存；盤點 "0" 可存）
  - `testCountModeUsesDifferenceFromCurrentStock`（原 42、填 "40" → stockDelta −2、reason .inventoryLoss）
  - `testCountInputKeepsDigitsOnlyUpToNine`（"12a-3" → "123"；10 位截 9）
  - `testChangeCarriesCustomReasonOnlyForAdjustment`
- [x] Step 2：跑測試確認編譯失敗。
- [x] Step 3：實作 `StockAdjustmentEditor`；`StockChangeEditor` 刪掉編輯用成員；`AddNewProductViewModel`：`StockChangeEditor()`，`isValid` 只在新增時檢查庫存，編輯時 `stock: editing.stock`、不傳 `stockChange`；`AddNewProductView` 庫存區塊只在新增顯示（拿掉原因 Picker、異動提示、超賣提示）。
- [x] Step 4：改 `InventoryValueTypeTests`（刪 `testEditingRecordsDeltaWithChosenReason`、`testOversoldOriginalValueIsKeptUntilEdited`，`testManualStockMustBeNonNegativeUnlessUnchangedOversold` 改呼叫 `StockAdjustmentEditor.isManualStockAllowed`）、`InventoryOversoldTests`（刪表單編輯庫存的測試，保留商品超賣判斷與裝置名稱），加 `testEditingProductKeepsStockAndRecordsNoChange`（`ProductEditLockTests` 的 fixture：編輯價格後庫存不變、異動筆數不變）。
- [x] Step 5：跑 `StockAdjustmentEditorTests`、`InventoryValueTypeTests`、`InventoryOversoldTests`、`ProductEditLockTests` 全過。
- [x] Step 6：commit。

### Task 2: `InventoryChangeHistory`

**Files:** Create `Tilli/ViewModel/InventoryPage/InventoryChangeHistory.swift`；Test `InventoryChangeHistoryTests.swift`

**Interfaces — Produces:**
```swift
struct InventoryChangeDay: Identifiable, Equatable { let id: Date /* 當天 00:00 */; let entries: [InventoryChangeEntry] }
enum InventoryChangeEntry: Identifiable, Equatable {
    case sales(InventorySalesSummary)   // id: "sales-<day>"
    case change(InventoryChangeModel)
    var latest: Date
}
struct InventorySalesSummary: Equatable { let total: Int; let count: Int; let first: Date; let last: Date; let changes: [InventoryChangeModel] /* 新到舊 */ }
enum InventoryChangeHistory {
    static func days(_ changes: [InventoryChangeModel], in interval: DateInterval, calendar: Calendar) -> [InventoryChangeDay]
}
```
- [x] Step 1：測試 `testSalesOfADayMergeIntoOneEntry`（3 筆銷售 −1、−2、−1 → total −4、count 3）、`testManualChangesStayIndividual`、`testDaysAndEntriesAreNewestFirst`（銷售列以最後一筆時間排序）、`testChangesOutsideRangeAreDropped`（半開區間 `containsHalfOpen`）。
- [x] Step 2–4：失敗 → 實作 → 通過。
- [x] Step 5：commit。

### Task 3: 調整庫存面板

**Files:** Create `ViewModel/InventoryPage/StockAdjustmentViewModel.swift`、`View/InventoryPage/StockAdjustmentView.swift`；Test `StockAdjustmentViewModelTests.swift`

**Interfaces — Produces:**
```swift
@MainActor final class StockAdjustmentViewModel: ObservableObject {
    init(product: ProductModel, today: @escaping () -> Date = { Date() })
    @Published var editor: StockAdjustmentEditor
    @Published var saveFailedMessage: String?
    var previewText: String; var differenceText: String?; var oversoldHint: String?
    func save(using productRepository: ProductRepository) -> Bool   // 一次存檔；失敗設 saveFailedMessage
}
struct StockAdjustmentView: View { init(product: ProductModel, onSaved: @escaping () -> Void) }
```
- [x] Step 1：測試（in-memory container，比照 `InventoryDeletionFlowTests` 的 fixture）：`testSavingWritesStockAndOneChangeTogether`（10 → +5 原因進貨：stock 15、多一筆 change +5 `.purchase`）、`testSaveRefusedWhenNotSavable`（delta 0 回 false、什麼都不寫）、`testNotOwnerCannotSave`（場次擁有者是別台 → false、`saveFailedMessage` 非 nil、stock 不變）。
- [x] Step 2–4：失敗 → 實作（商品 = 原 product 只改 `stock`）→ 通過。View：分段控制、固定高度內容區、7 個原因 chip（`TagLabel` 不適用，用膠囊按鈕，選中黑底白字、不可選 opacity 0.3）、其他調整輸入框、儲存（primary 黑色、`canSave` false 時停用）、失敗 alert。`presentationDetents([.medium, .large])`。
- [x] Step 5：commit。

### Task 4: 商品詳細頁

**Files:** Create `ViewModel/InventoryPage/InventoryProductDetailViewModel.swift`、`View/InventoryPage/InventoryProductDetailView.swift`、`View/Components/RepriceReminderAlert.swift`；Test `InventoryProductDetailViewModelTests.swift`（由 `InventoryDeletionFlowTests` 的商品部分搬來）

**Interfaces — Produces:**
```swift
enum InventoryProductDetailAlertKind: Identifiable { case confirmRestore, confirmDisable, confirmDelete(title: String?, message: String), reminder(String) }
@MainActor final class InventoryProductDetailViewModel: ObservableObject {
    init(dataSource: EventDataSource, productId: UUID)
    @Published private(set) var product: ProductModel?     // nil = 已刪除 → View 返回
    @Published var selectedTimeRange: ReportTimeRange      // didSet 重算 days
    @Published private(set) var days: [InventoryChangeDay]
    @Published private(set) var expandedSalesDays: Set<Date>; func toggleSales(_ day: Date)
    @Published var alert: InventoryProductDetailAlertKind?
    @Published var showsRepriceReminder: Bool
    private(set) var showsDeviceNames: Bool
    var isEditable: Bool; var canDelete: Bool; var stockStatus: (text: String, isAlert: Bool)?
    var today: () -> Date; var event: EventModel
    func updateRepositories(productRepository: ProductRepository)
    func loadData()
    func handleDisableAction(); func handleRestoreAction(); func handleDeleteAction()
    func confirmAlert(_ kind: InventoryProductDetailAlertKind); func alertDidDismiss()
    func noteRepriceSaved(); func presentPendingRepriceReminder()
}
extension View { func repriceReminderAlert(isPresented: Binding<Bool>, dataSource: EventDataSource) -> some View }
```
- [x] Step 1：搬測試（`testDeleteConfirmationListsImpact`、`testDeleteConfirmationWithoutImpactKeepsPlainText`、`testConfirmedDeleteCascadesAndClearsProduct`、`testOnlyUnsoldProductsCanBeDeleted`、`testFailureMessageShownAfterConfirmationCloses`、`testRestoreAndDisableStillWorkAfterFailedDelete`），新增 `testDaysFollowSelectedTimeRange`、`testDetailRefreshesAfterImportReload`。
- [x] Step 2–4：失敗 → 實作（邏輯從 `InventoryViewModel` 搬，不另寫一份）→ 通過。View：nav ⋯ 選單、庫存卡片、調整庫存按鈕（sheet `StockAdjustmentView`，存檔後 `loadData` 與 `onChanged`）、`ReportTimeRangeSelector`、`LazyVStack` 異動、編輯 → `navigationDestination(isPresented:)` 推 `AddNewProductView`；`product == nil` 時 `dismiss()`；`repriceReminderAlert`。
- [x] Step 5：commit。

### Task 5: 套餐詳細頁

**Files:** Create `ViewModel/InventoryPage/InventoryBundleDetailViewModel.swift`、`View/InventoryPage/InventoryBundleDetailView.swift`；Test `InventoryBundleDetailViewModelTests.swift`（由 `InventoryDeletionFlowTests` 套餐部分、`BundleImageLifecycleTests` 的刪除呼叫改過來）

**Interfaces — Produces:**
```swift
enum InventoryBundleDetailAlertKind: Identifiable { case confirmDelete(name: String), reminder(String) }
@MainActor final class InventoryBundleDetailViewModel: ObservableObject {
    init(dataSource: EventDataSource, bundleId: UUID)
    @Published private(set) var bundle: BundleModel?
    @Published private(set) var members: [InventoryProductRowItem]   // Task 6 定義；依 productIds 順序
    var statusText: String; var statusIsAlert: Bool; var priceText: String; var comboCountText: String?
    @Published var alert: InventoryBundleDetailAlertKind?
    @Published var showsRepriceReminder: Bool
    private(set) var deletedNeedingReprice: Bool
    func updateRepositories(bundleRepository: BundleRepository); func loadData()
    func toggleDisabled(); func handleDeleteAction(); func confirmAlert(_:); func alertDidDismiss()
    func noteRepriceSaved(); func presentPendingRepriceReminder()
}
```
（Task 6 的 `InventoryProductRowItem` 先在這裡建立，Task 6 共用。）
- [x] Step 1：測試 `testMembersFollowProductOrderWithStock`、`testStatusShowsWarningOrSellable`、`testFailedDeleteShowsMessageAfterDialogCloses`、`testFailedDisableShowsMessageDirectly`、`testDeleteClearsBundleAndNotesRepriceWhenShared`（實際：刪除寫在 `testDisableAndDeleteUpdateTheBundle`；改價提醒改由清單判斷，測在 `RepriceReminderTests`）。
- [x] Step 2–4：失敗 → 實作 → 通過。View：成員點了推入 `InventoryProductDetailView`（`navigationDestination(item:)`），商品頁不連回套餐。
- [x] Step 5：commit。

### Task 6: 清單（效能＋A2＋搜尋）

**Files:** Modify `InventoryViewModel.swift`、`InventoryView.swift`、`SectionedScrollView.swift`、`EventsView.swift`；Create `ViewModel/InventoryPage/InventoryListRows.swift`、`View/InventoryPage/InventoryProductRow.swift`、`InventoryBundleRow.swift`、`View/Components/SearchField.swift`；Delete `InventoryProductCard.swift`、`InventoryBundleCard.swift`；Test 改 `InventorySectionTests.swift`、刪 `InventoryDeletionFlowTests.swift`（已搬完）

**Interfaces — Produces:**
```swift
struct InventoryProductRowItem: Identifiable, Equatable { id, name, priceText, stockText, isLowStock, isDisabled, thumbnail: UIImage? }
struct InventoryBundleRowItem: Identifiable, Equatable { id, name, priceText, summary, warning: String?, isDisabled, isCombo, thumbnail: UIImage? }
final class InventoryThumbnailCache { func image(for id: UUID, data: Data?) -> UIImage? }  // 同 id 同 data 不重解
struct InventoryListSection: Identifiable, Equatable { let id: InventorySectionID; let title: String; let products: [InventoryProductRowItem]; let bundles: [InventoryBundleRowItem] }
// InventoryViewModel
@Published var searchText: String                 // didSet rebuildSections()
@Published private(set) var sections: [InventoryListSection]
var sectionIDs: [InventorySectionID]; var isSearching: Bool; var isSearchEmpty: Bool
func prepareExport() async -> Bool               // range = .all
```
- [x] Step 1：測試：`InventorySectionTests` 改讀 `sections`；新增 `testSearchHidesChipRowAndFiltersSections`、`testThumbnailDecodedOnceForSameData`、`testExportCoversWholeEvent`（`ExportFlowTests` 若有引用時間範圍一併改）。
- [x] Step 2–4：失敗 → 實作 → 通過。移除 `selectedTimeRange`、`toggleExpanded`、`filteredChanges`、`showsDeviceNames`、商品／套餐操作與 alert；`applySnapshot` 不再算異動。
- [x] Step 5：commit。

### Task 7: 工作區接線

**Files:** Modify `EventWorkspaceView.swift`、`InventoryView.swift`（`InventoryFormTarget` 只剩 `.new`、`.newBundle`；新增 `InventoryDetailTarget`）

- [x] Step 1：`@State inventoryDetail: InventoryDetailTarget?` → `navigationDestination(item:)` 推兩個詳細頁（`onChanged: inventoryVM.loadData`；套餐刪除且需改價 → `inventoryVM.noteRepriceSaved()`）；改價提醒改用 `repriceReminderAlert`。
- [x] Step 2：build＋全部測試通過。
- [x] Step 3：commit。

### Task 8: 文件

- [x] 依 spec §5 更新各文件；`python3 scripts/build_docs.py`；全部測試；commit。
