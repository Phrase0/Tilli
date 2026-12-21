# Tilli 開發規範

本文件是長期維護用的規範，所有新頁面和重構都必須遵守。

---

## 資料同步規範（暫緩）

> **暫緩**：2026-11-12 起沒有雲端同步（第 1 批移除 Firebase 同步與登入，第一版只做本機）。以下「頁面間資料同步」（`onAppear` + 重新載入）仍然有效；雲端同步規劃見 `docs/plans/SYNC_ARCHITECTURE_V2.md`。

### 核心原則

**頁面間同步一律走 `onAppear` + Repository 重新載入。不用 Combine 轉發、不用 refreshID hack、不用 Binding 跨頁回寫。**

### 四條規則

#### 規則 1：ViewModel 用 `@StateObject` 建立，用 `@Published` 暴露狀態

每個頁面自己建 ViewModel，不從外面傳進來。

```swift
// 正確
struct EventsView: View {
    @StateObject private var eventsVM = EventsViewModel()
}

// 錯誤 — 不要從父層傳 ViewModel
struct EventsView: View {
    @ObservedObject var eventsVM: EventsViewModel  // 不要這樣
}
```

**例外 1：** 子元件（非獨立頁面）可以用 `@ObservedObject` 接收父層的 ViewModel。判斷標準：如果這個 View 有自己的 NavigationStack push（是獨立頁面），就用 `@StateObject`；如果只是頁面內的一個元件，就用 `@ObservedObject`。

**例外 2（場次工作區的共用資料源）：** 同一個場次底下的多個分頁（POS／庫存／報表）可以共用一個
`EventDataSource`（`ObservableObject`），由場次工作區建立後往下傳，各分頁的 ViewModel 從它取資料。

- **實作**：`Data/EventDataSource.swift`。由 `EventWorkspaceView.init` 建立一份，
  同時傳給 `InventoryViewModel` / `POSViewModel` / `ReportsViewModel`（三張報表子 VM 也共用同一份）；
  Repository 在容器的 `onAppear` 用 `attach(...)` 注入（`@EnvironmentObject` 在 `init` 取不到）。
- **ViewModel 從它取資料的方式**：在自己的 `load*()` 裡呼叫 `dataSource.reload()` 再複製快照，
  **不要**用 Combine 訂閱 `dataSource` 回推 —— 那會踩到下面「禁止 pattern」表的第一條。
  `event`／`categories`／`products` 一定**一起**更新，這是 A3 的修正重點。
- **切換篩選條件不要重載**：`ReportsViewModel` 分成 `reloadAllData()`（進頁面用，有存檔才查 DB）
  與 `loadAllData()`（只重算，純記憶體篩選）。時間範圍存在 `ReportsViewModel.timeRange`（`@Published`），
  改變時由 `didSet` 呼叫 `loadAllData()`：資料沒變，不該查 DB。
- **適用範圍僅限場次工作區內**，其他頁面一律遵守規則 1 與規則 2。
- **理由**：這些分頁看的是同一份資料，各自 `onAppear` 重載會造成三個實際問題 ——
  ① 商品每次現查、類別卻來自傳入的 `event` 快照，一新一舊；
  ② 報表三個方法各自查一次 DB；
  ③ `event` 的新鮮度機制不一致（POS 用 `@Binding`、庫存用值複製 + View 層 `onChange` 補救）。
- 詳見 `FEATURE_PLAN_V1.md` §1.1（A2／A3／A5）與 §2.2。

#### 規則 2：跨頁面資料同步一律走 `onAppear` + Repository 重新載入

```swift
.onAppear {
    eventsVM.updateDataManagers(
        eventRepository: eventDataManager,
        transactionDataManager: transactionDataManager,
        productRepository: productRepository,
        qrCodeRepository: qrCodeRepository
    )
    eventsVM.load()
}
```

畫面只讀 ViewModel 的 `@Published` 結果：不在畫面裡直接讀 Repository 的清單（例如 `eventRepository.events`），也不在 `body` 裡呼叫 Repository 現算（例如每張卡片查一次交易摘要）。前者在別的 Repository 寫入時不會更新；後者在 Repository 傳入前算出空值且不會重畫，每次重畫也都重查資料庫。場次頁（`EventsViewModel.load()`）與收銀、交易紀錄、最近刪除都照這個寫法。

**唯一的例外：匯入。** 匯入（覆蓋、合併）是從匯入視窗寫進資料庫，使用者可能還停在某一頁，`onAppear` 不會觸發。所以匯入成功後發 `localDataDidChange`：場次列表、`QRCodeRepository` 直接收這個通知重新載入；場次工作區裡的分頁由 `EventDataSource` 收通知重新載入後發 `didReloadAfterImport`，收銀、管理商品、報表的 ViewModel 收到就用資料源目前的資料重整畫面（不再查一次 DB）。新增會在畫面上留一份資料副本的分頁時，也要接 `didReloadAfterImport`（2026-11-27：幫手停在商品頁時合併擁有者的檔，被刪掉的商品要切頁才消失）。

**不要用的 pattern：**

| 禁止 pattern | 原因 | 替代方式 |
|-------------|------|---------|
| Combine `objectWillChange.sink` 轉發子 VM | 複雜、要管理 cancellables | 頁面各自有 VM，不需轉發 |
| `@State refreshID = UUID()` 強制刷新 | hack，不直覺，難維護 | `onAppear` 重新載入 |
| `@Binding` 跨頁面層層傳遞 | 多入口時容易斷、Calendar 用 `.constant` 不會回寫 | `let event` + Repository 直接更新 |
| `onChange(of: repository.updateTrigger)` | 手動觸發器，容易遺漏 | `onAppear` 重新載入 |

#### 規則 3：Repository 層用 `@EnvironmentObject` 注入，ViewModel 在 `updateDataManagers()` 接收

Repository（`EventRepository`、`ProductRepository`、`BundleRepository`、`TransactionRepository`、`InventoryChangeRepository`…）與跨資料的寫入者（`LedgerWriter`、`EventDuplicator`）在 `TilliApp.swift` 建立，透過 `.environmentObject()` 注入。 會員狀態的 `MembershipStore` 也這樣注入：View 讀 `status`，ViewModel 只收 `FeatureAccess`（`membershipStore.access(passes:)`）。看廣告的 `AdPassStore`（通行）與 `RewardedAdPlayer`（播放器）也在 `TilliApp` 各建立一份、這樣注入。

View 層在 `onAppear` 呼叫 `viewModel.updateDataManagers(...)` 把 Repository 傳給 ViewModel。

```swift
struct VoidTransactionView: View {
    @EnvironmentObject var ledgerWriter: LedgerWriter
    @StateObject private var viewModel: VoidTransactionViewModel

    var body: some View {
        content
            .onAppear { viewModel.updateDataManagers(ledgerWriter: ledgerWriter) }
    }
}
```

方法名大多是 `updateDataManagers(...)`；只收一個寫入者時用對應的名字（例：`DuplicateEventViewModel.updateDuplicator(_:)`）。場次工作區的分頁不收 Repository，資料經 `EventDataSource`（容器在 `onAppear` 呼叫 `dataSource.attach(...)`）。

#### 規則 4：頁面內即時反應用 `@Published`，跨頁面用 `onAppear` 重新載入

| 場景 | 機制 | 範例 |
|------|------|------|
| POS 加減數量 | `@Published quantities` → UI 即時更新 | 同一頁，不涉及跨頁 |
| POS 結帳完成 | `.onChange(of: completedCheckoutAmount)` → `clearAllQuantities()`、`loadProducts()` | 同一頁，結帳視窗回報金額後重新載入 |
| 管理商品新增商品後切到收銀 | POS 的 `onAppear` → `loadProducts()` | 跨分頁，切回收銀時觸發 |
| 場次列表的交易筆數與金額 | `EventsView` 的 `onAppear` → `EventsViewModel.load()`（`TransactionRepository.effectiveSummaries`） | 跨頁，從工作區 pop 回來時觸發 |

### 同步流程圖

```
用戶操作 → ViewModel 方法 → Repository 寫入（CoreData）
                                    ↓
                              資料已持久化
                                    ↓
用戶導航到另一頁 → onAppear → loadData() → 從 Repository 讀取最新資料
                                    ↓
                            @Published 更新 → UI 刷新
```

### 已知取捨

- **放棄即時跨頁同步：** 例如在 POS 結帳後，場次列表的交易筆數與金額不會即時更新，要等 pop 回去 `onAppear` 才更新。但因為 NavigationStack 一次只看一頁，用戶感知不到差異。
- **每次進頁面都會重新載入：** 效能影響極小，因為都是 CoreData 本地查詢（毫秒級）。

---

## 共用計算元件：不要再各自實作

以下計算各自只有**一份實作**，新程式碼一律呼叫它們，不要在 ViewModel／View 裡重寫。
（2026-09-12 第 1 批建立，來源見 `FEATURE_PLAN_V1.md` §2）

