# 管理商品頁改版（效能＋清單／詳細頁／調整庫存）設計

> 2026-12-07。分支 `feature/InventoryUX`。討論紀錄：`docs/plans/INVENTORY_UX_BRAINSTORM.md`；版面草稿：`docs/html/mockups/inventory-ux-mockups.html`（A2、B2、C1-a、D1、E1／E2、F1、G2）。
> 實作計畫：`docs/superpowers/plans/2026-12-07-inventory-ux.md`。
> 同時完成 `FEATURE_PLAN_V1.md` §10「功能 H：庫存 ＋／− 與盤點雙模式」（V2 §2 列為 Backlog）。

## 1. 目標

1. **修 lag**：管理商品頁上下捲動、點開商品會卡（使用者 2026-12-07 回報；收銀頁不卡）。
2. **改版**：清單只列商品／套餐，點進詳細頁；異動紀錄與調整庫存在商品詳細頁；調整庫存可用 ＋／− 或填實際數量。

## 2. lag 的原因與修法

| 原因（`INVENTORY_UX_BRAINSTORM.md` §3） | 修法 |
|------|------|
| 捲動時 `SectionedScrollView` 每格畫面重跑 body，管理商品頁每個區塊都重算（類別篩選＋兩次排序、套餐摘要、掃全部異動判斷裝置名稱、展開卡片的異動篩選排序），每張卡片的 `EntityImageView` 重新 `UIImage(data:)` | 清單資料在 `InventoryViewModel` **算好存起來**（`@Published private(set) var sections`），只在載入、搜尋文字改變時重算；區塊內容只讀存好的陣列。列上的縮圖由 VM 解碼一次、依商品 id＋圖片資料快取，列不再解碼 |
| 點開商品：整頁重畫＋一次畫出範圍內全部異動 | 清單不再展開；異動紀錄在商品詳細頁，銷售依日合併（一天一列），單筆明細點開才畫，清單用 `LazyVStack` |
| 載入時每個商品各 `filter` 一次全部異動（商品數 × 異動數） | 清單不需要異動；匯出時才依 `productId` 分組一次 |

`SectionedScrollView` 本身不改（收銀頁共用且不卡），只加一個參數：搜尋中隱藏 chip 列。

## 3. 畫面與規則

### 3.1 清單（`InventoryView`，A2＋D）

- 上方：搜尋框（取代時間範圍選擇器）。不是這台的場次照舊顯示「這是 X 的場次…」。
- chip 列＋區塊：組合、套餐、各類別（規則不變：類別內有庫存在前、無庫存在後，組內依 `sortOrder`；含已下架）。
- 每一列：縮圖（組合沒有圖）、名稱（已下架加「已下架」標籤、整列灰）、價格；商品列右邊是庫存徽章（低庫存／超賣紅字，已下架一律灰字，規則同現在的卡片），套餐列第二行是內容摘要、有警告時第三行紅字（`InventoryBundleSummary.summary`／`warning`，規則不變）；列尾 `›`。
- **點列進詳細頁**：商品 → 商品詳細頁；套餐／組合 → 套餐詳細頁。清單上沒有 ⋯ 選單。
- 搜尋（D）：比對規則沿用現有 `searchText`（商品名稱；套餐依 `InventoryBundleSummary.listed`）；輸入中隱藏 chip 列；沒有結果時顯示現有的「查無結果」空狀態。
- 右上角：排序、匯出（不變的位置）；右下 ＋：新增商品／套餐／組合（不變）。

### 3.2 商品詳細頁（`InventoryProductDetailView`，B2＋C 入口＋E1）

