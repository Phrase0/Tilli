# 管理商品（庫存）頁：效能與 UI/UX 討論紀錄

> 狀態：**討論中，尚未設計、尚未實作**（2026-12-07 開始）。分支 `feature/InventoryUX`（從 `refactor/FolderStructure` 開）。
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

尚待確認：**lag 發生在什麼時候**（進頁面、上下捲動、點開商品、改完庫存回來）。已問使用者，還沒回答；答案決定先修哪一塊。建議實作前先用大量假資料（`seedSampleData`，或寫一個產生上千筆交易的測試資料）量測，確認瓶頸再改。

## 4. UI/UX 方向（尚未討論，僅記下待畫的版面）

準備用 HTML 畫給使用者比較：

- **清單頁**：卡片只顯示商品名、價格、庫存徽章（低庫存、超賣），不再展開異動；點卡片進「商品庫存」頁。
- **商品庫存頁（新頁）**：現有庫存大字、＋／− 調整、異動紀錄清單（依時間新到舊，可依時間範圍篩選，Lazy 載入）。
- **＋／− 調整**：要決定的事
  - ＋／− 是每按一次就記一筆異動，還是累計後按「儲存」才記一筆（建議累計後儲存，避免一次調 10 件產生 10 筆）。
  - 原因怎麼選：＋ 預設「進貨入庫」、− 預設「盤損」？還是儲存時再選。
  - 保留「直接填實際數量」（盤點用）嗎？建議保留兩種：＋／− 調整、填實際數量。
  - 超賣（負庫存）時的顯示與限制沿用現有規則（`StockChangeEditor.isManualStockAllowed`：手動填的實際數量不能是負數）。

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

1. 問使用者 lag 發生的時機（若還沒回答）。
2. 用 HTML 畫第 4 節的版面（清單頁、商品庫存頁、＋／− 調整的兩三種做法），請使用者選。
3. 同時用大量資料實測，確認第 3 節哪一項是主要瓶頸。
4. 決定後寫設計文件（`docs/superpowers/specs/`），再寫實作計畫。