| 元件 | 位置 | 取代了什麼 | 不准再出現 |
|------|------|-----------|-----------|
| `TransactionIndex` | `Service/Transaction/` | 5 個各自全表掃描的 `hasTransaction` | 自己寫迴圈找 `transaction.items` 判斷有沒有賣過 |
| `TransactionVoidIndex` | `Service/Transaction/` | 各處自己判斷交易有沒有作廢 | 在 VM／View 自己比對 `transactionId` 或另查作廢紀錄過濾（「交易是否作廢／有效交易」唯一來源） |
| `EventDataSource`（進頁面用 `reloadIfNeeded()`，有存檔才重讀；`dataVersion` 讓畫面判斷要不要重算） | `Data/` | 各分頁自己 fetch products/transactions；每次進頁面都重讀並重算（上千筆時進報表頁約 0.5 秒） | 場次工作區內另外呼叫 Repository 讀資料；進頁面就無條件 `reload()`（寫入之後要立刻看到的地方才用 `reload()`） |
| `DiscountCalculator`（`total`、`applied` 都要傳 `currency`） | `Service/Checkout/` | 8 處 `switch discountType`；百分比折扣後的總額沒取整，客人付 50、帳上記 49.5（2026-12-03 改成折後金額先取整到幣別最小單位，折扣記差額） | `switch` 折扣型別；自己算 `value / 100`；折扣金額不取整就寫進交易 |
| `ReportCalculator`（`sales`、`products`、`qrCodeName`）＋ `ReportModels` | `Service/Analytics/ReportCalculator.swift`、`Model/Analytics/ReportModels.swift` | 報表所有數字的唯一計算（2026-12-02 第 3 批）：實收、付款方式（依收款碼 id 合併）、每日、每月、時段、商品、套餐／組合份數、類別、未售出；畫面與 Excel 都讀它的結果 | 在 ViewModel／View／Excel 自己累加報表數字；自己判斷作廢（一律走 `TransactionVoidIndex`）；自己組商品、類別、收款碼的顯示名稱 |
| `SharePercentage`（`split`、`text`） | `Service/Analytics/SharePercentage.swift` | 報表占比一律最大餘數法，合計 100；有值但算出 0 顯示「<1%」（第 3 批） | `Int(x * 100 / total)` 捨去小數 |
| `BundleServings`（`fixedServings`、`comboGroups`） | `Service/Bundle/BundleServings.swift` | 套餐份數、組合組數的唯一實作，交易明細頁與報表共用（第 3 批） | 自己取成員 `quantity` 最小值；按列加總 `bundleGroupCount`（涵蓋列每列都帶同一個組數，會重複算） |
| `XLSXWriter`／`ZipStoreWriter`／`ReportWorkbooks` | `Service/Export/` | 匯出只出 Excel（`.xlsx`，無第三方套件）：`XLSXWriter.data(for:)` 產生位元組（不寫檔）、`ReportWorkbooks` 排四個檔案的分頁與欄位（交易明細、商品績效、銷售分析、庫存）。取代 `CSVExporter`（第 3 批） | 再做 CSV 匯出；在 ViewModel 自己組欄位或寫檔；用 `FileManager.default.temporaryDirectory` 自己寫匯出檔（一律 `ExportFileStore`） |
| `ProductModel.isAvailableForSale(in:)` | `Service/Inventory/ProductAvailability.swift` | POS 的兩層停用判斷 | `categories.first(where:)?.isDisabled == false`（找不到時會靜默隱藏） |
| `[CategoryModel].active` / `.disabled` | 同上 | 5 處 `filter { !$0.isDisabled }.sorted { ... }` | 自己過濾＋排序類別 |
| `[TransactionModel].summary` / `.total` | `Model/Domain/TransactionModel+Summary.swift` | 2 種不同的加總寫法 | `reduce { $0 + $1.totalAmount }`（原生 `+` 捨入可能不同） |
| `[SummaryItemModel].subtotal` | `Model/Domain/SummaryItemModel.swift` | 3 處重複 reduce | 自己 reduce 算小計 |
| `RevenueAllocator` | `Service/Checkout/` | 報表端 3 處各自按比例攤提折扣（2026-10-08 第 4 批） | 報表裡用 `item.total / subtotal` 算比例；報表讀 `appliedDiscounts` 重算每項折扣 —— 一律讀 `item.actualRevenue`／`item.allocatedDiscount` |
| `BundleValidator` | `Service/Bundle/BundleValidator.swift` | （新）套餐／組合價格與欄位驗證；改價守衛（`bundlesViolated(byPrice:)`、`bundles(referencing:)`） | 在 Form VM／Repository 各自算「成員原價合計」或價格上限；各處自己判斷改價會不會讓套餐比原價還貴 |
| `BundleDeletionImpact`（`impact(ofDeleting:bundles:activeProductIds:)`、`applied(to:)`、`confirmationMessage(for:)`）＋`SoftDeleteOps.applyBundleImpact` | `Service/Bundle/BundleDeletionImpact.swift`、`Data/CoreData/SoftDelete.swift` | 刪除商品／類別對套餐、組合的影響（2026-11-13 第 1 批 Task 11）：套餐一併刪除；組合拿掉候選，剩下未刪除的候選（含已下架）不足 N 時一併刪除。確認視窗文字與 Repository 的連帶處理用同一份答案，與商品／類別軟刪除同一次存檔（一併刪除的套餐標 `deletedAt`、清 `imageData`） | 在 VM／Repository 自己判斷「被套餐引用的商品／類別能不能刪」或自己改 `CDBundleEntity`；在 View 自己組影響文字 |
| `BundleAvailability`（`check`、`isListedOnPOS`、`remainingStock`、`invalidLines`、`comboWarning`、`BundleUnavailableReason.displayText`） | `Service/Bundle/BundleAvailability.swift` | （新）套餐可用性、收銀頁要不要列出（下架就藏、缺貨就灰）、購物車庫存雙向佔用、管理頁警告文字 | 在 View／VM 自己展開套餐成員算庫存或可售；自己判斷收銀頁要不要顯示套餐；自己寫「缺貨／已下架」文字（一律用 `displayText`）；**組合**列的 ⚠️ 用套餐規則（組合要看可賣候選庫存合計，一律走 `comboWarning`） |
| `ComboApplier` | `Service/Bundle/ComboApplier.swift` | （新）`.chooseAny` 自動套用 | 在 View／VM 自己算組合折抵、自己挑「最貴的 N 個」；自己排序比較「單價／N」（用 `MoneyHelper.multiply` 交叉相乘，不做除法） |
| `CartPricing` | `Service/Checkout/CartPricing.swift` | （新）購物車定價：套餐列、商品列、組合、整筆折扣、總計、`summaryItems` | 在 POS／結帳 VM 自己累加小計、總計或「省多少」（省 = 小計 − 總計）；自己把套餐展開成成員 `SummaryItemModel`；折扣基準自己重算（一律用 `CartPricing.discountBase`／`CartPricing.discountBase(subtotal:deductions:)`；收銀頁折扣上限提示與 `CheckoutRecorder` 也走它） |
| `CheckoutRecorder` | `Service/Checkout/CheckoutRecorder.swift` | 兩個付款 VM 各自攤提＋建交易＋算庫存異動 | 付款 VM 自己呼叫 `RevenueAllocator`、自己建 `TransactionModel`、**自己累加 `stockUpdates`**（同商品多筆要累加，曾因此少扣庫存）、自己建套餐的 `InventoryChange` |
| `VoidRecorder`（`makeRecord`、`stockUpdates`） | `Service/Transaction/VoidRecorder.swift` | 作廢寫入的唯一計算：組出作廢紀錄與作廢回流異動（只取這筆交易的 `.salesOut`）、回流後的庫存；已作廢、沒選原因或回流一律拒絕。寫入經 `LedgerWriter.recordVoid` | 作廢 VM 自己組 `TransactionVoidModel` 或回流異動、自己算回流庫存 |
| `CheckoutSubmitter`（`submit(snapshot:method:qrCode:now:)` → `CheckoutOutcome`）＋ `CheckoutAlerts` | `ViewModel/POSPage/CheckoutSubmitter.swift` | 結帳送出的唯一路徑（2026-12-05 重構 Task 5.4）：現金與電子支付共用日期檢查（補記帳用 `PaymentSnapshot.occurredAt`，否則用現在）、讀目前庫存、`CheckoutRecorder` 組交易、`LedgerWriter.recordCheckout`；沒有寫入點或日期不在場次期間一律拒絕、什麼都不寫。持有 Repository 實例，所以放 ViewModel 資料夾、不放 Service | 付款 VM 自己讀庫存字典、自己呼叫 `CheckoutRecorder`／`LedgerWriter.recordCheckout`；只在訂單摘要檢查日期、送出時不檢查；用 `Date()` 而不是補記帳日期檢查 |
| `InventoryLedger`／`StockRecalculator` | `Service/Inventory/InventoryLedger.swift`、`Data/CoreData/StockRecalculator.swift` | （新）庫存的唯一推導（2026-11-12 第 1 批）：`stock` = 該商品所有異動加總，可以是負數（超賣，只由結帳產生；手動調整庫存的結果只能是 0 以上，`StockAdjustmentEditor.isManualStockAllowed`；編輯商品不動庫存，超賣的負數照存）；`.voidRestock` 只計入有效作廢（`voidId` 等於 `TransactionVoidIndex` 查到的作廢 id）；`StockRecalculator` 不存檔，備份復原與合併和其他寫入同一次存檔 | 庫存一律由 `InventoryLedger` 推導：不准 `max(…, 0)` 夾庫存；不准在別處自己加總異動或重算 `stock`；重複作廢不准各自判斷要不要回補 |
| `MoneyHelper.sanitizeInput(_:currency:maxIntegerDigits:)` | `Utilities/Helpers/MoneyHelper.swift` | 商品表單、套餐表單、現金收款 3 份各自的金額輸入整理（2026-10-29） | 在 VM 自己 `filter { $0.isNumber \|\| $0 == "." }`、自己截小數位 |
| `MoneyHelper`（`enum`，不建實例）：`rounded(_:currency:)`、`round`（預設 `.plain`，同幣別規則）、`toChartDouble` | `Utilities/Helpers/MoneyHelper.swift` | （2026-12-04 重構 Task 4.3）取整到幣別最小單位只有 `rounded(_:currency:)` 一份；轉 `Double` 只給圖表／比例長條用 | 自己建 `NSDecimalNumberHandler` 取整（例：現金收款的總額）；金額用原生 `/` 除（例：Excel 占比 `Decimal(x) / 100`）；把 `toChartDouble` 的結果拿去算錢 |
| `ImageProcessor`（`processForLocal(_:type:)`、`cropToSquare`） | `Utilities/Helpers/ImageProcessor.swift` | （2026-12-04 重構 Task 4.3）圖片轉正、裁正方形、壓縮的唯一實作：選圖器用 `cropToSquare`，ViewModel 存檔前用 `processForLocal`（商品、套餐、頭貼 `.thumbnail` 200pt JPEG、收款碼 `.qrCode` 512pt PNG；尺寸是點，輸出像素再乘螢幕倍率）。Model 只存 `Data`，顯示時由 View／VM 用 `UIImage(data:)` 解 | Model 持有 `UIImage` 或在 setter 裡壓縮；選圖器或 VM 自己寫裁切／轉正；同一張圖壓縮兩次 |
| `EventModel.currencyValue` | `Model/Domain/EventModel.swift` | 場次幣別轉 `Currency`（未知代碼用 TWD）；原本各 VM 各寫一份 `Currency(rawValue: event.currency) ?? .twd`（2026-12-04） | 手上有 `EventModel` 還自己 `Currency(rawValue: event.currency) ?? .twd` |
| `BundleModel.memberNames(in:)` | `Model/Domain/BundleModel.swift` | 收銀頁套餐卡片與管理商品頁套餐列各自查成員名稱（2026-12-05 重構 Task 5.3） | 在 View／VM 自己 `productIds.compactMap { products.first … }` 組成員名稱 |
| `InventoryRules.lowStockThreshold` | `Service/Inventory/InventoryRules.swift` | 低庫存門檻寫死的 `< 3`（2026-12-05 重構 Task 5.3） | 在卡片、Excel 或 VM 寫死低庫存的數字 |
| `ReportTimeRange.allowedStartRange(event:)`／`allowedEndRange(event:now:)`、`RangeType.displayName` | `Model/Domain/ReportTimeRange.swift` | 時間範圍選擇器自己算自訂日期的可選範圍（無限期 90 天、強制解包）與選單文字（2026-12-05 重構 Task 5.3） | 在 View 自己算自訂起訖日的上下限或 `switch` 範圍類型組文字 |
| `joinedAsList()`／`joinedAsBundleMembers()` | `Extensions/Sequence+LocalizedJoin.swift` | 6 處寫死的全形「、」「＋」（2026-10-29） | `joined(separator: "、")`、`joined(separator: "＋")` 這類寫死的使用者可見分隔符（`print` 除外）；也不要用 `ListFormatter`（跟系統語言走，不跟 App 語言） |
| `TagLabel` | `View/Components/TagLabel.swift` | 各畫面自己畫的小標籤（4px 圓角、垂直內距 2，不符 DESIGN.md）（2026-10-29） | 自己用 `RoundedRectangle(cornerRadius: 4)`／`.padding(.vertical, 2)` 畫「已下架／套餐／含組合」這類中性標籤。⚠️ View 裡的 helper **不可命名為 `tag`**：會被解析成 SwiftUI 的 `View.tag(_:)`，把整個 View 包進自己而無限遞迴閃退 |
| `TransactionBreakdown` | `Service/Transaction/TransactionBreakdown.swift` | （新）交易明細／摘要的顯示資料 | 歷史畫面（明細頁、卡片）從場次設定重算套餐價或組合折抵；自己 `reduce` 算明細小計。**只准讀交易快照**（`bundleDiscount`、`bundleKind`、`appliedDiscounts`） |
| `SectionedScrollView`／`SectionChipRow`／`SectionHighlight`／`SectionScrollState`／`onUserScroll` | `View/Components/SectionedScrollView.swift`、`SectionChipRow.swift` | 管理商品頁自己畫的 chip 列與收銀頁私有的捲動收合（2026-11-04） | 頁面自己做區塊 chip 列或捲動追蹤（一律用 `SectionedScrollView`）；chip 的身分（`ForEach` id 或 `.id`）與區塊 id 相同（點 chip 會捲動 chip 列而不是商品列表）；`ScrollViewReader` 同時包住 chip 列與商品列表；自己寫偵測手指捲動的手勢 |
| `PaymentQRCodePreference` | `Data/Local/PaymentQRCodePreference.swift` | （新）收款碼的「這台」偏好（2026-11-12 第 1 批；2026-11-17 拿掉預設收款碼）：場次上次用的、`resolve`（場次上次用的 → 排序第一個，指到已刪除的就用排序第一個） | 在 VM／View 自己讀寫場次上次用的收款碼；把這些寫進 CoreData／場次資料；自己決定電子支付預設顯示哪一個 |
| `QuantityStepper` | `View/Components/QuantityStepper.swift` | 收銀頁列表／格狀卡片、套餐卡片各自的 `minus.circle.fill`／`plus.circle.fill` 增減列（2026-10-29） | 卡片或訂單摘要自己畫 ＋/− 按鈕列；自己管「哪一項展開」（一律用 `POSViewModel.expandedItem`／`increment`／`decrement`／`canIncrement`） |
| `TransactionModel.displayNumber`／`displayNumber(for:)`、`PaymentMethod.displayName` | `Model/Domain/TransactionModel.swift` | 交易紀錄 VM、交易明細頁、庫存異動匯出各自組 `TXN` 編號與付款方式文字（2026-11-04） | 自己寫 `"TXN\(id.uuidString.prefix(8))"`；自己 `switch` 付款方式組顯示文字 |
| `MembershipStatus.derive`、`FeatureGate`／`FeatureAccess`、`MembershipFeature` | `Service/Membership/` | （新）會員狀態的唯一推導，以及「哪個功能要會員、現在能不能用」的唯一判斷（2026-12-16 第 4 批）。寫入邊界的守衛在 `CheckoutSubmitter`（只有補記帳）、`VoidTransactionViewModel.performVoid`、兩個 `prepareExport`；成功後在同一處呼叫 `access.consume` 用掉看廣告得到的那一次（匯出在分享完成時） | 畫面或 VM 自己比對會員狀態決定能不能用；在結帳流程查會員（補記帳除外）；被擋時改做別的事 |
| `MembershipStore`／`SubscriptionSource` | `Data/Membership/` | （新）會員狀態的唯一持有者；碰 StoreKit 的只有 `StoreKitSubscriptionSource`，測試用 `FakeSubscriptionSource`（2026-12-16 第 4 批） | 別處 `import StoreKit`；自己存「是不是會員」 |
| `AdPassStore`、`AdReward` | `Data/Ads/AdPassStore.swift`、`Service/Membership/AdReward.swift` | （新）看廣告得到的通行：哪個功能、一次或 5 分鐘（2026-12-17 第 5 批）。只在記憶體，關掉 App 就沒了 | 自己記「看過廣告」或自己倒數 5 分鐘；把通行存進 UserDefaults／CoreData；寫入失敗也用掉通行 |
| `RewardedAdPlayer`／`RewardedAdSource`／`TrackingPermission` | `Data/Ads/` | （新）載入與播放獎勵廣告、問追蹤、檢查網路（2026-12-17 第 5 批）。碰 GoogleMobileAds 的只有 `GoogleRewardedAdSource`，碰 AppTrackingTransparency 的只有 `AppTrackingPermission`；測試用 `FakeRewardedAdSource`、`FakeTrackingPermission`。同時只服務一個入口（`takeOver`）。播放結果只回報一次、廣告沒出現時放棄由 `AdPlayback` 處理 | 別處 `import GoogleMobileAds`／`AppTrackingTransparency`；對會員或狀態未確認的人載入廣告或問追蹤 |
| `AdPromptViewModel` | `ViewModel/SettingPage/AdPromptViewModel.swift` | （新）看廣告的流程：載入、倒數、播放、發通行、看不了就開付費牆；提示頁與鎖定頁共用（2026-12-17 第 5 批） | 頁面自己載入、倒數或播放廣告；自己決定看不了廣告時怎麼辦 |
| `cardContainer()`、`ActionButtonLabel`、`SelectionCheckmark` | `View/Components/CardStyles.swift` | 白卡片、滿版按鈕、勾選圈的外觀（2026-12-17 從備份頁專用改成通用名稱） | 頁面自己畫 16 圓角加陰影的卡片或滿版按鈕 |
| `membershipPaywall(feature:)`、`membershipPaywall(_:onUnlocked:)` | `View/Components/MembershipPaywallModifier.swift` | （新）會員功能被擋時開的視窗：前者只開付費牆（付款頁、作廢視窗的守衛）；後者先看廣告、看不了才開付費牆，看完呼叫 `onUnlocked` 接著做原本的動作（2026-12-17 第 5 批） | 頁面自己寫付費牆或提示頁的 sheet |
| `NumericKeypad` | `View/Components/NumericKeypad.swift` | （新）現金收銀付款頁私有的數字鍵盤（2026-12-09 抽出，調整庫存頁共用）：左下角 `.decimalPoint`／`.toggleSign`／`.none`（0 佔兩格） | 頁面自己畫 1–9＋0＋刪除的數字鍵盤；調整庫存改用系統數字鍵盤 |
| `SearchField` | `View/Components/SearchField.swift` | （新）場次頁與管理商品頁的搜尋框（2026-12-07，從 `EventsView` 抽出） | 頁面自己排放大鏡＋`TextField`＋清除鈕的搜尋框 |
| `repriceReminderAlert(isPresented:dataSource:)` | `View/Components/RepriceReminderAlert.swift` | （新）「要重新傳給對方嗎？」提醒＋「重新匯出」打開的 `ExportEventView`（2026-12-07）：場次工作區、商品詳細頁、套餐詳細頁共用，提醒在表單關閉後回到的那一頁顯示 | 頁面自己寫 `repriceReminderMessage` alert 與重新匯出的 sheet |
| `DiscountBreakdownView` | `View/Components/DiscountBreakdownView.swift` | 交易明細頁與訂單摘要各自畫的「小計／組合／折扣／總計」（2026-10-29） | 自己排小計、組合優惠、折扣、總計與「共省」；自己寫 `"-" + 金額` 的折抵格式 |
| `LedgerWriter.recordCheckout`／`recordVoid`／`recomputeStock`（流水帳的唯一寫入點，與 `InventoryLedger` 的推導規則配對；VM 在 `updateDataManagers` 取得）、`ProductRepository.addProduct(initialChange:)`／`updateProduct(stockChange:)`（內部共用 `InventoryChangeRepository.insertChange`） | `Data/Repositories/` | 結帳、作廢、商品存檔把庫存、異動紀錄、交易／作廢紀錄分成多次存檔（2026-11-05） | 另外呼叫一次 `save` 寫異動或庫存；在 `LedgerWriter` 以外寫交易、作廢紀錄、銷售／作廢回流異動；新增「只寫異動」「只改庫存」的公開 API。庫存異動一律跟著造成它的那筆寫入**同一次存檔**，失敗時全部撤回並回報 |
| `DeviceName`（`current`／`set`／`showsDeviceNames`） | `Utilities/Identity/DeviceName.swift` | （新）收銀裝置名稱：預設裝置型號，Repository 寫入交易、作廢、庫存異動時用 `deviceName: String = DeviceName.current()` 記下快照（2026-11-12） | 自己讀 `UserDefaults` 的 `deviceName`；自己判斷「要不要顯示裝置名稱」（同場次兩個以上不同名稱才顯示） |
| `SoftDelete`／`SoftDeleteOps` | `Data/CoreData/SoftDelete.swift` | （新）軟刪除的唯一實作（2026-11-12 第 1 批）：`SoftDelete.and(_:)` 是「未刪除」predicate；`SoftDeleteOps.deleteEvent`／`restoreEvent` 等只改 context、不存檔，由 Repository 存檔 | 查詢自己漏掉 `deletedAt == nil`；`context.delete` 場次、類別、商品；刪交易、作廢紀錄、庫存異動（永久刪除例外，只走 `EventPurge`） |
| `EventPurge`（`purge`、`eventObjects`、`isPurged`、`removeRecord`、`clearLocalRecords`） | `Data/CoreData/EventPurge.swift` | （2026-12-07 §4b-10）永久刪除（硬刪除）場次的唯一實作：場次與同 `eventId` 的所有 entity 硬刪除、寫 `CDPurgedEventEntity` 紀錄，不存檔；`EventRepository.permanentlyDeleteEvents`／`purgeExpiredDeletedEvents`（async，在背景 context 執行）存檔成功後呼叫 `clearLocalRecords` 清 UserDefaults 的場次紀錄。單一場次覆蓋匯入清舊資料也用 `eventObjects` | 自己列「場次底下有哪些 entity」逐一 `context.delete`；永久刪除後留著 UserDefaults 的場次紀錄 |
| `CDxxxEntity+Mapping`（`toModel()`／`update(from:)`／`make(from:in:)`） | `Data/CoreData/Entities/` | （2026-12-04 重構第 1 批）Entity 與 Model 的唯一欄位對應：`update(from:)` 寫所有可編輯欄位（不寫 id、`createdAt`、`deletedAt`／`deletedWithEvent`、擁有者）；新增一律 `make(from:in:)`（另寫 id、`createdAt`）；刪除狀態、擁有者只由專用操作寫 | Model 上的 `init(entity:)`；Repository／匯入逐欄手寫 `entity.x = model.x`；Domain Model 引用 CoreData 型別 |
| `NSManagedObjectContext.fetchCategories(forEventId:includeDeleted:)`／`fetchProductEntities(forEventId:includeDeleted:)`／`fetchProductEntities(forCategoryId:includeDeleted:)`；Model 層用 `EventRepository.fetchCategories(forEventId:includeDeleted:)` | `Data/CoreData/EventScopedFetch.swift`、`Data/Repositories/EventRepository.swift` | （2026-12-04 重構第 1 批）CoreData **沒有 relationship**，場次底下的類別、商品一律依 `eventId`／`categoryId` 查；類別依 `sortOrder` 排序，預設排除已刪除；查詢失敗記錄後 throw，守衛與刪除遇到失敗一律拒絕，商品歸屬以 `categoryId` 為準。`EventModel` 不帶類別，需要類別的頁面從 `EventDataSource.categories`（工作區）或 `EventRepository.fetchCategories`（場次設定頁）取 | 在 model 檔加 relationship；述詞或預取用 `event.id`、`category.id` 這類關聯路徑；另寫一份「場次的類別」查詢；把類別塞回 `EventModel` |
| `NSManagedObjectContext.fetchOne(_:id:)`／`saveOrRollback(_:)`／`transactionIndex(forEventId:)` | `Data/Repositories/RepositorySupport.swift` | （2026-12-04 重構第 1 批）各 Repository 各自的 `fetchEventEntity`、`saveContext`、`transactionIndex`：依 id 取一筆（不排除已刪除）；存檔失敗用 `Logger` 記錄、`rollback()` 並回傳 false；刪除守衛用的交易索引，查詢失敗回傳 nil。Repository 寫入方法一律回傳結果（`Bool`／`Result`／enum），不回傳 `Void` | 在 Repository 自己寫 `do { try context.save() } catch { … }`、自己 fetch 單筆 entity、自己建交易索引；寫入失敗只 `print` 不回報；在 `Data/` 用 `print`（一律 `os.Logger`，subsystem 為 bundle id、category 為型別名） |
| `EventJSONRecords` | `Data/CoreData/EventJSONRecords.swift` | 場次內折扣 JSON 的讀取（`CDEventEntity.discounts`）；刪除時直接從 JSON 拿掉（2026-11-25）。套餐改存 `CDBundleEntity`（2026-12-04） | 自己 decode `discountsData` |
| `BundleRepository` | `Data/Repositories/BundleRepository.swift` | 套餐／組合的讀寫（2026-12-04 重構第 2 批）：依 `eventId` 查、`save` 以 id 新增或更新（不是擁有者時只能送全部未刪除的套餐、只改排序）、`softDelete` 標刪除並清照片。照片存 `imageData`。場次工作區讀 `EventDataSource.bundles` | 把套餐存回場次 JSON 或另存照片檔；VM 拿 View 組出的 model 覆蓋照片（`editing` 必須是從 Repository 讀出、帶著 `imageData` 的 model） |
| `EventDateRules`（`validate`、`validateTransactionDate`、`defaultEndDate`）＋`EventDateViolation.message(for:)` | `Service/Event/EventDateRules.swift` | 場次日期規則三份實作（2026-12-04 重構 Task 3.2）：`EventRepository.validateEvent`（寫死中文）、`DateValidationHelper`（收銀交易日期）、`AddEventViewModel` 的 `sharedDatesViolation`／`validateDates`。多日 2～31 天、要包含已有交易、永久場次不早於第一筆交易、傳給過別台的只能延長；`EventRepository` 寫入守衛也問它（不檢查交易範圍）。切換到多日的預設結束日 = 開始日隔天 | 在 VM／View／Repository 自己比 `startOfDay`、自己判斷多日天數或交易範圍；`Calendar.date(byAdding: .day, value: 1…)` 自己算預設結束日；違規原因帶寫死文字（一律回傳 `EventDateViolation`，文字用 `message(for:)` 從 xcstrings 取） |
| `EventDuplicator.duplicate` | `Data/Repositories/EventDuplicator.swift` | `EventRepository.duplicateEvent`（2026-12-04 重構 Task 3.2）：複製場次設定、未刪除的類別與商品（只帶正庫存並建進貨異動）、套餐與組合（新 id、成員換新商品 id、照片），一次存檔；`DuplicateEventViewModel` 由 `updateDuplicator` 取得 | 在 `EventRepository` 或 VM 另寫複製流程 |
| `JSONFieldCodec`（`decode`／`encode`） | `Data/CoreData/JSONFieldCodec.swift` | （2026-12-04 重構第 1 批）CoreData JSON 欄位的唯一編解碼：解碼失敗用 `Logger` 記欄位名並回傳 nil（呼叫端用空值）；編碼失敗回傳 nil，寫入端 `if let data = … { entity.x = data }`，不覆蓋原值 | 對 CoreData 的 `xxxData` 欄位直接 `try? JSONEncoder().encode`／`try? JSONDecoder().decode` |
| `RecentlyDeleted` | `Service/SoftDelete/RecentlyDeleted.swift` | （新）「最近刪除」30 天規則（場次、商品、套餐共用）：`isRestorable`、`isExpired`（滿 30 天永久刪除）、`daysRemaining` | 自己算 30 天；自己判斷何時永久刪除 |
| `BackupMerger`（`adoptsIncoming`／`appendingNewQRCodes`） | `Service/Backup/BackupMerger.swift` | 單一場次合併的純規則（2026-11-25 擁有者制，2026-11-26 管理權固定，spec §9.3）：場次設定與收款碼要不要採用檔案的版本只看擁有者；這台是擁有者不採用，不是擁有者只採用同一個擁有者本人匯出的；新收款碼排在這台的後面 | 在 Importer／VM 自己判斷要採用哪一邊；逐欄比較兩邊的設定 |
| `PriceMismatchFinder` | `Service/Backup/PriceMismatchFinder.swift` | （新）匯入結果的「價格跟目前不同」（spec §9.5）：只在擁有者那台、只比新併入的交易，同場次、同商品、同快照單價合成一列，差額用 `MoneyHelper`；每列帶場次幣別，畫面用 `MoneyHelper.format(_:currency:)` 顯示（2026-11-19 最終審查） | 在 VM／View 自己比對交易單價與商品價格、自己算差額；把已刪除商品或 B 原本就有的交易算進去；價格文字寫死「元」或固定用 TWD |
| `BackupImporter`（`overwrite`／`overwriteEvent`／`mergeEvent`／`localOnlyCounts`／`localOnlyTransactionCount`／`existingTransactionIds`／`existingProductIds`；`static restoreCheck`） | `Data/Backup/BackupImporter.swift` | 備份匯入寫入的唯一實作（一律用實例 `BackupImporter(context:)`，收 context 的版本是 `private static`，2026-12-05 重構 Task 7.1）：全部寫進 context → 一次 `save()`，失敗 `rollback` 並 throw `BackupError.writeFailed`；套餐與照片（`CDBundleEntity.imageData`）在同一次存檔寫入；共用紀錄、擁有權本機紀錄、`localDataDidChange` 都在存檔成功後才處理；整個 App 只能覆蓋，且只能還原到同一個 Apple ID 的手機（`restoreCheck`），還原後這台的裝置 ID 換成備份裡的；單一場次合併依 `BackupMerger.adoptsIncoming` 整份採用一邊的設定，這台已有的場次與收款碼擁有者不變，流水帳取聯集 | 匯入時分多次存檔；把套餐照片另存檔案或在存檔外處理；在匯入以外的地方直接呼叫收 context 的匯入實作；合併時自己重算庫存（一律 `StockRecalculator`）；匯入後不發 `localDataDidChange`；新收款碼直接用檔案的 `sortOrder` |
| `BackupCodec`（`encode`／`decode`／`decodeResult`／`parseDate`）、`ImportFileRequest.decoding` | `Service/Backup/BackupCodec.swift`、`Data/Backup/BackupFileIO.swift` | （新）`.tilli` 編解碼的唯一實作（2026-11-19 最終審查）：日期共用一個格式化器，本 App 寫出的固定格式日期直接算；要打開匯入流程的檔案一律在背景解碼成 `ImportFileRequest` | 每個日期建一個 `ISO8601DateFormatter`；在主執行緒（含 `StateObject` 的 init）解碼 `.tilli`；把原始 `Data` 交給匯入流程 |
| `BackupExporter`（`snapshot(scope:qrCodeIds:deviceName:…)`）＋ `BackupSnapshot` 的各 Record | `Data/Backup/BackupExporter.swift`、`Service/Backup/BackupSnapshot.swift` | CoreData → `.tilli` 內容的唯一實作（一律用實例 `BackupExporter(context:)`，2026-12-05 重構 Task 7.1）：Entity → Model 走 `+Mapping`，Model ↔ Record 只在 `BackupSnapshot` 轉；Record 逐欄 `decodeIfPresent` | 在 ViewModel／排程自己讀 CoreData 組備份；自己逐欄把 entity 寫成 JSON |
| `AutoBackupPolicy`（`isDue`／`hasChanged`／`keepCount`）＋`AutoBackupScheduler.runInBackgroundTask` | `Service/Backup/AutoBackupPolicy.swift`、`Data/Backup/AutoBackupScheduler.swift` | 自動備份的時機：開關打開、距上次滿 1 小時、內容雜湊不同才寫，每台留 7 份；規則只吃 `AutoBackupSettings` 讀出的值，排程在 App 進背景時執行，失敗只略過 | 在 View／VM 自己判斷要不要自動備份；讓規則讀 UserDefaults |
| `BackupStore`（`write(_:kind:createdAt:deviceName:)`／`files(kind:deviceName:)`／`prune(keep:kind:deviceName:protecting:)`／`fileName(kind:date:deviceName:)`／`parse(fileName:)`） | `Data/Backup/BackupStore.swift` | App 自己寫的備份資料夾（iCloud 容器或本機 `Documents/`）：檔名 `Tilli-<裝置名稱>-<auto\|before-restore>-yyyyMMdd_HHmmss.tilli`（手機所在地時區），解析不了的檔不列；iCloud 資料夾同一個 Apple ID 的裝置共用，清舊檔一律給 `deviceName` 只清這台、這個種類的（R17）；`protecting` 是正在匯入的檔，不算份數、不刪 | 在 iCloud 資料夾用不帶 `deviceName` 的 `prune`（會刪到別台的備份）；自己拼或解析備份檔名 |
| `AutoBackupSettings`（`isEnabled`／`lastBackupAt`／`recordAutoBackup`／`recordPreRestoreBackup`／`status(iCloudAvailable:)`） | `Data/Local/AutoBackupSettings.swift` | （2026-12-04 重構 Task 4.1）自動備份開關（預設關）與上次自動備份、還原前備份的紀錄，只存這台的 UserDefaults；`AutoBackupPolicy` 只吃這裡讀出的值 | 在 Service／ViewModel 自己讀寫這些 UserDefaults key；讓 `AutoBackupPolicy` 讀 UserDefaults |
| `ExportFileStore`（`writeTemporary`／`remove`） | `Data/Local/ExportFileStore.swift` | （2026-12-04 重構 Task 4.1）Excel 匯出檔寫進暫存目錄（檔名經 `XLSXWriter.sanitizedFileName`）與刪除 | `XLSXWriter` 或 ViewModel 自己用 `FileManager` 寫檔、刪檔 |
| `PreRestoreBackup.write(at:protecting:)` | `Data/Backup/PreRestoreBackup.swift` | （2026-12-04 重構 Task 4.1）匯入寫入前的還原前備份：只寫本機、留 7 份、不刪正在匯入的檔，寫好記下檔名 | 在 ViewModel 自己匯出快照、寫檔、記 UserDefaults |
| `SharedEventRegistry`（`markShared`／`lastSharedAt`／`isShared`） | `Data/Local/SharedEventRegistry.swift` | （新）「共用中的場次」紀錄（spec §7.4）：場次 id → 最後一次匯出／匯入時間，只存 UserDefaults；共用中 = 有紀錄且今天 ≤ 結束日期（沒有結束日期 = 還沒結束） | 把共用紀錄寫進 CoreData／場次資料或放進備份；自己讀寫 UserDefaults 或自己判斷場次結束了沒 |
| `RepriceReminder.isNeeded(original:saved:eventIsShared:)`（商品、套餐、場次折扣三個版本）／`isNeeded(afterDeleting:eventIsShared:)`／`isNeededAfterDeletingBundle` | `Service/Bundle/RepriceReminder.swift` | 共用中場次改價提醒的規則（2026-12-05 重構 Task 6a；2026-12-09 補齊：套餐／組合的品項與件數、新增組合、刪商品或類別影響到套餐／組合）：原本場次設定、商品表單、套餐表單、管理商品頁四個 VM 各寫一份「編輯既有項目且金額相關欄位不同、場次共用中」；共用中由 VM 經 `SharedEventRegistry.isShared` 讀好傳入（`@autoclosure`，只在有改價時才讀） | 在 VM 自己比對價格或折扣再呼叫 `SharedEventRegistry.isShared`；新增、改名、改圖、調庫存也提醒 |
| `Ownership`／`OwnershipLocalState`／`DeviceIdentity` | `Utilities/Identity/Ownership.swift`、`Utilities/Identity/DeviceIdentity.swift` | （新，2026-11-25；2026-11-26 管理權固定）場次與收款碼的擁有者（spec §9.2）：`isOwnedByThisDevice` 判斷能不能改設定；這台的裝置 ID 存 UserDefaults（快速開始會帶過去），整個 App 還原時 `adopt` 備份裡的；自己排過順序的紀錄只存 UserDefaults | 在 VM／View 自己比裝置 ID 或名稱；在還原以外的地方改裝置 ID 或擁有者；不是擁有者時還能寫入場次設定 |
| `AccountIdentity`／`RestoreCheck` | `Utilities/Identity/AccountIdentity.swift` | （新，2026-11-26）整個 App 的備份綁 Apple ID（spec §9.2）：帳號代碼是 iCloud 鍵值儲存裡的一組（同步時合併，只增不減），匯出整個 App 時沒有才產生；`RestoreCheck` 判斷能不能還原（這台自己匯出的，或認得帳號代碼） | 把帳號代碼存成單一值（新手機還沒同步就產生會蓋掉原本的）；還原前備份產生代碼；不經 `RestoreCheck` 就還原整個 App |
| `SuccessHUD` | `View/Components/SuccessHUD.swift` | （新）畫面正中間的成功方塊（綠勾＋標題＋金額），目前用於 POS「付款完成」（2026-11-05） | 自己畫置中的成功提示；綠色勾勾只用於結帳完成（DESIGN.md 市集綠規則） |

