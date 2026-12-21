# 管理商品頁第二輪試用調整：設計文件

- 日期：2026-12-09
- 分支：`feature/InventoryUX`（接在 b57fb45 之後）
- 前一份：`2026-12-07-inventory-ux-design.md`（本文件只寫這一輪改的地方，其餘規則照前一份）
- 草稿圖：`docs/html/mockups/inventory-ux-delta-input.html`（增減數量輸入，三個方案，選 A）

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
- 點一下展開單筆：變化量、來自〈套餐〉、裝置名稱（兩台以上才顯示）、時間；新到舊。
- 同一天的列依各自最後一筆的時間新到舊排序。
- 展開狀態以「天＋原因」記，離開頁面不保留。

## 4. 增減數量直接打數字（方案 A）

> 2026-12-09 同日改為常駐自製數字鍵盤，輸入方式以 §6.1 為準；本節的「增減數量不能超過現有庫存」「超過 9 位數不能存」「打的數字不自動改」等規則照舊。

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

## 6. 第三輪（2026-12-09，使用者看完草稿後決定）

草稿：`docs/html/mockups/inventory-ux-keypad.html`（第二版）。

### 6.1 調整庫存改用常駐數字鍵盤

- 共用現金收銀的自製數字鍵盤：`NumericKeypad` 從 `View/POSPage/CashPaymentView.swift` 搬到 `View/Components/NumericKeypad.swift`。最下面一排左邊那格依用途：小數點（現金收銀、有小數的幣別，同現在）、「±」（增減數量）、沒有時「0」佔兩格（盤點實際數量、現金收銀整數幣別，同現在）。現金收銀畫面不變。
- 由上而下：商品與現有庫存 → 模式切換 → 輸入欄位 → 預覽與提示行 → 原因（一排 4 個，共 6 個）→ **數字鍵盤（一直顯示）** → **儲存（釘在最底下）**。上面的內容放不下時（小螢幕）可以捲動，鍵盤與儲存固定。
- 不用系統數字鍵盤：沒有「完成」、沒有鍵盤上方的工具列、輸入欄位只是顯示文字。
- **輸入欄位**：兩種模式同一個位置、同一個樣子，游標（閃爍的直線）一直在數字後面。
  - 增減數量：左邊「增加」或「減少」（按鍵盤的 ± 切換），右邊件數（不帶正負號，空的時候是 0）＋「件」。
  - 盤點實際數量：左邊「實際剩下」，右邊數字＋「件」；空白時顯示灰色 0（超賣的商品一開始是空白）。
- **−／＋ 按鈕拿掉**。
- **按鍵規則**：
  - 切到一個模式後（含剛打開），第一個數字鍵**取代**原本的數字（盤點預填 42，直接打 38 就是 38），之後接在後面。
  - 數字前面的 0 不留（增減是 0 時打 5 就是 5）；最多 9 位，再按沒反應。
  - ⌫ 刪最後一位，也結束「取代」。增減刪光是 0；盤點刪光是空白。
  - ± 只在增減數量出現；超賣的商品灰掉（不能減）。
- **預覽**「42 → 47 件（+5）」（不寫「差」，2026-12-09 使用者決定），兩種模式都顯示括號裡的變化量（增減欄位不再帶正負號，由預覽看方向）；變化量是 0 時不顯示括號。
- **拿掉「其他調整」**（使用者 2026-12-09，寧可限制也不要讓系統鍵盤彈出，並要求資料模型也乾淨）：原因剩六個（進貨入庫、退貨入庫、盤損調整、損壞報廢、過期銷毀、內部領用），頁面沒有輸入框，整頁沒有系統鍵盤。同時移除 `InventoryChangeReason.adjustment`、`InventoryChangeModel.customReason`／`displayReasonName`、`CDInventoryChangeEntity.customReason`（`ARCHITECTURE.md` §4 對應列）、`inventoryReasonAdjustment` 字串與範例資料裡的其他調整。尚未上架，不做遷移（刪 App 重裝）；備份檔因為直接編碼 `InventoryChangeModel`，格式跟著少一個欄位。資料庫存了不認得的原因時依方向顯示：增加＝進貨入庫、減少＝盤損調整。
- 能不能存、提示行的規則同 §4。

