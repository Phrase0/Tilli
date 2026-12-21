# 管理商品（庫存）頁：效能與 UI/UX 討論紀錄

> 狀態：**已實作**（2026-12-07，待使用者手動驗收；實作與計畫的差異見 `FEATURE_PLAN_V2.md` §3「穿插 — 管理商品頁改版」，搜尋套餐只比對名稱）。設計見 `docs/superpowers/specs/2026-12-07-inventory-ux-design.md`。分支 `feature/InventoryUX`（從 `refactor/FolderStructure` 開）。
> 用途：對話清掉後接續討論的依據。下一步見文末「接續時從這裡開始」。

## 1. 使用者提出的問題與想法

- 場次資料量大時，管理商品頁會 lag。
- 想改進這一頁的 UI/UX，使用者舉的例子：
  - **異動紀錄改成點進下一頁才顯示**（現在是在清單上展開商品卡片，直接列出所有異動）。
  - **修改庫存可以用 ＋／−**（現在只能改「總數」）。
- 希望用 HTML 畫版面輔助討論。

## 2. 目前的做法（2026-12-07 讀程式碼的結果）

| 部分 | 現況 | 檔案 |
|------|------|------|
| 頁面 | 上方時間範圍選擇器 → 依「組合、套餐、各類別」分區的卡片清單；右下 ＋ 選單新增商品／套餐／組合；不是這台的場次只能看 | `Tilli/View/InventoryPage/InventoryView.swift` |
| 清單容器 | `SectionedScrollView`：`ScrollView` 裡是**一般 `VStack`**（不是 Lazy），所有區塊、所有卡片一次建好；用 `GeometryReader` 追蹤捲動位置（chip 列跟著捲動） | `Tilli/View/Components/SectionedScrollView.swift` |
| 商品卡片 | 點卡片展開：顯示現有庫存＋時間範圍內**全部**異動紀錄（`ForEach`，一次畫完）；⋯ 選單：編輯、下架／上架、刪除（沒賣過才能刪） | `Tilli/View/InventoryPage/InventoryProductCard.swift` |
| 修改庫存 | 進商品表單（`AddNewProductView`）改「庫存」欄：編輯時填的是**實際剩下的數量**，與原庫存的差額記一筆異動，要選原因（進貨入庫、退貨入庫、盤損、損壞報廢、過期銷毀、內部領用、其他調整＋自訂原因）；超賣（負庫存）有提示 | `Tilli/ViewModel/InventoryPage/StockChangeEditor.swift`、`AddNewProductViewModel.swift` |
| 資料 | 一律從 `EventDataSource` 取（商品、類別、套餐、`inventoryChanges`）；每賣一件就會有一筆「銷售出庫」異動，作廢回補是「作廢回流」 | `Tilli/ViewModel/InventoryPage/InventoryViewModel.swift` |

## 3. 可能造成 lag 的地方（靜態分析，**尚未實測**）

依可能影響大小排列：

1. **展開的卡片一次畫出所有異動紀錄**：熱賣商品在時間範圍內可能有上千筆「銷售出庫」，全部用非 Lazy 的 `ForEach` 畫出。→ 使用者提的「異動紀錄點進下一頁」可以直接解決（下一頁用 `List`／`LazyVStack` 只畫看得到的）。
2. **清單不是 Lazy**：`SectionedScrollView` 一次建好所有卡片；捲動時 `GeometryReader` 追蹤位置可能讓整個清單重算。
3. **每次重畫都重算**：`sectionIDs`、`isSearchEmpty` 對每個類別呼叫 `getItemsForCategory`（篩選全部商品＋排序兩次）；畫每個區塊時又再呼叫一次；`bundleList`（`InventoryBundleSummary`）每個區塊重建；`showsDeviceNames` 每次把全部異動掃一遍；`filteredChanges(for:)` 每次重畫都重新篩選、排序。
4. **載入時 O(商品數 × 異動數)**：`applySnapshot()` 每個商品都 `filter` 一次整個場次的異動。應先依 `productId` 分組一次。

**lag 發生的時機（使用者 2026-12-07 回答）：上下捲動清單時、點開商品時。**

對照程式碼後的推測（仍待實測確認）：

- **上下捲動**：`SectionedScrollView` 每個區塊用 `GeometryReader` 回報位置，捲動時每一格畫面都會改 `@State state`（`scrollY` 每格都不同）→ `SectionedScrollView` 的 body 重跑 → 每個區塊的 `section(id)` 重跑 → 第 3 項的所有重算（`getItemsForCategory`、`bundleList`、`showsDeviceNames` 掃全部異動、展開中卡片的 `filteredChanges` 篩選＋排序）**每一格畫面都做一次**，而且因為不是 Lazy，所有卡片都在其中。另外 `EntityImageView` 在 body 裡做 `UIImage(data:)`，卡片 body 每重跑一次就重新解碼一次圖片（存檔時已用 `ImageProcessor` 縮過，但仍是每格畫面×每張卡片）。→ 這是捲動 lag 最可能的主因：問題不只是「不是 Lazy」，而是「捲動位置變動會讓整頁重算」。
- **點開商品**：`toggleExpanded` 改 `inventoryItems` → 整頁重畫（同上全部重算）＋展開的卡片一次畫出時間範圍內全部異動（第 1 項）。熱賣商品上千筆時最明顯。
- 收銀頁也用同一個 `SectionedScrollView`，**使用者確認收銀頁捲動不卡** → 主因是管理商品頁自己的重算（第 3 項：每次重畫都重算、圖片重複解碼、展開卡片的異動紀錄），容器本身先不動。

建議實作前先用大量假資料（`seedSampleData`，或寫一個產生上千筆交易的測試資料）量測，確認瓶頸再改。