### 四條原則

1. **金額一律走 `MoneyHelper`**，不要用原生 `+ - * /`（捨入行為不同）。
2. **保護要放在寫入邊界，不能依賴呼叫端記得呼叫。**
   實例：折扣的 clamp 原本只在 `POSView` 呼叫 `effectiveDiscount()` 時發生，
   換個入口（補記帳、測試資料、未來的匯入）就會把超過小計的折扣寫進流水帳，
   報表攤提算出**負營收**。現在 clamp 內建在 `DiscountCalculator`，結帳一律經 `CheckoutSubmitter` →
   `CheckoutRecorder`（`DiscountCalculator.sanitized`）建立 `TransactionModel`，不論從哪個付款頁送出都會執行。
3. **守衛只准拒絕，不准偷偷做別的事。**
   `deleteProduct` 原本在有交易時靜默改成「停用」並回報成功，呼叫端以為刪掉了。
   現在一律回 `.failed(...)`；`ProductDeletionResult.disabledInstead` 已移除。
4. **庫存與庫存異動紀錄在同一次存檔完成。**
   結帳（交易＋銷售出庫＋庫存）、作廢（作廢紀錄＋回流＋庫存）、新增／編輯商品（商品＋異動）各自只 `save` 一次，
   失敗時 rollback、什麼都不留，並讓使用者看到提示（結帳失敗留在付款頁）。
   原本分成多次存檔，任一步失敗庫存就和異動紀錄對不起來，且結帳失敗沒有任何提示。