### 6.2 異動紀錄合併列不寫時間

同一天同一個原因的合併列只顯示：原因、變化量合計、「共 N 筆」、展開箭頭。展開後的單筆照舊有時間。

### 6.3 改價提醒的文字

「這個場次已和其他手機共用，對方手機上還是舊價格。要現在重新傳給對方嗎？」→「……對方手機上還是**舊資訊**。……」（英文 old prices → old information）。因為提醒範圍已包含品項、件數、刪除，不只價格。

### 6.4 超賣說明頁的示範

`docs/html/features/oversold-stock.html` 的可操作示範改成新的調整庫存頁：常駐數字鍵盤、增加／減少與 ±、第一個按鍵取代、提示行。

### 6.5 影響的檔案

| 檔案 | 改什麼 |
|---|---|
| `View/Components/NumericKeypad.swift`（新） | 從現金收銀搬來；左下角三種：小數點、±、沒有（0 佔兩格） |
| `View/POSPage/CashPaymentView.swift` | 改用共用的 `NumericKeypad` |
| `ViewModel/InventoryPage/StockAdjustmentEditor.swift` | 拿掉 `increment`／`decrement`；新增 `appendDigit`、`deleteLastDigit`、第一個按鍵取代 |
| `ViewModel/InventoryPage/StockAdjustmentViewModel.swift` | 欄位文字（增加／減少、件數）；預覽兩種模式都帶變化量 |
| `View/InventoryPage/StockAdjustmentView.swift` | 版面改寫（常駐鍵盤、儲存在最底下、沒有工具列） |
| `View/InventoryPage/InventoryProductDetailView.swift`、`InventoryProductDetailViewModel.swift` | 合併列拿掉時間 |
| `Localizable.xcstrings` | `repriceReminderMessage` 改字；新增「增加」「減少」欄位標籤；拿掉不再用的 `stockAdjustToggleSign`、`stockAdjustIncrease`／`stockAdjustDecrease`（若沒有別處用） |
| 文件 | `pages.md`（調整庫存頁、商品詳細頁、新元件）、`folders.md`（若需要）、循序圖 09、`oversold-stock.html`（規則＋示範）、`CONVENTIONS.md`（共用元件表加 `NumericKeypad`）、`FEATURE_PLAN_V2.md` |

## 7. 手動測試腳本（`feature/InventoryUX` 全部，含 2026-12-07 改版、12-08 與本輪）

準備：刪 App 重裝（Debug 版啟動時會自動載入範例資料，`TilliApp.seedSampleData`；或自己建一個場次：兩個類別、6 個以上商品、一個套餐、一個任選組合）。共用相關的項目需要兩台手機（或匯出再匯入同一台的另一個場次）。結果記在 `FEATURE_PLAN_V2.md` §3「穿插 — 管理商品頁改版」的手動測試紀錄。

### 7.1 清單與效能（12-07）

| # | 步驟 | 預期 |
|---|---|---|
| U1 | 大量資料（200 個以上商品）捲動管理商品清單、點開商品再返回 | 捲動不卡，點開立即顯示 |
| U2 | 搜尋框打商品名稱、套餐名稱 | 只列符合的；搜尋中 chip 列隱藏；沒結果顯示「查無結果」 |
| U3 | 點商品列、套餐列、組合列 | 分別進商品詳細頁、套餐詳細頁 |

### 7.2 商品詳細頁