- 標題：商品名稱。右上 ⋯（只有這台的場次、而且是從清單進來；2026-12-08 起從套餐詳細頁進來沒有 ⋯）：編輯商品、下架／上架、刪除（沒賣過才有；規則、確認視窗文字與 `BundleDeletionImpact` 影響說明都沿用現在的卡片選單）。刪除成功後自動返回上一頁。
- 現有庫存卡片：大字庫存、警告標籤（超賣／庫存不足；庫存正常與已下架不顯示，2026-12-08 拿掉「庫存正常」），沿用現有文字。
- 「調整庫存」按鈕（只有這台的場次，從套餐進來也有）：打開調整庫存頁（3.4）。
- 時間範圍選擇器（`ReportTimeRangeSelector`，預設同現在：無限期場次最近 30 天、其他全部）。
- 異動紀錄（B2）：依日分組（新到舊，標題用 `DateFormatter.monthDayWeekday`）。每天：
  - 「銷售出庫」合成一列：原因、合計變化量、筆數、時間範圍（最早–最晚）；點一下展開單筆（變化量、來自〈套餐〉、裝置名稱、時間），再點收起。
  - 其他異動（進貨、退貨、盤損、作廢回流、其他調整…）每筆一列，顯示原因（自訂原因優先，`displayReasonName`）、變化量、裝置名稱、時間。
  - 同一天內依時間新到舊排；銷售列的位置用當天最後一筆銷售的時間。
  - 裝置名稱只在場次有兩台以上裝置時顯示（`DeviceName.showsDeviceNames`，詳細頁載入時算一次）。
  - 範圍內沒有異動：顯示現有的「此時間範圍內無異動紀錄」。
- 異動列出全部紀錄（跟現在一樣，不排除無效的作廢回流）。
- **導覽單向**：商品詳細頁不連到套餐。

### 3.3 套餐詳細頁（`InventoryBundleDetailView`，G2）

- 標題：套餐／組合名稱。右上 ⋯（只有這台的場次）：編輯（打開現有 `BundleFormView`）、下架／上架（直接執行，同現在）、刪除（確認視窗文字同現在，刪除後返回清單）。
- 上方卡片：價格；狀態：已下架 →「已下架」；有警告 → 警告文字（`InventoryBundleSummary.warning`，紅）；其他不顯示（2026-12-08 拿掉「可以賣」）。
- 組合另顯示「任選 N 個」。
- 「品項」（套餐的成員、組合的候選商品，2026-12-08 標題統一）：依 `productIds` 順序，每列縮圖、名稱（已下架標籤）、庫存徽章（同清單）、`›`；點了推入**商品詳細頁**（3.2），那一頁沒有 ⋯，只能看庫存、調整庫存。
- 不放調整庫存面板：庫存只從商品詳細頁一個入口改。
- 最深的路徑：清單 → 套餐詳細頁 → 商品詳細頁 → 調整面板／編輯表單。

### 3.4 調整庫存頁（`StockAdjustmentView`，C1-a）

從商品詳細頁打開，2026-12-08 起跟結帳一樣**直接整頁**（`presentationDetents([.large])`、拖曳條、右上 ✕ 關閉；草稿 `docs/html/mockups/inventory-ux-adjust-fullpage.html`）。由上而下**位置固定**：商品縮圖／名稱／現有庫存（超賣紅字）、模式切換、輸入區（含預覽與超賣提示的位置）、原因（一排 4 個、兩排）、「其他調整」輸入框的位置（沒選時空著）；「儲存」釘在底部，有鍵盤時在鍵盤上方；鍵盤上方有「完成」收起鍵盤。兩種模式（分段切換），**內容區高度固定**，切換時不跳動：

| 模式 | 輸入 | 變化量 |
|------|------|--------|
| 增減數量（預設） | − ／數字／＋，數字顯示 `+3`、`−2`、`+0`，下方不標「件」 | 按的次數 |
| 盤點實際數量 | 實際剩下的數量（只能數字、最多 9 位、不能負數） | 實際數量 − 現有庫存 |

兩種模式下方都顯示預覽「42 → 45 件」（盤點另顯示差額）。

**原因（C1-a）**：7 個手動原因固定順序全部列出 —— 進貨入庫、退貨入庫、盤損調整、損壞報廢、過期銷毀、內部領用、其他調整。可選的依變化量正負（沿用 `InventoryChangeReason.availableReasons(for:)`）：＋ 進貨入庫、退貨入庫、其他調整；− 盤損調整、損壞報廢、過期銷毀、內部領用、其他調整；0 全部不能選。不能選的灰掉、按了沒反應。正負改變而目前原因不在可選清單時，自動改成可選清單的第一個（＋ 進貨入庫、− 盤損調整）。選「其他調整」時下方出現輸入框（「請輸入調整原因」）。