### 備份檔要容忍欄位缺少

`TransactionModel`、`InventoryChangeModel` 會直接寫進 `.tilli` 備份檔（`Codable`）。**之後替這兩個 model（或它們內含的 `SummaryItemModel`、`AppliedDiscount`）新增欄位時，新欄位一律用 `decodeIfPresent` 讀並給預設值**：目前用的是合成的 `Decodable`，加欄位時要改寫成自訂 `init(from:)`。舊版 App 匯出的備份檔沒有這個 key 也要能讀；合成的 `Decodable` 遇到缺少的 key 會整份檔案讀不進來（顯示「檔案無法讀取」）。備份裡的其他記錄（`EventRecord`、`ProductRecord`…）已經是逐欄 `decodeIfPresent`，新增欄位照同樣寫法。

### 歷史快照 vs 冗餘欄位

寫入流水帳的欄位分兩類，處理方式相反 —— 判斷錯會造成更新風暴或本機雲端不一致：

| 類型 | 例子 | 規則 |
|------|------|------|
| **歷史快照** | `Transaction.eventTitle`、`SummaryItem.name` / `.price` / `.category` | **永不回頭更新**。它記錄「交易當下」的事實，場次改名不該改變舊交易 |
| **冗餘欄位** | 原 `Product.categoryName`（已刪除） | **不該存在**。顯示時用 `categoryId` 現查；留著就得維護，改一次類別名會讓該類別所有商品重新標記 pending |