| # | 步驟 | 預期 |
|---|---|---|
| U4 | 看庫存正常、庫存不足、超賣、已下架的商品 | 正常不標；不足／超賣紅色警告；已下架標「已下架」 |
| U5 | 前一天（場次開始前）或場次結束後調整庫存，看異動紀錄 | 一樣列出（不分時間範圍） |
| U6 | 同一天做兩次進貨、一次報廢、賣三次 | 每個原因一列：「進貨入庫 +N 共 2 筆」等，**不顯示時間**；只有一筆的報廢也是一列 |
| U7 | 點合併列 | 展開單筆（變化量、時間；套餐賣出顯示來自〈套餐〉）；再點收起 |
| U8 | 從清單進的商品頁按 ⋯ | 編輯、下架／上架、刪除（沒賣過才有） |
| U9 | 從套餐詳細頁點品項進商品頁 | 沒有 ⋯；可以調整庫存 |
| U10 | 別台的場次（匯入的）打開商品頁 | 沒有 ⋯、沒有調整庫存 |

### 7.3 調整庫存頁

| # | 步驟 | 預期 |
|---|---|---|
| U11 | 打開調整庫存 | 直接整頁；頁首商品與現有庫存；下方數字鍵盤一直顯示，儲存在最底下；沒有 −／＋ 按鈕 |
| U12 | 增減數量：打 1、2、0 | 欄位「增加　120| 件」；預覽「42 → 162 件（+120）」；原因預設進貨入庫 |
| U13 | 按 ± | 欄位變「減少　120 件」，原因換成盤損調整；變化量超過庫存時紅字「最多只能減 42 件」、儲存是灰的 |
| U14 | ⌫ 刪到剩 5 | 「減少　5 件」，可以存；存檔後庫存 37、異動多一筆 −5 |
| U15 | 切到盤點實際數量 | 欄位「實際剩下　42| 件」在同一位置；鍵盤的 0 佔兩格、沒有 ± |
| U16 | 直接打 3、8 | 變成 38（不是 4238）；預覽「42 → 38 件（−4）」 |
| U17 | 切回增減數量再打 7 | 取代成 7 |
| U18 | 看原因區 | 六個原因（沒有「其他調整」），一排 4 個；整頁任何地方都不會跳出系統鍵盤 |
| U19 | 超賣商品（−3）打開 | 頁首紅字 −3；± 灰掉；紅字提示超賣；盤點欄位空白；打 0 可存 |
| U20 | 打超過 9 位數 | 第 10 位按了沒反應 |
| U21 | iPhone SE 尺寸 | 鍵盤與儲存固定在下方，上面可以捲到原因 |
| U22 | 現金收銀付款頁 | 鍵盤樣子、按鍵行為跟以前一樣（小數幣別有小數點） |

### 7.4 套餐詳細頁

| # | 步驟 | 預期 |
|---|---|---|
| U23 | 看可以賣、已下架、有警告的套餐 | 可以賣不標；已下架標「已下架」；警告紅字 |
| U24 | 套餐、組合的成員標題 | 都叫「品項」；⋯ 沒有外圈 |

### 7.5 改價提醒（場次共用中：匯出或匯入過、還沒結束）

| # | 步驟 | 預期 |
|---|---|---|
| U25 | 改商品單價 | 存檔回到上一頁跳「要重新傳給對方嗎？」，文字是「對方手機上還是舊資訊」 |
| U26 | 改組合的品項（價格不動）／改任選件數 | 跳提醒 |
| U27 | 只把套餐品項換順序 | 不跳 |
| U28 | 新增組合；新增套餐 | 組合跳、套餐不跳 |
| U29 | 刪一個在套餐裡的商品 | 回到清單跳 |
| U30 | 刪一個只在組合裡、組合還夠件數的商品 | 回到清單跳 |
| U31 | 刪一個不在任何套餐／組合裡的商品 | 不跳 |
| U32 | 場次設定刪一個類別（底下商品在組合裡），存檔 | 回到場次列表跳 |
| U33 | 場次設定只停用那個類別，存檔 | 不跳 |
| U34 | 下架／上架商品或套餐 | 不跳 |
| U35 | 沒共用過的場次做 U25–U32 | 都不跳 |