**能不能儲存**（不符合時「儲存」灰掉、按不下去；守衛只拒絕）：
- 變化量 ≠ 0；
- 調整後庫存 ≥ 0（`isManualStockAllowed`，規則不變：手動不能存成負數）；
- 選「其他調整」時自訂原因去掉空白後不能是空的（新規則）。

**限制**：增減模式下「−」在調整後會變負數時按不下去；「＋」在調整後超過 9 位數時按不下去。超賣的商品（現有庫存為負）：顯示「目前超賣 N 件，調整後要 0 件以上才能儲存」，「−」按不下去，要按 ＋ 到 0 以上或用盤點填實際數量。

**存檔**：一筆異動（變化量、原因、自訂原因只在「其他調整」時帶），經 `ProductRepository.updateProduct(_:productModel:stockChange:)` 與商品（庫存 = 原庫存 + 變化量，其他欄位不變）**同一次存檔**；不新增只寫異動的 API。失敗：顯示「儲存失敗」提醒、留在面板。成功：關閉面板，商品詳細頁與清單重新載入。

### 3.5 編輯商品表單（`AddNewProductView`，E2）

- **編輯時沒有「庫存」區塊**；存檔時庫存用原本的值，不記異動。
- 新增商品照舊填初始庫存（記「進貨入庫」）。
- 其他規則不變（同名檢查、賣過不能改名稱／類別、改價提醒、改價守衛）。

### 3.6 匯出（F1）

- 庫存 Excel 一律匯出**整個場次**（`ReportTimeRange` 的 `.all`）：總覽的「期間入庫／出庫／淨變化」即全場次合計，異動明細列出全部。欄位、分頁不變。
- 清單上沒有時間範圍選擇器。

### 3.7 改價提醒

規則不變（`RepriceReminder`）；提醒在**表單關閉後回到的那一頁**顯示：
- 從商品詳細頁編輯商品、從套餐詳細頁編輯套餐 → 回到該詳細頁後顯示。
- 從套餐詳細頁刪除套餐、從商品詳細頁刪除商品而連帶刪掉套餐／組合（2026-12-08 補上）→ 返回清單（工作區）後顯示。
- 新增商品／套餐（清單的 ＋）→ 同現在，回到工作區後顯示。
提醒的 alert＋「重新匯出」打開 `ExportEventView` 的 sheet 抽成共用修飾器，工作區與兩個詳細頁共用一份。

### 3.8 不是這台的場次

清單、兩個詳細頁都能看、能點進去；沒有 ＋、沒有 ⋯、沒有「調整庫存」。寫入守衛仍在 Repository（`isEditable`）。

## 4. 架構

依 `CONVENTIONS.md`：一個頁面一個 ViewModel（`XxxView` ↔ `XxxViewModel`）；場次工作區內資料一律從 `EventDataSource` 取；寫入經 Repository，由 VM 在 `updateRepositories(...)` 取得；寫入後用 callback 通知上一頁重新載入；資料源匯入重載（`didReloadAfterImport`）時詳細頁也更新；提醒視窗用 `@Published var alert: <頁>AlertKind?`，`Alert` 由 View 產生；使用者可見文字走 `Localizable.xcstrings`（上方中文註解）。