「這個類別曾經賣過東西嗎」一律用 `SummaryItem.categoryId` **快照**判斷
（`TransactionIndex.hasTransaction(categoryId:)`），不要用「該類別目前的商品清單」推算 ——
商品被搬到別的類別後，後者的答案會反過來，UI 與 repository 就會意見不合。

---

## 測試規範

`TilliTests` 是 file-system-synchronized group —— **新檔案丟進 `TilliTests/` 就會自動納入測試目標**，
不需要改 `project.pbxproj`。

測試檔照 App 的資料夾結構放，資料夾名稱與 `Tilli/` 完全相同：`Data/`（`Backup/`、`CoreData/`、`Local/`、`Repositories/`）、
`Model/Domain/`、`Service/<領域>/`、`Utilities/<Helpers|Identity>/`、`View/<頁>/`（排版與互動測試）、`ViewModel/<頁>/`。
一個測試檔涵蓋好幾層時，放**主要被測對象**所在的資料夾；跨好幾頁的 ViewModel 測試放 `ViewModel/` 根目錄。
共用工具（`TestHelpers.swift`〔含 `TestStore`〕、`SectionFixture`、`InteractionHarness`、`XLSXTestReader`）與 `TilliSmokeTests` 留在 `TilliTests/` 根目錄。
需要專案路徑的測試從 `#filePath` 往上找含 `Tilli.xcodeproj` 的資料夾，不寫死相對層數。測試目標有 `TEST_HOST`，所以 `Bundle.main` 是 App 本體，
CoreData model 與 `Localizable.xcstrings` 都可正常載入。

### 什麼該寫單元測試

| 對象 | 寫不寫 | 理由 |
|------|--------|------|
| `Service/` 底下的純函式（折扣、索引、攤提、逸出） | ✅ **一定要** | 無相依、跑得快、是金額正確性的護欄 |
| Model 的計算屬性與陣列 extension | ✅ 要 | 同上 |
| Repository 的**守衛邏輯**（能不能刪、會不會誠實失敗） | ✅ 要 | 用 in-memory container，見下 |
| Repository 的一般 CRUD | 🤔 視情況 | 多半是 CoreData 本身的行為 |
| ViewModel 的 `@Published` 狀態流轉 | 🤔 視情況 | 需要 `@MainActor`，成本較高 |
| View 的排版 | ❌ 不寫 | 用手動測試與 `DESIGN.md` 對照 |

### 三個踩過的坑

1. **CoreData 測試要用共用的 `NSManagedObjectModel`。**
   `NSPersistentContainer(name:)` 每次都重新解析一份 model，同時存在兩份時
   `+[CDxxxEntity entity]` 會報 `Failed to find a unique match for an NSEntityDescription`。
   `PersistenceController` 已改成整個 process 共用一份，測試直接用
   `TestStore.makeInMemoryContainer()` 即可。
2. **`assertionFailure` 會讓 Debug 測試直接 trap。**
   所以「fail-closed 但留下痕跡」這種寫法要拆兩層：純判斷的函式（測試測這個）
   ＋ 外層負責 assertion 與 log。範例：`ProductModel.saleAvailability(in:)`
   與 `isAvailableForSale(in:)`。
3. **測試沒有 `FirebaseApp.configure()`。**
   登入（`Auth`）已在第 1 批移除，App 端只有 `TilliApp` 碰 Firebase，Repository 不碰，所以測試裡用 Repository 沒問題。
   Repository 一律傳 `TestStore.makeInMemoryContainer()` 的 container（預設參數是正式的 `PersistenceController.shared`）；
   單純準備資料時直接建 `CDxxxEntity` 最快，測守衛或一次存檔時才經 Repository／`LedgerWriter`。

### 寫法

- 測試檔命名 `<被測型別>Tests.swift`，`final class ... : XCTestCase`
- 共用的 mock 放 `TilliTests/TestHelpers.swift`，一律用 `static func mock(...)` 帶預設值
- 一個 `func test...` 只驗一件事，名字要說出**預期行為**而不是方法名
  （`testPercentageAppliedBeforeFixedAmount` 好過 `testTotal`）
- 針對「曾經出過的 bug」的測試，在註解寫清楚**原本錯在哪**，否則之後的人會覺得多餘而刪掉

---

## UI 極簡風格規範

UI 視覺規範已統一以 [`DESIGN.md`](../DESIGN.md) 為唯一依據（single source of truth），本文件不再重複維護 token 表、元件樣式或禁止事項，避免兩份文件對同一規則寫出不同版本而互相衝突。

新建頁面／重構頁面一律對照 `DESIGN.md` 實作；舊頁面（`AddNewProductView`、`CheckoutFlowView` 等）暫不改動，處理原則見 `DESIGN.md` 開頭「總覽」段落。

---

## MVVM 規則

### 核心原則

**View 只做「顯示」與「使用者輸入轉發」，所有跟商業邏輯相關的程式碼一律拆進 ViewModel。**

判斷標準很簡單：這段程式碼如果拿掉 SwiftUI，還有沒有意義？如果答案是「有」（例如金額計算、庫存是否足夠、折扣規則），就不該寫在 View 裡。

### 歸屬判斷表

| 情境 | 歸屬 | 範例 |
|------|------|------|
| 純版面／樣式 | View | `.padding(16)`、`.cornerRadius(24)`、`VStack`/`HStack` 排版 |
| 顯示已算好的狀態 | View 讀，邏輯在 VM 算 | `Text(viewModel.totalAmountText)` |
| 資料計算、加總、篩選、排序 | ViewModel | `totalAmount()`、篩選庫存 > 0 的商品 |
| 驗證規則（必填、數值上限） | ViewModel | 商品名稱不可為空、數量不可超過庫存 |
| 呼叫 Repository / API | ViewModel | `productRepository.save(...)` |
| 狀態轉換邏輯（if/switch 決定下一步行為） | ViewModel | 折扣計算、結帳流程狀態機 |
| 純 UI 狀態（跟資料/商業規則無關） | View 的 `@State` | sheet 開關、選中的 tab index |
| 純顯示格式（不含商業規則） | 可留在 View | SwiftUI 原生 `Text(date, style: .date)` |

### 規則