## 4. UI/UX 方向（尚未討論，僅記下待畫的版面）

準備用 HTML 畫給使用者比較：

- **清單頁**：卡片只顯示商品名、價格、庫存徽章（低庫存、超賣），不再展開異動；點卡片進「商品庫存」頁。
- **商品庫存頁（新頁）**：現有庫存大字、＋／− 調整、異動紀錄清單（依時間新到舊，可依時間範圍篩選，Lazy 載入）。
- **＋／− 調整**：要決定的事
  - ＋／− 是每按一次就記一筆異動，還是累計後按「儲存」才記一筆（建議累計後儲存，避免一次調 10 件產生 10 筆）。
  - 原因怎麼選：＋ 預設「進貨入庫」、− 預設「盤損」？還是儲存時再選。
  - 保留「直接填實際數量」（盤點用）嗎？建議保留兩種：＋／− 調整、填實際數量。
  - 超賣（負庫存）時的顯示與限制沿用現有規則（`StockChangeEditor.isManualStockAllowed`：手動填的實際數量不能是負數）。

### 4a. 已決定／待決定（2026-12-07，草稿見 `docs/html/mockups/inventory-ux-mockups.html`）

已選：
- **A2 清單頁精簡列表**：只顯示圖、名稱、價格、庫存徽章，點進詳細頁；清單不再有 ⋮ 選單、不再有時間範圍選擇器。
- **B2 詳細頁異動紀錄**：銷售出庫依日合併成一行（點開看單筆），手動異動（進貨、盤損、作廢回流…）單獨列；時間範圍選擇器在詳細頁。
- **C1 調整庫存面板**：「增減數量（＋／−）」與「盤點實際數量」兩種模式切換；**兩種模式內容區高度要一樣**，切換時面板不跳動。累計後按儲存只記一筆；原因依正負帶預設（＋ 進貨入庫、− 盤損）可改；不能調成負數。增減數字下方不標「件」。原因選「其他」時下方出現輸入框，空白時不能儲存。**原因跟著正負（選 C1-a）**：7 個原因一直列出，方向不符的灰掉不能按（沿用 `InventoryChangeReason.availableReasons(for:)`：＋ 進貨入庫、退貨入庫、其他調整；− 盤損調整、損壞報廢、過期銷毀、內部領用、其他調整）；數量 0 時全部灰掉、不能儲存；盤點模式依「實際數量 − 現有庫存」的正負；正負切換時自動改選該方向第一個。

- **D 做搜尋**：現在的頁面其實沒有搜尋框（`InventoryViewModel.searchText` 與「找不到」空狀態都在，但畫面沒接上）。輸入時隱藏類別 chip 列、只顯示有結果的區塊；套餐可用名稱或內含商品搜到；沿用現有空狀態文字。
- **E**：編輯、下架／上架、刪除放詳細頁右上 ⋯ 選單（內容同現在卡片選單；賣過的商品沒有刪除；不是這台的場次沒有 ⋯）。**編輯表單拿掉「庫存」欄**，庫存只從「調整庫存」改；新增商品仍有初始庫存。
- **F1 匯出一律整個場次**（不再依時間範圍；`ReportWorkbooks.inventory` 的「期間入／出庫」變成全場次）。

待決定：
- **G2 套餐／組合詳細頁＋單向導覽**（2026-12-07 決定）：清單上套餐、組合也是「› 進詳細頁」；詳細頁顯示價格、能不能賣（警告）、成員／候選商品與各自庫存（組合另顯示任選幾個）；右上 ⋯：編輯套餐、下架／上架、刪除。點成員進該商品的庫存頁，在那裡調整；**套餐頁不放調整庫存面板**（庫存只有商品庫存頁一個入口）。**導覽只單向「清單 → 套餐 → 商品」，商品頁不連回套餐**，最深固定三層＋調整面板。

## 5. 必須遵守的既有規則（實作時）

- 不是這台的場次（`event.isOwnedByThisDevice == false`）不能改庫存、不能新增或編輯商品。
- 庫存由異動流水帳推導；寫入異動與重算庫存只經既有的寫入元件（`CONVENTIONS.md`「共用計算元件」：`InventoryLedger`、`LedgerWriter` 等），不另寫一份。
- 場次工作區的資料一律經 `EventDataSource`；頁面間同步用 `onAppear`＋重新載入。
- 使用者可見文字走 `Localizable.xcstrings`（上方中文註解）；UI 依 `DESIGN.md`（圓角只用 12／16 等）。
- 使用者偏好：少提示、少例外，寧可多限制。修改前先討論、等同意。
- 新增或改名畫面要同步更新 `docs/architecture/pages.md`。

## 6. 相關背景

- 重構（`refactor/FolderStructure`）與 §4b 追加修正全部完成，使用者手動測試通過（2026-12-07，最後 commit `1a54559`，含第二輪審查修正）。已知、暫不修：進已結束場次的查看分析約半秒後閃一下（`REFACTOR_PLAN.md` §4b 第 15 項）。
- `feature/ReportsAndExport` 停在 `55b5c2b`，`refactor/FolderStructure` 接在它後面；併回由使用者決定（Claude 不 push、不 merge）。

## 接續時從這裡開始

1. ~~問使用者 lag 發生的時機~~（已回答：捲動、點開商品，見第 3 節）。收銀頁不卡（已回答）。
2. 用 HTML 畫第 4 節的版面（已畫：`docs/html/mockups/inventory-ux-mockups.html`，等使用者選）（清單頁、商品庫存頁、＋／− 調整的兩三種做法），請使用者選。
3. 同時用大量資料實測，確認第 3 節哪一項是主要瓶頸。
4. 決定後寫設計文件（`docs/superpowers/specs/`），再寫實作計畫。