| 檔案 | 職責 |
|------|------|
| `View/InventoryPage/InventoryView.swift`（改） | 清單＋搜尋；`InventoryFormTarget` 只剩新增；新增 `InventoryDetailTarget`（`.product(UUID)`／`.bundle(UUID)`），點列設定它 |
| `View/InventoryPage/InventoryProductRow.swift`、`InventoryBundleRow.swift`（新，取代 `InventoryProductCard`、`InventoryBundleCard`） | 清單列（子元件，只收值） |
| `View/InventoryPage/InventoryProductDetailView.swift`（新） | 商品詳細頁 |
| `View/InventoryPage/InventoryBundleDetailView.swift`（新） | 套餐詳細頁；成員推入商品詳細頁 |
| `View/InventoryPage/StockAdjustmentView.swift`（新） | 調整庫存面板 |
| `View/Components/SearchField.swift`（新） | 場次頁與管理商品頁共用的搜尋框（從 `EventsView` 抽出，樣式不變） |
| `View/Components/RepriceReminderAlert.swift`（新） | 改價提醒 alert＋重新匯出 sheet 的修飾器 |
| `View/Components/SectionedScrollView.swift`（改） | 新增 `showsChipRow` 參數（預設 true） |
| `View/EventsPage/EventWorkspaceView.swift`（改） | 推入兩個詳細頁（`navigationDestination(item:)`）；改價提醒改用共用修飾器 |
| `ViewModel/InventoryPage/InventoryViewModel.swift`（改） | 清單資料（存好的 `sections`、列資料、縮圖快取）、搜尋、匯出（全場次）、新增後的改價提醒；**移除**時間範圍、展開、異動篩選、商品與套餐的編輯／下架／刪除（搬到詳細頁 VM） |
| `ViewModel/InventoryPage/InventoryListRows.swift`（新） | 清單列的值型別（`InventoryProductRowItem`、`InventoryBundleRowItem`）與縮圖快取 `InventoryThumbnailCache` |
| `ViewModel/InventoryPage/InventoryProductDetailViewModel.swift`（新） | 商品、庫存狀態、時間範圍、異動分組、下架／上架／刪除（含確認視窗與失敗訊息，從 `InventoryViewModel` 搬來）、改價提醒 |
| `ViewModel/InventoryPage/InventoryChangeHistory.swift`（新） | 異動依日分組、銷售合併（純值型別，只有商品詳細頁 VM 用） |
| `ViewModel/InventoryPage/InventoryBundleDetailViewModel.swift`（新） | 套餐、狀態、成員列、下架／上架／刪除（從 `InventoryViewModel` 搬來）、改價提醒 |
| `ViewModel/InventoryPage/StockAdjustmentViewModel.swift`（新） | 持有 `StockAdjustmentEditor`、存檔 |
| `ViewModel/InventoryPage/StockAdjustmentEditor.swift`（新） | 調整面板的輸入、原因可選規則、能不能存、組異動；`isManualStockAllowed` 從 `StockChangeEditor` 搬來 |
| `ViewModel/InventoryPage/StockChangeEditor.swift`（改） | 只剩新增商品的初始庫存 |
| `ViewModel/InventoryPage/AddNewProductViewModel.swift`、`View/InventoryPage/AddNewProductView.swift`（改） | 編輯時沒有庫存區塊、不記異動 |

`InventoryProductItem`（現有，`ReportWorkbooks.inventory` 的輸入）保留給匯出用，拿掉 `isExpanded`。

## 5. 文件（同一次修改更新）

- `docs/architecture/pages.md`：`InventoryView` 改寫；新增 `InventoryProductDetailView`、`InventoryBundleDetailView`、`StockAdjustmentView`；`AddNewProductView`、`BundleFormView` 的說明。
- `docs/architecture/sequences/03-save-product.md`：編輯不再調庫存；新增 `09-adjust-stock.md`（調整庫存）。
- `docs/CONVENTIONS.md`：ViewModel 對應表、放置判斷的值型別例子、`InventoryLedger` 列的 `isManualStockAllowed` 位置、`SearchField`／`RepriceReminderAlert` 共用元件、功能說明頁表、版本記錄。
- `docs/html/features/oversold-stock.html`：超賣商品改在調整面板處理的規則與 demo、「最後更新」。
- `docs/plans/FEATURE_PLAN_V2.md`：V1 Backlog「庫存 ＋／− 與盤點雙模式」標完成、§3 加這一批、版本記錄。
- `docs/plans/INVENTORY_UX_BRAINSTORM.md`：狀態。

## 6. 不做

- 不改 `SectionedScrollView` 的捲動追蹤（收銀頁不卡）。
- 不改資料結構（CoreData、`ARCHITECTURE.md` §4 不動）。
- 不在套餐頁調庫存；商品頁不列「被哪些套餐使用」。
- 異動紀錄不排除無效的作廢回流（維持現狀）。