1. **View 裡不寫 if/switch 判斷商業規則**：像「這個折扣是否可疊加」「庫存是否足夠」這類判斷，一律是 ViewModel 的方法，View 只呼叫並顯示結果。
2. **View 不直接持有或呼叫 Repository**：Repository 一律經由 ViewModel 的 `updateDataManagers()` 注入（見「資料同步規範」規則 3），View 不可跳過 ViewModel 直接操作資料層。
3. **`@State` 只放純 UI 狀態**：sheet 開關、選中的 tab index、動畫觸發旗標這類跟商業邏輯無關的狀態，可以留在 View 的 `@State`；一旦這個狀態會影響資料或觸發商業判斷，就該搬進 ViewModel 的 `@Published`。
4. **格式化字串盡量由 ViewModel 提供成品字串**：例如金額格式化、庫存不足文案，讓 ViewModel 暴露 `totalAmountText: String` 這類已經算好的欄位，View 直接顯示，避免商業規則（貨幣符號、四捨五入方式）散落在多個 View 裡。
5. **一個頁面一個 ViewModel，檔名一一對應**（`XxxView` ↔ `XxxViewModel`）：獨立推入或彈出的頁面不借用別頁的 ViewModel（例如排序畫面不用管理頁的、交易明細頁不用交易紀錄列表的）；別頁需要的資料經 `EventDataSource` 取得，寫入後用 callback 通知原頁重新載入。頁面放在自己的檔案，不寫在別頁的檔案裡。
6. **ViewModel 不碰儲存細節**：不持有 `NSManagedObjectContext`（備份頁、匯入流程、匯出場次注入 `BackupExporter`／`BackupImporter` 實例）、不直接讀寫 UserDefaults key（經 `Data/Local` 的 `AutoBackupSettings`、`SharedEventRegistry`、`PaymentQRCodePreference`、`POSLayoutPreference`，與 `Utilities/Identity` 的 `DeviceName`）、不用 `FileManager`（暫存檔經 `ExportFileStore`、`BackupFileIO`）。ViewModel 可以收一個 `defaults: UserDefaults` 參數，只轉交給這些 helper，讓測試傳入獨立的 suite。
7. **`body` 沒有副作用、View 不算資料**：`body` 裡不呼叫 `updateDataManagers`、不寫 `let _ = ...` 觸發載入，也不查 Repository；注入與載入放 `onAppear`，VM 自己保證重複呼叫只載入一次（`AddEventViewModel` 的 `loadCount`；場次工作區裡的商品表單 `AddNewProductViewModel` 不查 Repository，商品與交易索引由工作區從 `EventDataSource` 傳入）。分組、排序、比例、日期範圍、「現在」都由 VM 提供（VM 用可注入的 `now`／`today`），View 只讀結果、轉發輸入。現金與電子支付的付款 VM 只差付款方式與收款碼，共用的送出流程在 `CheckoutSubmitter`，不在兩個 VM 各寫一份。

### 例外

- 子元件（`@ObservedObject` 接收父層 VM，見「資料同步規範」規則 1 的例外）同樣遵守以上標準：子元件內不寫商業邏輯，只轉發父層 VM 已經算好的狀態。
- 規則 5 的例外（2026-11-04 盤點後決定）：
  - **容器**（`EventWorkspaceView`、`CheckoutFlowView`、`RootTabView`）只裝其他頁面、狀態只有分頁與 sheet 開關，不加 ViewModel。
  - **只有畫面狀態的頁面**（`CalendarMonthYearPicker`）不加 ViewModel，但仍放自己的檔案。
  - **設定** 只有會員卡入口、設定開關與收銀裝置名稱，不加 ViewModel；**會員頁** 只顯示 `MembershipStore` 的狀態並轉呼叫它的動作，也不加。
  - **頁面的一部分**（商品卡片、套餐區塊、增減元件、報表小卡等）屬於子元件，用父層 VM。
  - 共用狀態本來就該共用：訂單摘要有自己的 `CheckoutSummaryViewModel`，購物車讀收銀頁的 `POSViewModel`。

---

## 多語言規範

### 核心原則

**使用者看得到的文字一律走 `Localizable.xcstrings`，不直接寫中文字串。**

### Key 命名格式

lowerCamelCase，以「畫面 + 元件 + 語境」組成：

```
eventsTabTitle            → 場次
workspacePosButton        → 開始收銀
posCheckoutButton         → 結帳
inventoryEmptyMessage     → 尚未新增任何商品
```

### 套餐／組合用詞

| 程式 | 中文 | 英文介面 |
|------|------|----------|
| `bundle`（`BundleModel`，兩種的總稱） | 套餐／組合 | sets and combos |
| `BundleKind.fixed` | 套餐 | Set |
| `BundleKind.chooseAny` | 組合 | Combo |

英文介面不使用「bundle」。

### 中文備註規則

每個 localized key 上方必須加一行註解，標明對應的中文原文：

```swift
// 場次
Text("eventsTabTitle")

// 開始收銀
Text("workspacePosButton")

// 結帳
Text("posCheckoutButton")
```

### ViewModel 中的本地化

ViewModel 用 **`String.localized(_:)`** 回傳已本地化的成品字串，View 直接顯示：

```swift
// ViewModel
var totalAmountText: String {
    String.localized("posCheckoutTotal \(formattedAmount)")
}

// View
Text(viewModel.totalAmountText)
```

⚠️ **不要用原生的 `String(localized:)`**（少了那個點）。它走 `Bundle.main` + 系統語言，
會**繞過** `Bundle.appLocalized`，App 內切語言時那個字串不會跟著變。
正確的是 `Extensions/Bundle+AppLocalized.swift` 提供的 `String.localized(_:)`（全專案約 236 處都用這個，2026-12-05）。

純開發用文字（log、assert）不需要本地化，直接寫英文。

### 日期與數字格式：先確認吃哪一條通道

App 目前有**三條**本地化通道，各自的 locale 來源不同 —— 新增任何顯示格式前先確認你吃的是哪一條：

| 通道 | 入口 | locale 來源 | 用途 |
|------|------|------------|------|
| 1 | `.environment(\.locale, ...)`（`TilliApp` 的 `RootTabView` 與匯入視窗） | `selectedLanguage` | SwiftUI `Text(LocalizedStringKey)`、`.formatted()`、Charts 軸標籤 |
| 2 | `String.localized(_:)` | `selectedLanguage` | ViewModel 產出的字串 |
| 3 | `DateFormatter` / `Calendar` | **`Locale.current`（系統語言）** | 日期字串、星期與月份 symbols |

規則：

1. **日期字串一律走 `Extensions/DateFormatter.swift` 的 static**（用 `DateFormatter.gregorian(format:)`／`gregorian(template:)` 建立，年份一律西元，手機設民國曆也一樣），不要在方法內 `DateFormatter()`
   —— 建立成本高，而且格式會散落。缺哪個格式就往那個檔案加一個 static。
2. **同一個畫面不要混用通道 1 和通道 3。** 兩者的 locale 來源不同，混用會在切語言時
   讓同一畫面出現兩種語言（2026-09-12 的實例：銷售分析頁的 Charts 軸 vs ViewModel 用 `DateFormatter` 組的日期標籤）。
3. **錢一律走 `MoneyHelper.format`**，不要用 SwiftUI 原生的 `format: .currency(...)`。
   通道 1 注入的是純語言碼 `Locale(identifier: "zh-Hant")`，`region` 與 `currency` 都是 `nil`，
   原生幣別格式會印出 `XXX 1,234.50`。畫面金額是整數時不顯示小數（`$88`），有分才顯示幣別的完整小數位數（`$88.50`）；
   Excel 的金額是真正的數字，小數位數跟著幣別（`XLSXColumn.Kind.number(decimals:)`），欄位表頭寫幣別代碼（`實收金額(TWD)`）。
4. **機器可讀的欄位**（匯出檔名、備份檔名）不該跟著顯示語言跑，用固定數字 pattern
   （`fileTimestamp`、`yyyyMMdd`）。

> ⚠️ 通道 3 不跟隨 App 語言是**已知未解問題**，登記在
> `FEATURE_PLAN_V1.md` §1.7（F1–F4）。修法取決於「App 內語言切換要留還是拿掉」這個
> 尚未決定的產品問題（§13 待確認第 8 項），**決定之前不要自己加 locale 抽象** —— 若決定拿掉
> 語言切換，`Locale.current` 就是正解，那層抽象是確定要刪的鷹架。

---

## ViewModel 命名規範

**規則：`XxxView` ↔ `XxxViewModel`，檔案與 View 放在同名的頁面資料夾。**

2026-12-05 對照 `View/`、`ViewModel/` 的實際檔案（重構 Task 7.2）。「無」的列是容器、子區塊或只有畫面狀態的頁面（見上方 MVVM「例外」）：

| 頁面資料夾 | View | ViewModel |
|-----------|------|-----------|
| `EventsPage/` | EventsView、AddEventView、EventsCalendarView、ExportEventView | EventsViewModel、AddEventViewModel、EventsCalendarViewModel、ExportEventViewModel |
| | DuplicateEventSheet | DuplicateEventViewModel（`EventsView` 持有、傳給視窗） |
| | AddEventDateSection、AddEventCategorySection、AddEventDiscountSection | 無（子區塊，收 binding、值與 closure；編輯狀態是 `AddEventViewModel` 的 `CategoryEditor`／`DiscountEditor`） |
| | CalendarMonthYearPicker | 無（只有畫面狀態） |
| | EventWorkspaceView | 無（純導覽容器） |
| `POSPage/` | POSView、CashPaymentView、EPaymentView、CheckoutSummaryView | POSViewModel（購物車 `POSCart`、折扣選取 `POSDiscountSelection`）、CashPaymentViewModel、EPaymentViewModel（兩者共用 `CheckoutSubmitter`）、CheckoutSummaryViewModel |
| | CheckoutFlowView | 無（純流程容器） |
| | POSProductCard、POSGridCard、OutOfStockBadge、POSCheckoutFooter | 無（子元件，收值與 closure；增減元件由 POSView 傳入） |
| | POSBundleSection | 用父層的 POSViewModel（`@ObservedObject`） |
| `InventoryPage/` | InventoryView、InventoryProductDetailView、InventoryBundleDetailView、StockAdjustmentView、AddNewProductView、BundleFormView、InventoryReorderView | InventoryViewModel（清單列 `InventoryListRows`、套餐摘要 `InventoryBundleSummary`）、InventoryProductDetailViewModel（異動紀錄分組 `InventoryChangeHistory`）、InventoryBundleDetailViewModel、StockAdjustmentViewModel（調整輸入 `StockAdjustmentEditor`）、AddNewProductViewModel（初始庫存 `StockChangeEditor`）、BundleFormViewModel、InventoryReorderViewModel |
| | InventoryProductRow、InventoryBundleRow | 無（子元件，只收算好的列資料） |
| `ReportsPage/` | ReportsView、ProductPerformanceView、SalesAnalyticsView、TransactionHistoryView、TransactionDetailView、VoidTransactionView | ReportsViewModel、ProductPerformanceViewModel、SalesAnalyticsViewModel、TransactionHistoryViewModel、TransactionDetailViewModel、VoidTransactionViewModel |
| | ReportTimeRangeSelector、ProductPerformanceComponents、AdPassRemainingLabel | 無（子元件） |
| `SettingPage/` | SettingView、QRCodeListView、QRCodeEditView、DeviceNameEditView、BackupView、ImportFlowView、RecentlyDeletedView | QRCodeListViewModel、QRCodeEditViewModel、DeviceNameViewModel、BackupViewModel、ImportFlowViewModel、RecentlyDeletedViewModel |
| | ImportFlowSteps | 無（匯入流程各步驟的子畫面，用 `ImportFlowViewModel`） |
| | PaywallView | PaywallViewModel |
| | AdPromptView | AdPromptViewModel（由入口頁以 `@StateObject` 持有，鎖定頁 `MembershipLockedView` 的按鈕也用它） |
| | MembershipDetailView、MembershipCard | 無（直接用 `MembershipStore`；依狀態顯示什麼在 `MembershipCardContent`） |
| `Components/` | DeviceNameRequiredSheet、DeviceNameSavedLabel | DeviceNameViewModel（必填視窗用 `.required`；標示只讀 `DeviceNameViewModel.savedName()`） |
| | 其他共用元件（`DiscountBreakdownView`、`EventCardView`、`EntityImageView`、`SectionedScrollView`…） | 無 |
| `Root/` | RootTabView | 無；從其他 App 點開的 `.tilli` 由 `TilliApp` 持有的 `OpenedFileViewModel`（`ViewModel/Root/`）處理 |

