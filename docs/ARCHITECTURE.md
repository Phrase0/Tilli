# Tilli 資料架構總表

> 建立日期：2026-09-12
> **本文件是資料結構的唯一真相來源（single source of truth）。**
>
> 所有 CoreData 欄位都必須在 §4 的分類表上有一列。
> §6 的驗證腳本會檢查這件事 —— **新增欄位卻忘記分類，腳本就會失敗。**
> 這是「不會漏掉任何東西」的機制：靠結構保證，不靠記憶。

---

## 目錄

1. [文件導覽](#1-文件導覽)
2. [掃描基準](#2-掃描基準)
3. [六種欄位分類](#3-六種欄位分類)
4. [完整欄位分類表](#4-完整欄位分類表)
5. [內嵌模型分類表](#5-內嵌模型分類表)
6. [驗證腳本](#6-驗證腳本)
7. [執行總覽](#7-執行總覽)
8. [第一步：刪除同步層](#8-第一步刪除同步層)

---

## 1. 文件導覽

| 文件 | 用途 | 何時看 |
|------|------|--------|
| **`ARCHITECTURE.md`**（本文件） | **資料結構的唯一真相**：每個欄位是什麼、同步時怎麼處理 | **任何時候要動資料結構** |
| `CONVENTIONS.md` | **程式碼慣例的唯一真相**：資料夾結構、MVVM 規則、共用計算元件、命名、檔案標頭、多語言、測試 | 新增檔案、決定東西放哪 |
| `plans/REFACTOR_PLAN.md` | 重構計畫（七批）與執行進度、實作與計畫的差異 | 查某個結構為什麼這樣改 |
| `plans/FEATURE_PLAN_V2.md`／`plans/FEATURE_PLAN_V1.md` | 功能規劃與差異表（V1 已完成：24 項查核、共用元件、折扣／組合套餐、測試） | 寫功能時 |
| `plans/SYNC_ARCHITECTURE_V2.md` | 同步階段的細節：Outbox、Pull-by-cursor、Device Handoff、訂閱（暫緩，合併規則沿用於備份匯入） | 重建同步時 |
| `architecture/`、`features/` | 架構地圖（頁面、資料夾、循序圖）；功能說明頁（備份、超賣庫存） | 看畫面與流程怎麼接 |
| `DESIGN.md`（根目錄） | UI 視覺規範 | 做畫面時 |
| `docs/archive/` | 已被取代的舊規劃（SYNC_IMPLEMENTATION_PLAN、PRO_SYNC_BUGS、DISCOUNT_REFACTOR_PLAN、NAVIGATION_RESTRUCTURE_PLAN、RESTRUCTURE_PLAN、CLOUD_FUNCTIONS） | 不要看 |

**規則：**
- **資料結構**（欄位怎麼分類、同步時怎麼處理）→ 以本文件為準
- **程式碼位置與慣例**（放哪個資料夾、怎麼命名、MVVM 分界）→ 以 `CONVENTIONS.md` 為準
- 其餘文件與這兩份衝突時，以這兩份為準

---

## 2. 掃描基準

> 2026-12-05 重新計算（重構第 7 批）。修改資料結構後請更新這一節。

```
程式碼      210 個 Swift 檔（Tilli/）、25,916 行
CoreData    9 個 entity、87 個屬性、0 個關聯（2026-12-04 拿掉所有關聯，entity 之間只用 id 欄位參照；同日新增 CDBundleEntity、刪除 CDEventEntity.bundlesData；2026-12-07 刪除 CDEventEntity.purgedAt、新增 CDPurgedEventEntity；2026-12-16 刪除 CDUserProfileEntity）
內嵌模型    3 個（SummaryItemModel、DiscountModel、AppliedDiscount，以 JSON 存在 Binary 欄位內，見 §5）
```

> 歷史數字：2026-09-12 刪除同步層前 114 檔／21,468 行／8 entity／87 屬性，刪除後 94 檔／17,341 行。

**Domain model 與 CoreData 欄位完全對得上，沒有結構落差。**

---

## 3. 六種欄位分類

| 代號 | 名稱 | 定義 | 會變嗎 | 同步策略 |
|------|------|------|--------|----------|
| **L** | 即時值 (Live) | 反映當前狀態，使用者可編輯 | ✅ | 備份合併時整份跟著擁有者（spec §9.2） |
| **S** | **快照 (Snapshot)** | 寫入當下凍結，**永遠不再更新** | ❌ | 上傳，但值永不改變 |
| **R** | 參照 (Reference) | id，或建立時決定後不變 | ❌ | 上傳，不變 |
| **D** | 推導 (Derived) | 從其他資料算出來 | — | **不上傳**，本機重算 |
| **X** | 純本機 (Local-only) | 只在這台裝置有意義 | — | **不上傳** |
| **M** | 同步後設 (Meta) | 同步機制自己用的 | — | 視欄位，見下 |

### 3.1 決定 L 還是 S 的唯一準則

> **這筆資料是「文件」還是「流水帳」？**
>
> - **文件** = 描述「現在的狀態」（場次、類別、商品、收款方式、使用者資料）→ 欄位是 **L**
> - **流水帳** = 記錄「當時發生了什麼」（交易、庫存異動）→ **整筆都是 S**
>
> 流水帳沒有「現在的狀態」可言，它就是歷史本身。所以**流水帳的任何欄位都不該被更新** ——
> 包含那些看起來像是「複製過來」的欄位（`eventTitle`、商品名、單價、類別名）。

這條準則決定了兩個 bug 的修法（兩者都已修好，留作判斷範例）：

| 當時 | 問題 | 依準則的正解（已完成） |
|------|------|-------------|
| `EventRepository` 改場次名時更新所有交易的 `eventTitle` | 流水帳被更新了，而且沒設 `syncStatus` → 本機與雲端不一致 | **刪掉這個更新**。`eventTitle` 是 S |
| `EventRepository` 改類別名時更新所有商品的 `categoryName` | 文件存了別人的快照 → 更新風暴 | **刪掉這個欄位**。文件不存快照，顯示時用 `categoryId` 現查 |

### 3.2 M 類的細分

| 欄位 | 上傳嗎 | 說明 |
|------|--------|------|
| `deletedAt` | ✅ | tombstone |
| `ownerDeviceId`、`ownerDeviceName`、`ownerSince` | ✅ | 擁有者（Event、QRCode）；決定合併時採用哪一邊的設定 |

`updatedAt` 已全部移除（2026-11-25）：改成擁有者制後沒有地方讀。之後要做雲端同步時重新設計。

---

## 4. 完整欄位分類表

> ⚠️ **CoreData 的每一個屬性都必須在這裡有一列。** 由 §6 的腳本驗證。
>
> **沒有 CoreData relationship**（2026-12-04 重構第 1 批拿掉）。entity 之間只用 id 欄位參照（分類 R、說明寫「參照」），
> 這些欄位都設 fetch index；查場次底下的類別、商品一律經 `NSManagedObjectContext.fetchCategories(forEventId:)`、
> `fetchProductEntities(forEventId:)`／`(forCategoryId:)`（`Data/CoreData/EventScopedFetch.swift`）。
> 每個寫入路徑（Repository、`LedgerWriter`、`EventDuplicator`、`BackupImporter`、`SampleDataSeeder`）都要寫好參照欄位；
> 匯入時參照指到檔案與這台都沒有的場次／類別，整份不寫。
>
> `狀態` 欄：`現有` = 已存在　`新增` = 計畫加入　`刪除` = 計畫移除

### CDEventEntity

> 資料類型：**文件**

| 欄位 | 分類 | 狀態 | 說明 |
|------|------|------|------|
| `id` | R | 現有 | 主鍵 |
| `title` | L | 現有 | 場次名稱。⚠️ 改名時**不可**回頭更新交易的 `eventTitle` |
| `startDate` | L | 現有 | |
| `endDate` | L | 現有 | nil = 無限期 |
| `dateType` | L | 現有 | single / multi / permanent。multi 與 permanent 規劃為 Pro 功能，目前程式沒有限制 |
| `currency` | L | 現有 | |
| `discountsData` | L | 現有 | `[DiscountModel]` 的 JSON。見 §5 |
| `createdAt` | R | 現有 | |
| `deletedAt` | M | 現有 | 軟刪除時間，nil = 未刪除。未滿 30 天列在「最近刪除」可復原；滿 30 天（或手動永久刪除）場次與底下所有資料硬刪除，只留 `CDPurgedEventEntity` 一筆紀錄（2026-12-07） |
| `ownerDeviceId` | M | 現有 | 擁有者（建立它的那台）的裝置 ID（2026-11-25，spec §9.2）。nil = 沒有擁有者資料，視為這台（只有測試資料）。管理權固定，不會被檔案改掉（2026-11-26） |
| `ownerDeviceName` | M | 現有 | 擁有者的收銀裝置名稱，顯示「來自 …」；匯出時這台擁有的更新成目前名稱 |
| `ownerSince` | M | 現有 | 成為擁有者的時間（建立時）；不拿來比先後（2026-11-26） |

### CDCategoryEntity

> 資料類型：**文件**

| 欄位 | 分類 | 狀態 | 說明 |
|------|------|------|------|
| `id` | R | 現有 | |
| `name` | L | 現有 | ⚠️ 改名只改這一列。商品透過 `categoryId` 現查名稱，沒有副本要同步（`Product.categoryName` 已於第 1 批刪除） |
| `isDisabled` | L | 現有 | 停用。**語意純化：只代表「停用」，不再兼任偽刪除** |
| `sortOrder` | L | 現有 | |
| `eventId` | R | 現有 | 參照 → `CDEventEntity.id`（必填、有 index）。所屬場次；場次軟刪除、復原、匯入都用它找類別 |
| `deletedAt` | M | 現有 | 軟刪除時間，nil = 未刪除。單獨刪除的維持刪除標記；場次永久刪除（手動或滿 30 天）時跟著場次硬刪除 |
| `deletedWithEvent` | M | 現有 | 是否因場次刪除而一併刪除（還原場次時依此連帶還原） |

### CDProductEntity

> 資料類型：**文件**

| 欄位 | 分類 | 狀態 | 說明 |
|------|------|------|------|
| `id` | R | 現有 | |
| `name` | L | 現有 | 有交易後不可編輯（UI 限制） |
| `price` | L | 現有 | 有交易後仍可改（交易存快照單價） |
| `isDisabled` | L | 現有 | 下架。**語意純化：不再兼任偽刪除** |
| `sortOrder` | L | 現有 | |
| `categoryId` | R | 現有 | 參照 → `CDCategoryEntity.id`（有 index）。有交易後不可編輯（UI 限制） |
| `eventId` | R | 現有 | 參照 → `CDEventEntity.id`（有 index）。場次軟刪除、復原用它找商品 |
| `stock` | **D** | 現有→降級 | ⚠️ **改為推導值**：`Σ InventoryChange.change`。**停止上傳** |
| `imageData` | **X** | 現有 | 本機圖（Allows External Storage） |
| `createdAt` | R | 現有 | |
| `deletedAt` | M | 現有 | 軟刪除時間，nil = 未刪除。單獨刪除的維持刪除標記；場次永久刪除（手動或滿 30 天）時跟著場次硬刪除 |
| `deletedWithEvent` | M | 現有 | 是否因場次刪除而一併刪除（還原場次時依此連帶還原） |

### CDBundleEntity

> 資料類型：**文件**（套餐／組合，軟刪除規則同商品）。2026-12-04 重構第 2 批 Task 2.1 新增，Task 2.2 取代 `CDEventEntity.bundlesData`（已刪除）與 `BundleImageStore` 照片檔（已刪除）。
> 讀寫經 `BundleRepository`（場次工作區經 `EventDataSource.bundles`）；軟刪除的連帶處理在 `SoftDeleteOps`（刪商品／類別、刪除與復原場次）。對應見 `CDBundleEntity+Mapping.swift`（`BundleModel.mode` ↔ `kind` + `requiredCount`）。

| 欄位 | 分類 | 狀態 | 說明 |
|------|------|------|------|
| `id` | R | 現有 | |
| `eventId` | R | 現有 | 參照 → `CDEventEntity.id`（必填、有 index）。所屬場次 |
| `name` | L | 現有 | |
| `price` | L | 現有 | 套餐價／組合價（Decimal） |
| `kind` | L | 現有 | `BundleKind.rawValue`：`fixed`（套餐）／`chooseAny`（組合） |
| `requiredCount` | L | 現有 | 組合任選的 N；fixed 存 0（fixed 的成員數由 `productIds` 推得） |
| `productIdsData` | L | 現有 | `[UUID]` 的 JSON（`JSONFieldCodec`）：套餐成員或組合候選。fixed 可重複（同一商品拿兩個） |
| `isDisabled` | L | 現有 | 停用 |
| `sortOrder` | L | 現有 | 同一 kind 內的顯示順序（排序畫面寫入）。只影響顯示，組合的自動套用順序由 `ComboApplier` 決定 |
| `imageData` | **X** | 現有 | 套餐照片（Allows External Storage，縮圖規格同商品照片）。單獨刪除（含刪商品／類別連帶刪除）時立刻清掉；跟著場次刪除的保留，場次永久刪除（手動或滿 30 天）時套餐整筆硬刪除。已刪除的套餐 `update(from:)` 不寫照片 |
| `imageUpdatedAt` | L | 現有 | 照片最後更換時間 |
| `createdAt` | R | 現有 | `sortOrder` 相同時依此排序 |
| `deletedAt` | M | 現有 | 軟刪除時間，nil = 未刪除 |
| `deletedWithEvent` | M | 現有 | 是否因場次刪除而一併刪除（還原場次時依此連帶還原） |

### CDTransactionEntity

> 資料類型：**流水帳** —— 除了 id 與參照，**全部是 S，永不更新**

| 欄位 | 分類 | 狀態 | 說明 |
|------|------|------|------|
| `id` | R | 現有 | |
| `eventId` | R | 現有 | 參照 → `CDEventEntity.id`（有 index）。場次刪除（未滿 30 天）時交易照樣保留；永久刪除時跟著硬刪除 |
| `eventTitle` | **S** | 現有 | ⚠️ **快照，永不更新**（改場次名不回頭更新交易） |
| `currency` | S | 現有 | |
| `itemsData` | S | 現有 | `[SummaryItemModel]` 的 JSON，整包都是 S。見 §5 |
| `totalAmount` | S | 現有 | 折扣後的實收金額 |
| `paymentMethod` | S | 現有 | cash / ePayment |
| `timestamp` | S | 現有 | 記錄建立時間 |
| `occurredAt` | S | 現有 | 補記帳的實際發生時間 |
| `appliedDiscountsData` | S | 現有 | `[AppliedDiscount]` 的 JSON，含實際折抵金額快照 |
| `paymentQRCodeId` | R | 現有 | 用哪一張收款碼（現金為 nil） |
| `paymentQRCodeName` | S | 現有 | 收款碼名稱快照 |
| `deviceName` | S | 現有 | 記錄此筆的收銀裝置名稱快照 |

### CDInventoryChangeEntity

> 資料類型：**流水帳** —— 全部是 S

| 欄位 | 分類 | 狀態 | 說明 |
|------|------|------|------|
| `id` | R | 現有 | |
| `productId` | R | 現有 | 參照 → `CDProductEntity.id`（有 index） |
| `change` | S | 現有 | +10 進貨 / −3 銷售 |
| `reason` | S | 現有 | |
| `transactionId` | R | 現有 | 銷售出庫與作廢回流時有值 |
| `timestamp` | S | 現有 | |
| `eventId` | R | 現有 | 參照 → `CDEventEntity.id`（必填、有 index） |
| `bundleName` | S | 現有 | 組合名稱快照 |
| `deviceName` | S | 現有 | 記錄此筆的收銀裝置名稱快照 |
| `voidId` | R | 現有 | 由哪一筆作廢產生（作廢回補）；其他為 nil |

### CDTransactionVoidEntity

> 資料類型：**流水帳** —— 作廢紀錄，只新增；存 `eventId`，場次刪除後比照交易保留。一筆交易本機只寫一筆作廢紀錄（已存在就拒絕）；若同步後同一 `transactionId` 有兩筆，以 `voidedAt` 最早者為準（`TransactionVoidIndex`）

| 欄位 | 分類 | 狀態 | 說明 |
|------|------|------|------|
| `id` | R | 現有 | |
| `transactionId` | R | 現有 | 參照 → `CDTransactionEntity.id`（有 index）。被作廢的交易 |
| `eventId` | R | 現有 | 參照 → `CDEventEntity.id`（有 index） |
| `voidedAt` | S | 現有 | |
| `reason` | S | 現有 | `VoidReason` |
| `note` | S | 現有 | 空字串存 nil |
| `restocked` | S | 現有 | 作廢時是否回補庫存 |
| `deviceName` | S | 現有 | 作廢的收銀裝置名稱快照 |

### CDQRCodeEntity

> 資料類型：**集合**（多個收款碼，軟刪除）。「場次上次用的」收款碼只存 `UserDefaults`，不在此表；沒有紀錄時用排序第一個（2026-11-17 起沒有「預設收款碼」設定）。

| 欄位 | 分類 | 狀態 | 說明 |
|------|------|------|------|
| `id` | R | 現有 | 查找一律用 `id` |
| `name` | L | 現有 | 使用者自訂：「Line Pay」「街口」 |
| `sortOrder` | L | 現有 | 清單順序；電子支付沒有其他偏好時顯示第一個 |
| `imageData` | **X** | 現有 | 型別為 optional（Allows External Storage） |
| `createdAt` | R | 現有 | |
| `deletedAt` | M | 現有 | 軟刪除時間，nil = 未刪除。刪除時 `imageData` 立刻清掉 |
| `ownerDeviceId` | M | 現有 | 擁有者（建立它的那台）的裝置 ID（2026-11-25，spec §9.3b）。nil = 沒有擁有者資料，視為這台（只有測試資料）。收款碼不會交給別人管理 |
| `ownerDeviceName` | M | 現有 | 擁有者的收銀裝置名稱，顯示「來自 …」；匯出時這台擁有的更新成目前名稱 |
| `ownerSince` | M | 現有 | 成為擁有者的時間（建立時）；不拿來比先後（2026-11-26） |

### CDPurgedEventEntity

> 資料類型：**刪除紀錄**（2026-12-07）。永久刪除（手動或滿 30 天）的場次：場次與底下類別、商品、套餐、交易、作廢紀錄、庫存異動都已硬刪除（`EventPurge`），只留這一筆。
> 單一場次匯入遇到有紀錄的場次要先問「重新匯入」；重新匯入只用檔案內容重建並拿掉紀錄。整個 App 的備份帶著它，還原時以備份為準。

| 欄位 | 分類 | 狀態 | 說明 |
|------|------|------|------|
| `id` | R | 現有 | 被永久刪除的場次 id（參照已不存在的 `CDEventEntity.id`；有 fetch index） |
| `purgedAt` | M | 現有 | 永久刪除的時間 |

---

## 5. 內嵌模型分類表

> 以 JSON 存在 Binary 欄位內，沒有獨立的 CoreData entity。不受 §6 腳本檢查，**請手動維護**。

### SummaryItemModel（存於 `CDTransactionEntity.itemsData`）

> 資料類型：**流水帳** —— 全部是 S

| 欄位 | 分類 | 狀態 | 說明 |
|------|------|------|------|
| `id` | R | 現有 | |
| `productId` | R | 現有 | |
| `categoryId` | R | 現有 | ⚠️ **類別報表一律用這個快照分組**，不要用商品當前的類別 |
| `name` | S | 現有 | 商品名快照 |
| `price` | S | 現有 | 單價快照 |
| `category` | S | 現有 | 類別名快照 |
| `quantity` | S | 現有 | |
| `timestamp` | S | 現有 | |
| `allocatedDiscount` | S | 現有 | 分攤到的折扣（套餐差額 + 整筆折扣），結帳時由 `RevenueAllocator` 寫入 |
| `bundleId` | R | 現有 | 第 5 批起才有值 |
| `bundleName` | S | 現有 | |
| `total`（= `originalSubtotal`） | D | 現有 | 計算屬性：price × quantity，不存 |
| `actualRevenue` | D | 現有 | 計算屬性：total − allocatedDiscount，不存 |
| `bundleDiscount` | S | 現有 | `allocatedDiscount` 中來自套餐／組合價差額的部分（第 5 批；`RevenueAllocator` 寫入）。整筆折扣分到的部分 = `allocatedDiscount − bundleDiscount` |
| `bundleKind` | S | 現有 | 套餐（fixed）或組合（chooseAny）的快照，歷史明細靠它決定顯示方式（第 5 批） |
| `bundleGroupCount` | S | 現有 | 組合在這筆交易套用的組數快照（組合涵蓋列才有，舊交易為 nil），明細顯示「× N 組」（2026-10-30） |

### DiscountModel（存於 `CDEventEntity.discountsData`）

> 資料類型：**文件**（是場次的設定）

| 欄位 | 分類 | 狀態 |
|------|------|------|
| `id` | R | 現有 |
| `type` | L | 現有 |
| `value` | L | 現有 |

### AppliedDiscount（存於 `CDTransactionEntity.appliedDiscountsData`）

> 資料類型：**流水帳** —— 全部是 S

| 欄位 | 分類 | 狀態 | 說明 |
|------|------|------|------|
| `discountId` | R | 現有 | 對應 `event.discounts` |
| `type` | S | 現有 | |
| `value` | S | 現有 | |
| `amount` | S | 現有 | ⚠️ 實際折抵金額快照 —— 之後改折扣設定，歷史不受影響 |

### BundleModel（存於 `CDBundleEntity`；備份檔為頂層 `bundles` 的 `BundleRecord`）

> 2026-12-04 重構第 2 批：改存 `CDBundleEntity`（見 §4），`CDEventEntity.bundlesData` 已刪除。`BundleModel` 不再直接寫進 JSON（不是 Codable）：備份檔（格式版本 2）的頂層 `bundles` 是 `BundleRecord`，欄位同 `CDBundleEntity`（`kind` + `requiredCount`、`productIds`、照片 `imageData` 以 base64 放在 record 內、`deletedAt`／`deletedWithEvent`）。這裡保留本表是因為 `BundleModel` 仍是套餐在 Service／ViewModel 間傳遞的模型。

> 2026-10-27 修訂：移除 `sortOrder`（套用順序由系統自動決定）。細節見 `docs/superpowers/specs/2026-10-27-bundles-design.md`。
> 2026-11-04 修訂：加回 `sortOrder`，但**只決定顯示順序**（排序畫面寫入），組合的自動套用順序仍由系統決定。

> 資料類型：**文件**

| 欄位 | 分類 | 狀態 | 說明 |
|------|------|------|------|
| `id` | R | 現有 | |
| `name` | L | 現有 | |
| `price` | L | 現有 | 組合價 |
| `mode` | L | 現有 | fixed（套餐）/ chooseAny(N)（任選 N 個） |
| `productIds` | L | 現有 | 成員或候選清單 |
| `isDisabled` | L | 現有 | |
| `createdAt` | L | 現有 | 建立時間；`sortOrder` 相同時依此排序 |
| `sortOrder` | L | 現有 | 同一 kind 內的顯示順序（排序畫面寫入，新增時排在最後）。只影響顯示，組合的自動套用順序仍由系統決定（2026-11-04） |
| `imageUpdatedAt` | L | 現有 | 套餐照片最後更換時間 |
| `imageData` | X | 現有 | 套餐照片（`CDBundleEntity.imageData`；備份時在 `BundleRecord.imageData`） |
| `deletedAt` | M | 現有 | 軟刪除時間（`CDBundleEntity.deletedAt`；備份時在 `BundleRecord.deletedAt`） |

---

## 6. 驗證腳本

> 用途：**CoreData 有的欄位，分類表上一定要有。** 新增欄位卻忘記分類 → 腳本失敗。

腳本位置：`scripts/check_field_classification.py`

### 檢查規則

| 情況 | 結果 |
|------|------|
| CoreData 有、表上沒有 | ❌ **未分類** —— 必須補上 |
| 表上標「現有」、CoreData 沒有 | ❌ **表過期** —— 必須更新 |
| 表上標「新增」、CoreData 沒有 | ⏳ 待實作（正常） |
| 表上標「刪除」、CoreData 還有 | ⏳ 待移除（正常） |

### 執行

```bash
python3 scripts/check_field_classification.py
```

建議加入 CI，或在每次改 `Tilli.xcdatamodeld` 後手動跑一次。

### 已驗證（2026-09-12）

**正向**：對現況執行 → `✅ 所有 CoreData 屬性都已分類`（87 屬性全數對上，退出碼 0）

**反向**：故意從分類表刪掉 `sortOrder` 那一列後執行 →

```
❌ 錯誤（2）
   CDCategoryEntity.sortOrder → ❌ 未分類
   CDProductEntity.sortOrder → ❌ 未分類
退出碼 = 1
```

腳本確實抓得到漏掉的欄位，不是只會回報成功。

### 目前的計畫中項目（0，2026-12-05 更新）

| 類型 | 數量 | 內容 |
|------|------|------|
| ⏳ 待實作（表上有、CoreData 還沒有） | 0 | 無（表上每一列 CoreData 都已有） |
| ⏳ 待移除（CoreData 有、表上標刪除） | 0 | 原本 11 個（`CDPendingSyncOperation` 8 個、`Product.categoryName`、`Transaction.discountType/discountValue`）都已刪除，列已從表上移除 |

數字校驗：87（CoreData）+ 0（待實作）= 87（分類表列數）✅

> ⚠️ 欄位真的加進／刪出 CoreData 後，要同時把這裡的狀態改成「現有」或把整列刪掉，否則腳本會回報「表過期」。

---

## 7. 執行總覽

> 歷史規劃（2026-09-12）。①②③ 已完成；④ 雲端同步 2026-11-05 決定暫緩，第一版只做本機。之後的結構整理見 `plans/REFACTOR_PLAN.md`。

```
① 刪除同步層（見 §8）                                    半天
② 建立本文件 + 驗證腳本                                   ✅ 已完成
③ 本機功能開發   → FEATURE_PLAN_V1.md 第 0～6 批          主要工作
④ 重建同步       → SYNC_ARCHITECTURE_V2.md Phase 0～9     最後
```

### 為什麼 ① 要先做

留著 4,171 行註定要重寫的同步程式碼，代價是**每改一次 schema 都要考慮「會不會弄壞舊同步」**。刪掉之後功能開發就是純本機的，心智負擔歸零。

### 為什麼 ② 能保證不漏

| | 清單式追蹤 | **窮舉式分類（本文件）** |
|---|---|---|
| 形式 | 「這次又加了什麼」的流水清單 | 每個欄位都在表上 |
| 保證來源 | 靠記得登記 | **靠結構** |
| 驗證 | 無法驗證 | **腳本自動比對** |

到了 ④ 重建同步時，**這張表就是完整規格** —— 逐列照做即可，不需要回頭考古。

---

## 8. 第一步：刪除同步層 ✅ 已完成（2026-09-12）

> **結果：刪除 4,181 行，新增 3 個檔案，一次編譯通過。**
>
> | 項目 | 數字 |
> |------|------|
> | 刪除檔案 | 9 個（7 個 Sync + 2 個 CDPendingSyncOperation） |
> | 刪除行數 | 4,181 |
> | 移除的同步呼叫 | Repository 18 個 `Task { @MainActor in }` 區塊、View 層 4 處、AuthenticationManager 8 個區域 |
> | 新增檔案 | `ImageProcessor.swift`、`SyncStatus.swift`、`LocalDataManager.swift` |
> | 專案規模 | 114 檔 / 21,468 行 → **94 檔 / 17,341 行** |
> | Build | ✅ BUILD SUCCEEDED |
> | 欄位分類驗證 | ✅ 7 entity / 79 屬性全數分類 |


### 8.1 刪除前先抽出（否則會編譯失敗）

| 要保留的 | 現在在哪 | 被誰用 | 搬到 |
|---|---|---|---|
| `processImageForLocal` + `ImageType` | `ImageSyncService.swift` | **5 處**：`ProductModel:36`、`QRCodeModel:29`、`UserProfileModel:38` 的 `image` setter、`AddNewProductViewModel:351`、`SyncableImageView:81` | `Utilities/Helpers/ImageProcessor.swift`（新建） |
| `SyncStatus` enum | `CDPendingSyncOperation+CoreDataProperties.swift` | 2 處 `UserRepository` | `Data/CoreData/SyncStatus.swift`（新建） |
| ⚠️ `clearAllLocalData()`<br>⚠️ `updateAllUserIds(from:to:)`<br>⚠️ `hasLocalData(for:)` | `SyncManager.swift` | `AuthenticationManager`（登入歸戶、登出清資料） | `Data/Repositories/LocalDataManager.swift`（新建） |

> ⚠️ **最後一列是初版盤點漏掉的。** 這三個函式雖然放在 `SyncManager` 裡，
> 但它們是**純 CoreData 操作**，跟雲端無關：登入時把訪客資料歸戶到正式帳號、登出時清除本機。
> 刪除同步層時若沒先抽出來，登入與登出會直接壞掉。
>
> 教訓：判斷「能不能刪」要看**函式實際做什麼**，不能只看它放在哪個資料夾。

### 8.2 刪除清單

| 檔案 / 項目 | 行數 | 外部依賴 |
|---|---|---|
| `Data/Sync/SyncManager.swift` | 1,246 | 9 個檔案呼叫 → 一併拔除 |
| `Data/Sync/FirestoreUploader.swift` | 984 | 無 |
| `Data/Sync/FirestoreDownloader.swift` | 932 | 無 |
| `Data/Sync/ModelFirestoreExtensions.swift` | 427 | 無 |
| `Data/Sync/ImageSyncService.swift` | 292 | 抽出 §8.1 後可刪 |
| `Data/Sync/HybridSyncListener.swift` | 165 | 無 |
| `Data/Sync/DecimalHelper.swift` | 60 | 僅被 `ModelFirestoreExtensions` 使用 |
| `CDPendingSyncOperation` entity | — | |
| `.syncDidComplete` 通知 | — | 3 個 Repository 訂閱 → 一併移除 |
| **合計** | **4,106** | |

**保留**：`Data/Sync/NetworkMonitor.swift`（65 行，登入前檢查網路用）、Firebase Auth、Cloud Functions、Firebase SDK。

### 8.3 要拔除 `SyncManager` 呼叫的 9 個檔案

```
Tilli/TilliApp.swift
Tilli/View/EventsPage/RootTabView.swift          ← 含全螢幕轉圈的遮罩
Tilli/View/SettingPage/PaywallView.swift
Tilli/View/SettingPage/MembershipDetailView.swift
Tilli/View/SettingPage/MembershipCard.swift
Tilli/ViewModel/QRCodeViewModel.swift
Tilli/Data/Repositories/EventRepository.swift
Tilli/Data/Repositories/ProductRepository.swift
Tilli/Data/Repositories/InventoryChangeRepository.swift
Tilli/Data/Repositories/QRCodeRepository.swift
Tilli/Data/Repositories/AuthenticationManager.swift  ← 保留 Auth，只拔同步
```

### 8.4 刪除後的狀態 ✅（歷史紀錄：2026-09-12 當時的狀態；登入與 `userId` 已在 2026-11-12 第 1 批移除）

- （歷史）當時 `userId` 欄位照常填入，只是沒有東西會上傳；現在 `userId` 欄位已移除
- `syncStatus` 欄位保留，一律維持 `pending`（重建同步時才有意義）
- `imageURL` 欄位保留但永遠是 nil（本機只用 `imageData`）
- 登入 / 登出 / 刪除帳號流程**完整可用**（歸戶與清資料由 `LocalDataManager` 負責）
- Firebase Auth、Cloud Functions、Firebase SDK 依賴保留

### 8.5 重建同步的起點（歷史）

> 2026-11-12 第 1 批移除登入與 Firebase 同步後，`SYNC-PENDING` 標記已全部隨程式刪除（目前 `grep` 為 0 處）。以下是當時的分布，重建同步時參考。

當時全專案搜尋 `SYNC-PENDING` 可列出所有需要接回同步的位置：

```bash
grep -rn "SYNC-PENDING" Tilli/
```

目前共 **28 處**（2026-09-12 實測），分布：

| 位置 | 數量 | 內容 |
|------|------|------|
| `ProductRepository` | 10 | 商品 CRUD、排序、庫存、停用啟用、刪除的 enqueue |
| `EventRepository` | 5 | 場次／類別／商品／交易／複製場次的 enqueue |
| `AuthenticationManager` | 5 | 啟動初始化、雲端資料檢查、登入合併情境、登出流程、個人資料 enqueue |
| `InventoryChangeRepository` | 2 | 單筆／批次庫存異動的 enqueue |
| `QRCodeRepository` | 2 | 收款碼儲存／刪除的 enqueue |
| `RootTabView` | 1 | 全量下載遮罩（**重建時必須有上限**） |
| `PaywallView` | 1 | 付費牆 |
| `MembershipDetailView` | 1 | 會員狀態與訂閱管理 |
| `NetworkMonitor` | 1 | 網路恢復只叫醒 worker（**不可觸發 pull**） |
| `LocalDataManager` | 1 | 清除後的 UI 通知 |

每一處的 TODO 都寫了「重建時要注意什麼」與對應的文件章節。

---

## 版本記錄

| 日期 | 變更 |
|------|------|
| 2026-09-12 | 初版。全專案掃描：8 entity / 87 屬性 / 8 關聯，建立六種分類與完整分類表、驗證腳本、刪除同步層的執行清單 |
| 2026-09-12 | 專案結構整理：26 個檔案搬移（ViewModel 依頁面分組、`Extension`→`Extensions`、`AuthenticationManager`→`Data/Auth/`、`LocalDataManager`→`Data/Local/`、`NetworkMonitor`→`Utilities/Helpers/`、`RootTabView`→`View/Root/`、合併兩個 UI 元件資料夾）；`SyncableImageView` 改名 `EntityImageView`；修正 3 處 MVVM 違規；補齊 5 個檔案標頭。詳見 `CONVENTIONS.md` |
| 2026-09-12 | **執行 §8 刪除同步層**：刪 4,181 行、新增 3 個檔案、build 通過。補上初版漏掉的 `LocalDataManager`（三個純本機函式）。移除 `CDPendingSyncOperation` 段落。新增 §8.5 重建起點（20 處 SYNC-PENDING） |
| 2026-10-08 | §5 `SummaryItemModel`：第 4 批落地。`allocatedDiscount`／`bundleId`／`bundleName` 改為現有；`originalSubtotal`／`actualRevenue` 由 S 改為 **D**（計算屬性，不存），理由見 `FEATURE_PLAN_V1.md` 第 4 批差異表 |
| 2026-10-08 | 清理過期狀態：移除已刪除的 `Product.categoryName`、`Transaction.discountType/discountValue` 三列；`appliedDiscountsData` 與兩個 `updatedAt` 由「新增」改為「現有」；§6 計畫中項目改為 10 項。腳本恢復 0 錯誤 0 警告 |
| 2026-10-28 | 第 5 批 5.1 落地：`bundlesData`、InventoryChange 的 `bundleId/bundleName` 加進 CoreData；§5 `SummaryItemModel.bundleDiscount/bundleKind` 與 `BundleModel` 全表改為現有；§6 待實作 10 → 7 |
| 2026-10-28 | 第 5 批完成（5.1–5.9）：資料結構於 5.1 已落地，其後各批**未再改動 CoreData schema 或 §4 分類表**（`bundleDiscount`／`bundleKind` 在 `itemsData` 內、`BundleModel` 在 `bundlesData` 內；套餐照片 `BundleImageStore` 只存本機檔案，不是 CoreData 欄位）。欄位分類腳本通過 |
| 2026-10-30 | §5 `SummaryItemModel` 新增 `bundleGroupCount`（在 `itemsData` 內，不改 CoreData schema 或 §4） |
| 2026-10-30 | §4 `CDProductEntity` 刪除 `note`（商品描述；使用者決定移除，尚未上架不需遷移） |
| 2026-11-04 | §4 新增 `CDTransactionVoidEntity`（交易作廢紀錄，流水帳、無 relationship，10 個屬性）；§2 掃描基準 CoreData 行依 model 檔重算為 8 entity / 91 屬性 / 10 關聯 |
| 2026-11-04 | §5 `BundleModel` 加回 `sortOrder`（只決定顯示順序；在 `bundlesData` 內，不改 CoreData schema）、補上既有的 `createdAt` 列 |
| 2026-11-12 | 第 1 批 Task 8：`CDQRCodeEntity` 改為集合（多個收款碼、軟刪除）；預設與場次上次用的只存 UserDefaults，不在 §4 |
| 2026-11-25 | 場次擁有者制（spec §9.2–§9.7）：Event、QRCode 加 `ownerDeviceId`／`ownerDeviceName`／`ownerSince`；全部 entity 的 `updatedAt`、Category 與 UserProfile 的 `createdAt`、InventoryChange 的 `bundleId` 刪除；§5 `BundleModel`、`DiscountModel` 的 `updatedAt`、`deletedAt` 刪除（刪除直接從 JSON 拿掉） |
| 2026-11-26 | 管理權固定（spec §9.2、§9.6）：`ownerSince` 不再拿來比先後；拿掉換機檔，manifest 的 `transferCode` 移除、加 `accountCode`（整個 App 的備份綁 Apple ID）；裝置 ID 改存 UserDefaults，整個 App 還原時換成備份裡的。同日曾短暫加過 `ownerGeneration`、`ownerFromCode`，已拿掉 |
| 2026-12-04 | 重構第 1 批 Task 1.3：拿掉所有 CoreData relationship（Event↔Category↔Product、Event↔Transaction、Event／Product↔InventoryChange）。§2 關聯數改 0；§4 各 id 欄位寫明參照哪個 entity、設 fetch index；Category、InventoryChange 的 `eventId` 改為必填；刪除「另需新增 product relationship」的註記 |
| 2026-12-04 | 重構第 2 批 Task 2.1：§4 新增 `CDBundleEntity`（14 個屬性，`eventId` 有 fetch index、`imageData` 開 External Storage）；`CDEventEntity.bundlesData` 標「刪除」（Task 2.2 呼叫端改用 `BundleRepository` 後移除） |
| 2026-12-04 | 重構第 2 批 Task 2.2：刪除 `CDEventEntity.bundlesData`（§2 屬性數 91 → 90）；套餐照片改存 `CDBundleEntity.imageData`，`BundleImageStore` 照片檔刪除；§5 `BundleModel` 改寫存放位置、補 `imageData`／`deletedAt` 列 |
| 2026-12-04 | 重構第 2 批 Task 2.4：備份格式版本 1 → 2。套餐改成備份檔頂層 `bundles`（`BundleRecord`，欄位同 `CDBundleEntity`，照片在 record 內），刪除 `EventRecord.bundles` 與 `bundleImages`；`BundleModel` 不再 Codable。不改 CoreData schema 與 §4 |
| 2026-12-05 | 重構 Task 7.2 文件總整理：§1 文件表補 `plans/`、`architecture/`、`features/`；§2 掃描基準重算（210 檔、3 個內嵌模型）；§3.1 兩個 bug 標已修；`dateType` 註明 Pro 限制尚未實作；§5 `AppliedDiscount` 狀態改「現有」；§6 數字校驗改 90；§7、§8.5 標為歷史。不改 CoreData schema 與 §4 欄位 |
| 2026-12-07 | 重構最終審查修正：`CDProductEntity`、`CDQRCodeEntity`、`CDUserProfileEntity` 的 `imageData` 開 Allows External Storage（與 `CDBundleEntity` 一致，照計畫 §1「圖片欄位」決策）。不改欄位與分類 |
| 2026-12-07 | 重構後追加修正（REFACTOR_PLAN §4b-10）：永久刪除改硬刪除。刪除 `CDEventEntity.purgedAt`；新增 `CDPurgedEventEntity`（`id`、`purgedAt`）；備份檔頂層加 `purgedEvents`（只有整個 App 的備份帶），`EventRecord.purgedAt` 移除（§2 屬性數 90 → 91） |
| 2026-12-16 | 第 4 批 Task 1：刪除 `CDUserProfileEntity`（個人資料只有「我的」頁顯示、與收銀裝置名稱重疊）；備份檔不再有 `profile`，匯入時忽略舊檔的這一段（§2 屬性數 87） |
