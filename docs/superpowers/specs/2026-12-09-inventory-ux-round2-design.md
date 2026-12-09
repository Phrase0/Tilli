# 管理商品頁第二輪試用調整：設計文件

- 日期：2026-12-09
- 分支：`feature/InventoryUX`（接在 b57fb45 之後）
- 前一份：`2026-12-07-inventory-ux-design.md`（本文件只寫這一輪改的地方，其餘規則照前一份）
- 草稿圖：`docs/plans/inventory-ux-delta-input.html`（增減數量輸入，三個方案，選 A）

## 1. 這一輪要解決的問題

1. 共用中的場次有幾種改動會讓兩台算出不同金額，卻不會提醒重新傳給對方（盤點見 §2.1）。
2. 商品詳細頁的異動紀錄套用報表的時間範圍，場次期間以外的異動（開賣前進貨、結束後盤點）會被藏起來。
3. 異動紀錄只有「銷售出庫」合成一列，其他原因逐筆列出，紀錄一多就很長。
4. 調整庫存的「增減數量」只能按 ＋／−，一次 1 件。

## 2. 改價提醒補齊

### 2.1 盤點（2026-12-09）

共用中 = 匯出或匯入過、還沒結束（`SharedEventRegistry.isShared`）。組合在結帳時自動套用（`ComboApplier`），所以組合的品項、件數也會改變收款金額。

| 改動 | 改之前 | 改之後 |
|---|---|---|
| 改商品單價 | 提醒 | 提醒 |
| 改套餐／組合價格 | 提醒 | 提醒 |
| 新增、修改、刪除折扣 | 提醒 | 提醒 |
| 刪套餐／組合 | 提醒 | 提醒 |
| 刪商品，連帶刪掉套餐／組合 | 提醒 | 提醒 |
| 刪商品，組合少了品項（組合還在） | 不提醒 | **提醒** |
| 場次設定刪類別，連帶刪掉套餐／組合，或組合少了品項 | 不提醒 | **提醒** |
| 改既有套餐／組合的品項或組合件數（價格沒動） | 不提醒 | **提醒** |
| 新增組合 | 不提醒 | **提醒** |
| 新增套餐、新增商品、刪商品（沒影響套餐／組合） | 不提醒 | 不提醒（兩台能賣的東西不同，不是改價） |
| 商品、套餐、類別下架／上架 | 不提醒 | 不提醒（同上） |
| 改名、改圖、排序、調庫存 | 不提醒 | 不提醒 |

使用者 2026-12-09 決定：「會改收款金額的都補」；下架、新增、單純刪商品不提醒，提醒文字不改。

### 2.2 規則（`RepriceReminder`，唯一實作）

- **套餐／組合表單**：`isNeeded(original:saved:eventIsShared:)` 改成以下任一成立且共用中就提醒：
  - 編輯既有，價格不同；
  - 編輯既有，品項不同（`productIds` 當集合比，不看順序）；
  - 編輯既有，組合件數不同；
  - 新增組合（`original == nil` 且 `saved.kind == .chooseAny`）。新增套餐不算。
- **刪除的影響**：新增 `isNeeded(afterDeleting impact: BundleDeletionImpact, eventIsShared:)`：影響不是空的（刪掉套餐、刪掉組合、組合少了品項，任一）且共用中。共用中照舊用 `@autoclosure`，影響是空的就不讀。
- 刪套餐／組合本身照舊用 `isNeededAfterDeletingBundle`。

### 2.3 接線

- **商品詳細頁刪商品**：`didDeleteBundles` 改名 `didAffectBundles`，條件改成 `!impact.isEmpty`（原本只看一併刪除的）。View 的回呼 `onBundlesDeleted` 改名 `onBundlesAffected`，清單照舊呼叫 `InventoryViewModel.noteBundleDeleted()`（改名 `noteBundlesAffected()`，判斷共用中後顯示）。
- **場次設定刪類別**：`AddEventViewModel` 記下打開表單時的類別 id。`save()` 時，被刪掉的類別 = 原本有、現在不在 `categoryEditor.categories` 的（停用的類別還在清單裡，不算）。用這些類別底下的商品從 Repository 讀最新的商品與套餐算一次 `BundleDeletionImpact`。`showsRepriceReminder` = 折扣有改 **或** 刪除的影響需要提醒（兩者都只在共用中）。顯示時機不變（表單關閉後由場次列表顯示）。
- **套餐表單**：呼叫端不變，規則改在 `RepriceReminder`。