---

## 檔案標頭規範

所有 `.swift` 檔案開頭都要有標頭註解，寫檔名、專案名，以及一到三行的檔案用途：

```swift
//
//  EventsViewModel.swift
//  Tilli
//
//  場次列表：讀取、搜尋、刪除場次。
//
```

- 不要求寫 `Created by`；已經有的保留，不特別刪。
- 不加 `import` 以外的其他前綴內容。

---

## 檔案組織規範

> 2026-12-05 對照過（重構 Task 7.2），以下是**實際結構**，新建檔案請照這裡放。

```
Tilli/
├── TilliApp.swift
│
├── Data/                       資料層
│   ├── EventDataSource         場次工作區的共用資料源
│   ├── CoreData/               Persistence、SoftDelete、EventPurge、StockRecalculator、EventJSONRecords、
│   │                           EventScopedFetch、JSONFieldCodec
│   │   └── Entities/           CDxxxEntity+CoreDataClass / +CoreDataProperties / +Mapping
│   ├── Repositories/           單一 entity 的 CRUD（Event / Product / Bundle / InventoryChange /
│   │                           Transaction / QRCode / User）；跨資料一次存檔的 LedgerWriter、
│   │                           EventDuplicator；共用操作 RepositorySupport
│   ├── Local/                  CoreData 以外的本機儲存：PaymentQRCodePreference、
│   │                           SharedEventRegistry、POSLayoutPreference、
│   │                           AutoBackupSettings（UserDefaults）、ExportFileStore（暫存檔）
│   ├── Membership/             會員狀態（MembershipStore）、StoreKit
│   ├── Ads/                    看廣告：通行、播放器、追蹤詢問、廣告編號
│   └── Backup/                 備份與匯入的讀寫
│
├── Model/
│   ├── Domain/                 業務模型（EventModel、ProductModel…）
│   └── Analytics/              報表的輸入與輸出結構（ReportInput、ReportModels）
│
├── Service/                    無狀態的計算單元，依領域分資料夾
│   ├── Event/                  場次日期規則
│   ├── Bundle/                 套餐／組合
│   ├── Checkout/               定價、折扣、攤提、結帳紀錄
│   ├── Transaction/            交易索引、明細、作廢（VoidRecorder）
│   ├── Inventory/              庫存推導、可售判斷、低庫存門檻
│   ├── Analytics/              報表的【計算】
│   ├── Membership/             會員狀態推導、功能權限、看廣告得到什麼
│   ├── Backup/                 備份格式（BackupSnapshot、BackupCodec）、合併規則、自動備份時機
│   ├── Export/                 Excel 產生
│   └── SoftDelete/             「最近刪除」30 天規則
│
├── Utilities/
│   ├── Identity/               DeviceIdentity、DeviceName、AccountIdentity、Ownership
│   ├── Helpers/                MoneyHelper、TextHelper、ImageProcessor
│   └── DesignSystem.swift
│
├── Extensions/                 型別擴充（多語言、日期格式、列表分隔符、版本號…）
├── Debug/                      實機測試用假資料（SampleDataSeeder，只在 Debug 建置；開關 TilliApp.seedSampleData）
│
├── View/
│   ├── Root/                   RootTabView（App 根視圖）
│   ├── Components/             跨頁面可重用元件
│   └── EventsPage/  POSPage/  InventoryPage/  ReportsPage/  SettingPage/
│
└── ViewModel/                  ⭐ 比照 View 分組，同名資料夾（Root/ 是 OpenedFileViewModel）
    └── Root/  EventsPage/  POSPage/  InventoryPage/  ReportsPage/  SettingPage/
```

各資料夾的職責說明在 `docs/architecture/folders.md`（架構地圖「資料夾結構」分頁）；新增或改名資料夾時兩邊一起改。

### 放置判斷

| 要放什麼 | 放哪 |
|---------|------|
| 某個 entity 的 CRUD | `Data/Repositories/` |
| CoreData 以外的本機儲存（檔案、UserDefaults 紀錄） | `Data/Local/` |
| 無狀態的計算（折扣、攤提、索引） | `Service/<領域>/`；沒有對應領域才放 `Service/` 根目錄。Service 不碰 `UserDefaults`、`FileManager`、`NSManagedObjectContext`：要的值由呼叫端讀好傳入（例：`AutoBackupPolicy.isDue` 吃 `AutoBackupSettings` 的值；`XLSXWriter.data(for:)` 只回傳位元組，寫檔在 `ExportFileStore`） |
| 裝置、帳號、擁有權 | `Utilities/Identity/` |
| 報表的輸入／輸出結構 | `Model/Analytics/` |
| 純函式工具（金額、文字、圖片、日期） | `Utilities/Helpers/` |
| 只有一個頁面用的 View | `View/<該頁>Page/`（拆出的子區塊、卡片也放這裡，只收 `@Binding`、值與 closure，不另建 VM） |
| 兩個以上頁面用的 View | `View/Components/` |
| ViewModel | `ViewModel/<對應頁>Page/` |
| 只有一個 ViewModel 用的值型別（表單的子編輯器、頁面的區塊摘要，例如 `CategoryEditor`、`DiscountEditor`、`POSCart`、`POSDiscountSelection`、`StockChangeEditor`、`StockAdjustmentEditor`、`InventoryBundleSummary`、`InventoryChangeHistory`；同頁資料夾兩個 VM 共用的列資料如 `InventoryListRows` 也放這裡） | 與該 ViewModel 同資料夾；VM 以 `@Published var` 持有（不另建子 `ObservableObject`），衍生的摘要用計算屬性建立 |
| 同一頁幾個 ViewModel 共用、**持有 Repository／寫入元件實例**的流程（例如 `CheckoutSubmitter`：現金與電子支付共用的結帳送出，持有 `LedgerWriter`、`ProductRepository`） | 與那些 ViewModel 同資料夾（`ViewModel/<頁>/`）。不放 `Service/`（Service 不碰儲存、不持有 Repository），也不放 `Data/Repositories/`（不是一種資料的 CRUD，也不是跨頁的寫入擁有者）；它呼叫的純計算仍在 Service（`CheckoutRecorder`），寫入仍經 `LedgerWriter` |

### 命名

- **一個 Repository 一種資料**，命名 `XxxRepository`（`EventRepository` 只管場次 CRUD、最近刪除、類別存檔）。
- 跨多種資料、一次存檔的寫入流程各有一個擁有者，放 `Data/Repositories/`、用動作命名：**流水帳（交易、作廢、銷售／作廢回流異動、庫存重算）只經 `LedgerWriter`**；複製場次只經 `EventDuplicator`。不要把這類流程塞回某個 Repository。
- 其他跨 entity 或非 CRUD 的協調者用 `XxxManager`，且**不要放在 `Repositories/`**
- View ↔ ViewModel 同名：`XxxView` ↔ `XxxViewModel`
- ⚠️ **不要用實作細節當名字。** 例：原 `SyncableImageView` 在同步層移除後名稱就失效了，已改名 `EntityImageView`

### ⚠️ 判斷「檔案是否可刪」的注意事項

不能只 grep 型別名稱 —— **一個檔案可能匯出不帶自己名字的 API**。

實例：`ActivityViewController.swift` 用型別名搜尋看起來零使用，但它同時定義了
`extension View { func shareSheet(...) }` 與 `extension UIActivity.ActivityType { defaultExcludedTypes }`，
`ReportsView` 正在用。刪掉會直接編譯失敗。

**刪檔前請列出該檔所有頂層宣告，逐一確認：**

```bash
grep -nE "^(struct|class|enum|extension|protocol|func|var|let) " <file>
```

---

## HTML 文件（docs/html/）

手寫的 HTML 都放這裡，不和 `.md` 混放。例外：架構地圖 `docs/architecture/index.html` 由 `scripts/build_docs.py` 產生，和它的來源放在一起，不要手改。新增時依用途選資料夾：

| 位置 | 放什麼 | 要不要更新 |
|------|------|------|
| `features/` | 功能說明頁（見下一節） | 改規則時同一次修改更新 |
| `guides/` | 操作步驟（設定帳號、怎麼測試） | 步驟變了就更新 |
| `mockups/` | 討論用的畫面草稿 | 不更新，現況以程式為準 |

---

## 功能說明頁（docs/html/features/）

手寫的 HTML 說明頁，一個功能一頁，描述**目前規則**（不是某一批的快照）：檔案職責、流程、可操作的 demo。單一檔案、不連外部資源，瀏覽器直接打開。

| 頁面 | 功能 | 跟著改的範圍 |
|------|------|------|
| `backup.html` | 備份與還原（整個 App、單一場次、自動備份、擁有者制） | `Data/Backup/`、`Service/Backup/`、`AccountIdentity`、`DeviceIdentity`、`Ownership`、`SharedEventRegistry`、備份相關 ViewModel／View、備份測試檔 |
| `oversold-stock.html` | 超賣商品的手動庫存調整 | `StockAdjustmentEditor`（商品詳細頁調整面板的輸入與存檔檢查）、`StockChangeEditor`（新增商品的初始庫存）、`InventoryLedger` 的超賣規則 |

規則：
1. 改到上表範圍的規則、檔案職責，或新增／刪除／改名相關檔案時，**同一次修改**更新該頁，並改頁首的「最後更新」日期與 commit。
2. 頁面內容依程式碼寫，demo 的判斷要跟程式的規則一致（例如 `BackupMerger.adoptsIncoming`、`RestoreCheck.check` 的順序）。
3. 這些頁沒有 pre-commit 檢查，要靠自己記得；新增功能說明頁時把它加進上表與 `CLAUDE.md` 的文件表。

## 版本記錄

| 日期 | 變更 |
|------|------|
| 2026-09-12 | 全面對照實際程式碼更新：<br>① 規則 1 新增「例外 2：場次工作區的共用資料源」（`EventDataSource`）<br>② 刪除「要移除的舊 pattern」表（4 個項目指向的檔案都已在 `_Deprecated/`）<br>③ ViewModel 命名規範改為實際的 15 組 View↔ViewModel 對應<br>④ 檔案組織規範改寫為實際結構，新增放置判斷表、命名規則、「判斷檔案是否可刪」的注意事項 |
| 2026-09-12 | 多語言規範修正與擴充：<br>① 修正文件漂移 —— 原本寫 `String(localized:)`，實際應為 `String.localized(_:)`（原生 init 會繞過 `Bundle.appLocalized`）<br>② 新增「日期與數字格式：先確認吃哪一條通道」一節（三通道對照表 + 4 條規則），並標注通道 3 不跟隨 App 語言是已知未解問題（`FEATURE_PLAN_V1.md` §1.7） |
| 2026-09-12 | 第 1 批落地後補規範：<br>① 規則 1 例外 2 補上 `EventDataSource` 的實際位置、注入方式、「用 `load*()` 複製快照而非 Combine 訂閱」、「切換篩選條件不重載」<br>② 新增「共用計算元件：不要再各自實作」一節（9 個元件對照表 + 三條原則 + 歷史快照 vs 冗餘欄位的判斷規則） |
| 2026-09-13 | 新增「測試規範」一節：`TilliTests` 是 synchronized group（丟檔即納入）、什麼該寫單元測試的判斷表、三個踩過的坑（共用 `NSManagedObjectModel`／`assertionFailure` 會 trap 測試／避開 `Auth.auth()`）、命名與寫法 |
| 2026-10-08 | 「共用計算元件」表新增 `RevenueAllocator`（第 4 批）：攤提在付款 VM 寫入流水帳前完成，報表只加總 |
| 2026-10-28 | 「共用計算元件」表新增 `BundleValidator`、`BundleAvailability`（含 `comboWarning`、`displayText`）、`ComboApplier`、`CartPricing`、`CheckoutRecorder`、`TransactionBreakdown`（第 5 批） |
| 2026-10-28 | 第 5 批最終審查：`CartPricing.discountBase` 成為折扣基準唯一實作；`BundleValidator.bundles(referencingAnyOf:)` 供刪除類別守衛使用 |
| 2026-11-04 | MVVM 規則新增第 5 條「一個頁面一個 ViewModel」與例外清單；「共用計算元件」表新增交易編號與付款方式顯示文字 |
| 2026-11-04 | 第 7 批 交易作廢：「共用計算元件」表新增 `TransactionVoidIndex`（交易是否作廢／有效交易的唯一來源）；`EventDataSource.transactions` 改為有效交易、`allTransactions` 為全部 |
| 2026-11-05 | 「共用計算元件」表新增一次存檔的寫入 API（`recordCheckout`／`recordVoid`／`addProduct(initialChange:)`／`updateProduct(stockChange:)`）與 `SuccessHUD`；原則新增第 4 條「庫存與庫存異動紀錄在同一次存檔完成」 |
| 2026-11-05 | 多語言規則 3 補充：畫面金額整數不顯示小數、有分顯示兩位（`MoneyHelper.format`）；CSV 固定小數位數（`toDisplayString`） |
| 2026-11-12 | 第 1 批 Task 4：「共用計算元件」表新增 `InventoryLedger`／`StockRecalculator`（庫存由異動推導、可超賣、重複作廢只回補一次） |
| 2026-11-12 | 第 1 批 Task 8：「共用計算元件」表新增 `PaymentQRCodePreference`（收款碼預設與場次上次用的只存 UserDefaults） |
| 2026-11-13 | 第 1 批 Task 11：「共用計算元件」表新增 `BundleDeletionImpact`／`SoftDeleteOps.applyBundleImpact`（刪除被套餐／組合使用的商品、類別改為確認後連帶處理）；移除 `BundleValidator.bundles(referencingAnyOf:)` |
| 2026-11-18 | 第 2 批 Task 3：「共用計算元件」表新增 `BackupMerger`（含 `BackupTimestamp` 毫秒比較）、`PriceMismatchFinder` |
| 2026-11-19 | 第 2 批 Task 6b：共用中場次改價提醒（商品單價、套餐／組合價格、折扣新增／修改／刪除、刪除套餐）；提醒由表單的上一頁在表單關閉後顯示，判斷一律走 `SharedEventRegistry.isShared` |
| 2026-11-18 | 第 2 批 Task 4：「共用計算元件」表新增 `BackupImporter`（匯入一次存檔、失敗撤回）、`SharedEventRegistry`（共用中的場次只存 UserDefaults） |
| 2026-11-19 | 第 2 批 Task 7：幫手來回整合測試（`HelperRoundTripTests`）；共用計算元件表無新增 |
| 2026-11-19 | 第 2 批最終審查：「共用計算元件」表新增 `BackupCodec`（共用日期格式化器、背景解碼成 `ImportFileRequest`）、`BackupStore`（檔名含裝置名稱、iCloud 只清這台的舊檔）；更新 `BackupImporter`（匯入後記資料變更時間、新收款碼排在後面）、`PriceMismatchFinder`（帶幣別）；新增「備份檔要容忍欄位缺少」（新欄位用 `decodeIfPresent`） |
| 2026-12-01 | 新增「功能說明頁」：`docs/html/features/backup.html`、`oversold-stock.html` 描述目前規則，改規則時同一次修改更新；`InventoryLedger` 補上手動編輯庫存只能填 0 以上 |
| 2026-12-03 | 第 3 批：「共用計算元件」表新增 `ReportCalculator`、`SharePercentage`、`BundleServings`、`XLSXWriter`／`ReportWorkbooks`，移除 `CSVExporter`（匯出改成 Excel）；多語言規則 3、4 改成 Excel 的寫法 |
| 2026-12-03 | 第 3 批：`DiscountCalculator` 的百分比折扣改成折後金額四捨五入到幣別最小單位（客人付多少帳上記多少）；`EventDataSource.reloadIfNeeded()`／`dataVersion`：有存檔才重讀、資料沒變報表不重算 |
| 2026-12-03 | 多語言規範新增「套餐／組合用詞」：英文介面套餐為 Set、組合為 Combo，不使用 bundle；14 個英文字串由 Bundle 改為 Set |
| 2026-12-03 | 資料夾整理（只搬檔、不改邏輯）：`Service/` 依領域分 `Bundle/`、`Checkout/`、`Transaction/`、`Inventory/`；`EventDataSource` 移到 `Data/`；`BundleImageStore`、`PaymentQRCodePreference`、`SharedEventRegistry` 移到 `Data/Local/`；身分與擁有權移到 `Utilities/Identity/`；檔案組織規範同步改寫 |
| 2026-12-04 | 重構第 2 批 Task 2.2：「共用計算元件」表新增 `BundleRepository`；`EventJSONRecords` 只剩折扣；`BundleImageStore`（套餐照片檔）刪除，照片改存 `CDBundleEntity.imageData` |
| 2026-12-04 | 架構地圖新增「資料夾結構」分頁：結構樹由程式碼產生，各資料夾說明在 `docs/architecture/folders.md`，缺說明或多出不存在的資料夾會擋 commit |
| 2026-12-04 | 重構 Task 3.2：檔案組織「命名」改成一個 Repository 一種資料、流水帳只經 `LedgerWriter`、複製場次只經 `EventDuplicator`；「共用計算元件」表新增 `EventDateRules`、`EventDuplicator`；規則 3 注入清單補上 `BundleRepository`、`LedgerWriter`、`EventDuplicator`；`DateValidationHelper` 刪除 |
| 2026-12-04 | 重構 Task 4.1：Service 不碰 UserDefaults／FileManager／NSManagedObjectContext（放置判斷補例子）；MVVM 規則新增第 6 條「ViewModel 不碰儲存細節」；「共用計算元件」表新增 `AutoBackupSettings`、`ExportFileStore`、`PreRestoreBackup`，`XLSXWriter` 只回傳位元組、`BackupImporter` 補實例版 |
| 2026-12-04 | 重構 Task 4.3：「共用計算元件」表新增 `MoneyHelper`（`rounded`／`round` 預設 `.plain`／`toChartDouble`）、`ImageProcessor`（`cropToSquare`、VM 存檔前壓縮，Model 只存 `Data`）；`[TransactionModel].summary` 位置改為 `Model/Domain/TransactionModel+Summary.swift` |
| 2026-12-05 | 重構第 5 批：MVVM 規則新增第 7 條「`body` 沒有副作用、View 不算資料」；「共用計算元件」表新增 `CheckoutSubmitter`／`CheckoutAlerts`（結帳送出的唯一路徑，日期檢查用補記帳日期） |
| 2026-12-05 | 重構 Task 6a：「共用計算元件」表新增 `RepriceReminder`；放置判斷新增「只有一個 VM 用的值型別放在該 VM 旁、以 `@Published var` 持有」；`AddEventViewModel`／`POSViewModel`／`InventoryViewModel` 的提醒視窗改成 `@Published var alert: <頁>AlertKind?`，`Alert` 由 View 依它產生 |
| 2026-12-05 | 重構 Task 6b：ViewModel 對應表加 `DuplicateEventSheet`↔`DuplicateEventViewModel` 與場次設定、收銀頁拆出的子 View；放置判斷註明子區塊只收 binding／值／closure |
| 2026-12-05 | 重構 Task 7.1：「測試規範」新增測試檔的資料夾放置規則（照 `Tilli/` 的資料夾，共用工具留根目錄）；`BundleRepository` 列拿掉已刪除的 `updateOrder` |
| 2026-12-05 | 重構 Task 7.2 文件總整理：資料同步規則 1–4 的範例改成現有程式（`EventsView`、`VoidTransactionView`、`completedCheckoutAmount`、場次列表摘要）；「共用計算元件」表新增 `VoidRecorder`、`BackupExporter`／`BackupSnapshot`、`AutoBackupPolicy`／`AutoBackupScheduler`，更新 `BackupImporter`（只用實例 API、套餐照片在同一次存檔）、`BackupStore`（實際 API 與含種類的檔名）、`InventoryLedger`（`isManualStockAllowed` 在 `StockChangeEditor`）、`ImageProcessor`（尺寸是點）；原則 2 的 clamp 位置改成 `DiscountCalculator`／`CheckoutSubmitter`；測試坑 3 改寫（Auth 已移除）；ViewModel 對應表依實際檔案重列；檔案組織樹補 `EventScopedFetch`、`JSONFieldCodec`、`LedgerWriter` 等；放置判斷新增「持有 Repository 實例、同頁 VM 共用的流程放 `ViewModel/<頁>/`」（`CheckoutSubmitter`） |
| 2026-12-07 | 重構後追加修正 §4b-10：「共用計算元件」表新增 `EventPurge`（永久刪除改硬刪除）；`RecentlyDeleted.isImageExpired` 改名 `isExpired`；`update(from:)` 說明拿掉 `purgedAt` |
| 2026-12-07 | 管理商品頁改版（`docs/superpowers/specs/2026-12-07-inventory-ux-design.md`）：「共用計算元件」表新增 `SearchField`、`repriceReminderAlert`；`InventoryLedger` 列的手動庫存規則改在 `StockAdjustmentEditor`；ViewModel 對應表加商品／套餐詳細頁、調整庫存面板，清單子元件改成 `InventoryProductRow`／`InventoryBundleRow`；放置判斷的值型別例子加 `StockAdjustmentEditor`、`InventoryChangeHistory`、`InventoryListRows`；功能說明頁表更新 `oversold-stock.html` 範圍 |
| 2026-12-16 | 第 4 批（會員收費）：「共用計算元件」表新增 `FeatureGate`、`MembershipStore`、`membershipPaywall`；規則 3 補 `MembershipStore` 的注入方式；`MyPage` 改名 `SettingPage` |
| 2026-12-17 | 「共用計算元件」表新增 `CardStyles`；日期字串一律西元年（`DateFormatter.gregorian`） |
| 2026-12-17 | 新增「HTML 文件」：手寫的 HTML 集中到 `docs/html/`（`features/`、`guides/`、`mockups/`），架構地圖留在 `docs/architecture/` |
| 2026-12-17 | 第 5 批（看廣告）：「共用計算元件」表新增 `AdPassStore`、`RewardedAdPlayer`、`AdPromptViewModel`，`FeatureGate` 與 `membershipPaywall` 列補看廣告；ViewModel 對應表加 `AdPromptView`；資料夾結構補 `Data/Membership`、`Data/Ads`、`Service/Membership` |
| 2026-12-18 | 檔案標頭規範：改為寫檔案用途，不要求 `Created by` |