## 3. 異動紀錄

### 3.1 不分時間範圍

- 商品詳細頁拿掉時間範圍選擇器（含下方「統計範圍」那一行），列出這個商品的**全部**異動，新的在上面。
- 沒有任何異動時顯示「尚無異動紀錄」（`inventoryChangeNoRecord` 改字：No change records yet）。
- `ReportTimeRange`／`ReportTimeRangeSelector` 不動（報表照用）。

### 3.2 每個原因都收合

- 依日分組（天新到舊）。同一天、同一個原因合成一列：原因、變化量合計、「共 N 筆」、時間（一筆顯示那一筆的時間，多筆顯示「最早–最晚」）、展開箭頭。
- **一筆也收合**（使用者 2026-12-09 決定，畫面一致）。
- 點一下展開單筆：變化量、「其他調整」的自訂原因、來自〈套餐〉、裝置名稱（兩台以上才顯示）、時間；新到舊。
- 同一天的列依各自最後一筆的時間新到舊排序。
- 「其他調整」不管自訂原因寫什麼都合在同一列，自訂原因在展開後的每一筆顯示。
- 展開狀態以「天＋原因」記，離開頁面不保留。

## 4. 增減數量直接打數字（方案 A）

畫面位置不變（見草稿圖方案 A）。

- 中間的數字（+5／−5）點下去跳數字鍵盤。打開時整個數字被選取，直接打就取代。
- 打的數字是**件數**，最多 9 位數；正負保留目前的方向。數字 0 也記得方向（例如先按 ± 再打 5 → −5）。
- 鍵盤上方：左邊「±」切換正負，右邊「完成」收鍵盤。「±」只在增減數量的數字被編輯時出現；超賣商品（現有庫存是負數）灰掉，因為不能再減。
- ＋／− 按鈕照舊：變化量 ±1；− 按到調整後會變負數就不能按（不變）。
- 打的數量讓調整後變負數：**不自動改數字**，不能存，提示行顯示紅字「最多只能減 N 件」（N = 現有庫存）。超賣商品的提示行照舊顯示超賣提示（超賣時不能切成負的，兩個提示不會同時出現）。
- 調整後超過 999,999,999：不能存（不另外提示）。
- 原因跟著正負自動切換，跟現在一樣。

## 5. 影響的檔案

| 檔案 | 改什麼 |
|---|---|
| `Service/Bundle/RepriceReminder.swift` | 套餐規則加品項、件數、新增組合；新增刪除影響的規則 |
| `ViewModel/InventoryPage/InventoryProductDetailViewModel.swift` | `didAffectBundles`；拿掉時間範圍；收合狀態改成天＋原因 |
| `View/InventoryPage/InventoryProductDetailView.swift` | 拿掉選擇器；每個原因一列收合；`onBundlesAffected` |
| `ViewModel/InventoryPage/InventoryChangeHistory.swift` | 不吃時間區間；每天每個原因一組 |
| `ViewModel/InventoryPage/InventoryViewModel.swift`、`View/EventsPage/EventWorkspaceView.swift` | `noteBundlesAffected` 改名接線 |
| `ViewModel/EventsPage/AddEventViewModel.swift` | 刪類別的影響併進改價提醒 |
| `ViewModel/InventoryPage/StockAdjustmentEditor.swift` | 件數輸入、正負切換、超過上限不能存 |
| `ViewModel/InventoryPage/StockAdjustmentViewModel.swift` | 提示行文字（超賣／最多只能減） |
| `View/InventoryPage/StockAdjustmentView.swift` | 數字改成可輸入欄位；鍵盤上方 ± |
| `Localizable.xcstrings` | 新增 `stockAdjustMaxDecrease`、`stockAdjustToggleSign`；`inventoryHistorySalesCount` 改名 `inventoryHistoryCount`；`inventoryChangeNoRecord` 改字 |
| 文件 | `pages.md`、循序圖 09、`oversold-stock.html`（調整面板段落）、`FEATURE_PLAN_V2.md` 差異表與版本紀錄、`CONVENTIONS.md` 的 `RepriceReminder` 一列 |
