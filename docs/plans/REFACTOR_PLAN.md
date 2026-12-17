# Tilli 重構計畫：CoreData 統一、套餐正式資料表、分層與 MVVM 整理

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

> 建立日期：2026-12-04　分支：`refactor/FolderStructure`（七批全部在這個分支，不另開分支）
> 來源：2026-12-03～04 對話中的討論，加上全部原始碼逐檔審查（`Tilli/` 底下每個 `.swift` 檔都讀過）。

**Goal:** 不改任何使用者看得到的行為，把資料層、分層與 MVVM 整理成一致的寫法，並把套餐從場次的 JSON 欄位改成正式資料表。

**Architecture:** 先統一 CoreData（每個 entity 同一套檔案與寫法、拿掉所有關聯），再把套餐升格為 `CDBundleEntity`，接著拆 `EventRepository`、把放錯層的程式歸位、修 MVVM 違規、拆大檔，最後整理測試資料夾與文件。前面的批次讓後面的批次改動變小，所以順序不能換。

**Tech Stack:** SwiftUI、CoreData、XCTest；文件檢查用 `scripts/check_field_classification.py`、`scripts/build_docs.py`。

**Spec:** 本文件 §1（決策）＋ `docs/CONVENTIONS.md`、`docs/ARCHITECTURE.md`。

---

## Global Constraints

- App 尚未上架：CoreData 欄位、備份檔格式都可以直接改，不做遷移；第 1、2 批做完要**刪 App 重裝**。
- 金額一律走 `MoneyHelper`，不用原生 `+ - * /`。
- 使用者可見文字一律走 `Localizable.xcstrings`（lowerCamelCase key，上方註解中文原文）。
- 程式註解只寫「現在怎麼運作」；改了什麼寫在本文件 §4 差異表。
- 每個 CoreData 欄位在 `docs/ARCHITECTURE.md` §4 有一列；改 model 後跑 `python3 scripts/check_field_classification.py`。
- 新增／刪除／改名 `View/<頁>/*View.swift` → 更新 `docs/architecture/pages.md`；資料夾異動 → `folders.md`；結帳、作廢、商品存檔、進入工作區、刪除場次、啟動流程 → `docs/architecture/sequences/`；備份規則 → `docs/html/features/backup.html`；超賣庫存 → `docs/html/features/oversold-stock.html`。
- 每批結束：全部測試通過（基準 759 個、0 失敗）、`python3 scripts/build_docs.py --check` 通過、更新本文件 §3 狀態與 §4 差異表，**經使用者同意後**才 commit。
- 不改任何畫面外觀、文案、計算結果。若某項整理會改到行為，停下來問。

測試指令：

```bash
xcodebuild test -project Tilli.xcodeproj -scheme Tilli -destination 'platform=iOS Simulator,name=iPhone 17'
```

## Review Focus

1. **舊資料裡被編碼失敗清空的 JSON 欄位**：`try? JSONEncoder().encode` 失敗時目前會把 `discountsData` 寫成 nil。統一 codec 後，編碼失敗必須保留原值並記錄錯誤 → 第 1 批 Task 1.2 的測試 `testEncodeFailureKeepsExistingData`。
2. **拿掉關聯後的孤兒資料**：刪場次後，類別、商品、套餐要靠 `eventId` 一起軟刪除，不再靠關聯走訪 → 第 1 批 Task 1.4 `testSoftDeleteEventMarksChildrenByEventId`；第 2 批 Task 2.3 加套餐。
3. **匯入舊格式備份檔**：第 2 批改備份格式後，`formatVersion` 舊的檔要被拒絕並顯示既有的「格式不支援」訊息，不能當機或匯入一半 → Task 2.4 `testImportRejectsPreviousFormatVersion`。
4. **補登交易的日期檢查**：結帳 VM 合併後，補登（`occurredAt` 有值）仍要用補登日期檢查是否在場次期間 → Task 5.4 `testBackdatedCheckoutValidatesOccurredDate`。
5. **編輯場次時每次畫面重繪都查資料庫**：快取交易日期範圍後，新增交易後再進編輯頁仍要拿到新的範圍 → Task 5.2 `testTransactionDateRangeReloadsOnLoad`。

---

## 1. 決策（已和使用者確認）

| 項目 | 決策 | 理由 |
|------|------|------|
| CoreData 檔案 | 每個 entity 三個檔：`+CoreDataClass`（空類別）、`+CoreDataProperties`（只放 `@NSManaged`）、`+Mapping`（`toModel()`／`update(from:)`） | Xcode 產生的兩個檔保持可重新產生；轉換邏輯集中一處 |
| Domain Model | 不 import CoreData、不 import SwiftUI（`UIImage` 例外見 Task 4.3） | 模型可在 Service 與測試自由使用 |
| `update(from:)` | 寫入所有使用者可編輯欄位；`deletedAt`、`deletedWithEvent`、擁有者欄位只由專用操作寫（`purgedAt` 已於 §4b-10 移除） | 現在各 Repository 手寫對應，常漏欄位 |
| CoreData 關聯 | **全部拿掉**，改用 id 欄位＋ Repository 的 fetch helper | 2026-12-04 使用者確認「拿掉所有 CoreData 關聯 好」；備份匯入、軟刪除、預取都已經以 id 為主，關聯只造成兩套寫法 |
| JSON 欄位 | 單一 `JSONFieldCodec`，解碼失敗記錄並回傳空值、編碼失敗保留原值 | 目前散在 6 處 `try?` |
| 圖片欄位 | `imageData` 開 Allows External Storage | 大圖不塞進 SQLite |
| 套餐 | 改正式 entity `CDBundleEntity`，軟刪除規則同商品；照片存 `imageData`，刪除 `BundleImageStore` 與照片檔 | 與商品一致；照片跟著資料走、備份不用另外帶檔 |
| 折扣 | 維持場次上的 JSON 欄位 | 沒有獨立生命週期、沒有被交易以 id 引用 |
| 分支 | 七批都在 `refactor/FolderStructure` | 使用者 2026-12-04 指定 |
| 無作用的設定 | 「我的」頁的通知開關（`notificationsEnabled`）沒有任何程式讀取 → 移除 | 偏好用限制代替例外；保留一個不會動的開關會誤導 |

## 2. 審查結果摘要（每項都已排進下方某一批）

已用 grep 確認是**死碼**（只有定義、或只有測試在用）：

| 位置 | 內容 | 處理批次 |
|------|------|------|
| `TransactionRepository` | `transactionUpdateTrigger`、`notifyTransactionsChanged()`、`static let shared`（沒有任何畫面觀察） | 1 |
| `TransactionRepository` | `fetchTransactions(for:)`、`fetchTransactionsGroupedByEvent(for:)`（後者只有 `SoftDeleteTests` 用） | 1 |
| `InventoryChangeRepository` | `fetchChanges(forProductId:)`、兩個 `in: DateInterval` 版本、未用的 `container` | 1 |
| `ProductRepository` | `fetchProducts(forCategoryId:)`（只有測試用）、`updateStockWithBusinessLogic`（只是賦值） | 1 |
| `PersistenceController` | `preview`、`backgroundContext`；`TilliApp` 注入的 `managedObjectContext` 環境值 | 1 |
| `EventRepository.updateCategoriesForEvent` | 算出 `nameChanged` 等旗標後空的 `if` 區塊（約 L265–275） | 1 |
| `CategoryModel.products` | 只有 init 填、種子資料塞，沒有任何計算讀取（`ComboApplier` 只看類別停用） | 1 |
| `EventModel.isActive` | 沒有呼叫者 | 1 |
| `InventoryChangeReason.increaseReasons/decreaseReasons` | 只有測試用 | 1 |
| `Extensions/JSONEncoder.swift` | `encodeToString`／`decodeFromString` 沒有呼叫者 | 1 |
| `TransactionHistoryViewModel.paymentMethodColor` | 沒有呼叫者 | 5 |
| `MyView` 通知開關 | 沒有任何程式讀 `notificationsEnabled` | 5 |

其他問題依批次列在各 Task 的「Files」與步驟中。

---

## 3. 執行順序與狀態

| 批 | 內容 | 需重裝 App | 狀態 |
|----|------|:---:|------|
| 1 | CoreData 統一、拿掉關聯、刪死碼 | ✅ | 完成（2026-12-04） |
| 2 | 套餐正式資料表、備份格式 | ✅ | 完成（2026-12-04） |
| 3 | 拆 `EventRepository`（場次／流水帳寫入／複製場次） | | 完成（2026-12-04） |
| 4 | 分層歸位（Service 不存狀態、Model 不碰 UI、Helper 收斂） | | 完成（2026-12-04） |
| 5 | MVVM 小修（body 副作用、View 內邏輯、重複的 VM 程式） | | 完成（2026-12-05）：5.1–5.2 表單 body 無副作用、日期範圍快取；5.3a／5.3b View 內計算與狀態移到 VM；5.4 現金／電子支付共用 `CheckoutSubmitter` |
| 6 | 拆大檔 | | 完成（2026-12-05）：6a ViewModel 拆值型別（`CategoryEditor`、`DiscountEditor`、`POSCart`、`POSDiscountSelection`、`InventoryBundleSummary`、`StockChangeEditor`）、三頁提醒視窗改 `AlertKind`、改價提醒收斂成 `RepriceReminder`、`EventRepository` 確認已拆；6b 複製場次拆成 `DuplicateEventSheet`＋`DuplicateEventViewModel`、批次刪除一次存檔（`EventRepository.deleteEvents`）、場次列表交易摘要一次查完（`TransactionRepository.effectiveSummaries`）、`POSView` 拆 `POSProductCard`／`POSGridCard`／`OutOfStockBadge`／`POSCheckoutFooter`、`AddEventView` 拆日期／類別／折扣三區 |
| 7 | 測試分資料夾、文件總整理 | | 完成（2026-12-05）：7.1 測試照 `Tilli/` 的資料夾分、`TilliSmokeTests` 從 `#filePath` 找專案根目錄，併入前幾批審查帶過來的小修；7.2 文件逐項對照程式（`ARCHITECTURE.md`、`CONVENTIONS.md`、`CLAUDE.md`、架構地圖、功能說明頁）。待使用者：`seedSampleData` 預設值、各批的實機手動檢查 |

---

### 第 1 批：CoreData 統一

#### Task 1.1：每個 entity 改成三個檔，Model 不碰 CoreData

**Files:**
- Modify: `Tilli/Data/CoreData/Tilli.xcdatamodeld`（Codegen 全設 Manual/None）
- Create/Modify: `Tilli/Data/CoreData/Entities/CD<Name>Entity+CoreDataClass.swift`、`+CoreDataProperties.swift`、`+Mapping.swift`（Event、Category、Product、Transaction、TransactionVoid、InventoryChange、QRCode、UserProfile、Ownership 等全部 entity）
- Modify: `Tilli/Model/Domain/*.swift`（移除 `init(entity:)` 與 `import CoreData`；`Ownership` 的 CoreData extension 移到 `Data/CoreData/Entities/`）
- Test: `TilliTests/EntityMappingRoundTripTests.swift`（新）

**Interfaces:**
- Produces（每個 entity 一致）：
  - `func toModel() -> XxxModel`
  - `func update(from model: XxxModel)` — 不收 `context` 參數、不碰關聯、不寫 `deletedAt`／`deletedWithEvent`／擁有者（原列的 `purgedAt` 已於 §4b-10 移除）
  - `static func make(from model: XxxModel, in context: NSManagedObjectContext) -> CDXxxEntity`（建立＋ `update(from:)`＋寫入 `id`、`createdAt`）

- [x] **Step 1: 寫 round-trip 測試**：每個 entity 一個 `test<Entity>RoundTripKeepsAllEditableFields`，用 `TestStore.makeInMemoryContainer()`，所有可編輯欄位給非預設值，`make(from:)` → `toModel()` 後 `XCTAssertEqual(model, original)`。
- [x] **Step 2: 跑測試確認失敗**（`make(from:)` 不存在）。
- [x] **Step 3: 實作三個檔**；optional 對齊：model 是非 optional 的欄位，CoreData 也設非 optional 並給預設值（例如 `ProductModel.createdAt` 不再 `?? Date()`）。
- [x] **Step 4: 把各 Repository、`BackupImporter.Writer.upsert`、`EventRepository.duplicateEvent`、`updateEvent` 的手寫欄位對應全改呼叫 `update(from:)`**（`ProductRepository.updateProduct` 的 `imageData` 只在非 nil 才寫的特例刪除：model 是唯一真相）。
- [x] **Step 5: 跑全部測試**，預期全過。
- [x] **Step 6: 跑 `python3 scripts/check_field_classification.py`**，預期 OK。

#### Task 1.2：單一 JSON 欄位 codec

**Files:**
- Create: `Tilli/Data/CoreData/JSONFieldCodec.swift`
- Modify: `EventRepository.swift`（L179、L510、L573 的 `try? JSONEncoder().encode`）、`TransactionModel` 的 items／discounts 解碼、各 `+Mapping.swift`
- Delete: `Tilli/Extensions/JSONEncoder.swift`
- Test: `TilliTests/JSONFieldCodecTests.swift`

**Interfaces:**
- Produces: `enum JSONFieldCodec { static func decode<T: Decodable>(_ type: T.Type, from data: Data?, field: String) -> T?; static func encode<T: Encodable>(_ value: T, field: String) -> Data? }`；`+Mapping` 寫入時 `if let data = JSONFieldCodec.encode(...) { entity.x = data }`（失敗不覆蓋）。

- [x] **Step 1: 測試** `testDecodeCorruptDataReturnsNil`、`testEncodeFailureKeepsExistingData`（用一個 `encode(to:)` 會 throw 的假型別，確認 entity 原本的 `discountsData` 不變）、`testTransactionWithCorruptItemsDecodesToEmptyAndLogs`。
- [x] **Step 2: 跑測試確認失敗。**
- [x] **Step 3: 實作**；失敗用 `Logger`（`os`）記錄欄位名，不 `print`。
- [x] **Step 4: 跑全部測試。**

#### Task 1.3：拿掉所有 CoreData 關聯

**Files:**
- Modify: `Tilli.xcdatamodeld`（刪除 Event↔Category↔Product、Event↔Transaction 等所有 relationship；保留／補齊 `eventId`、`categoryId`、`productId`、`transactionId` 屬性並設 index）
- Modify: `EventRepository.swift`（L54、L69 預取 `"transactions"` 刪除；`updateCategoriesForEvent` 不再 `addToProducts`）、`ProductRepository.swift`（L38 `categoryEntity.eventId ?? categoryEntity.event.id` → `eventId`）、`InventoryChangeRepository.swift`（L60、L77 `event.id` 述詞）、`TransactionRepository.swift`（L151）、`BackupExporter.swift`（L64、L80、L140）、`BackupImporter.swift`（L112–123、L337、L381、L399、L449、L462–463）、`Service/.../SoftDeleteOps`（L38–45、L63–72、L113、L117）、`Model/Domain/CategoryModel.swift`、`EventModel.swift`
- Test: 既有 `SoftDeleteTests`、`BackupImporterTests` 改寫；新增 `TilliTests/EventIdQueryTests.swift`

**Interfaces:**
- Produces（`Data/Repositories/`，各 Repository 內）：`fetchCategories(forEventId: UUID, includeDeleted: Bool = false) -> [CDCategoryEntity]`、`fetchProductEntities(forEventId:includeDeleted:)`；`SoftDeleteOps` 改成收 `eventId: UUID, context:` 的函式。
- `EventModel` 不再內嵌 `categories`；`EventDataSource` 自己用 `CategoryRepository`（或 `EventRepository.fetchCategories`）載入。`CategoryModel.products` 刪除。

- [x] **Step 1: 測試** `testSoftDeleteEventMarksChildrenByEventId`（場次刪除後，同 `eventId` 的類別、商品 `deletedAt` 有值且 `deletedWithEvent == true`）、`testFetchCategoriesForEventIgnoresOtherEvents`。
- [x] **Step 2: 跑測試確認失敗。**
- [x] **Step 3: 改 model 檔與所有述詞**；`grep -rn '\.event\b\|\.category\b\|addTo\|removeFrom' Tilli/` 必須沒有 CoreData 關聯用法。
- [x] **Step 4: 跑全部測試、`check_field_classification.py`。**
- [x] **Step 5: 更新 `ARCHITECTURE.md` §4（關聯列刪除、id 列寫「參照」）與 §5 關係圖、`docs/architecture/sequences/` 中提到關聯的步驟（刪除場次、進入工作區）。**

#### Task 1.4：Repository 共用件與死碼

**Files:**
- Create: `Tilli/Data/Repositories/RepositorySupport.swift`
- Modify: 5 個 Repository 的 `fetchEventEntity`／`transactionIndex`／`saveContext` 改用共用件；移除 `import SwiftUI`（改 `import Combine`）；`print` 改 `Logger`
- Delete（§2 表中標第 1 批的全部）：連帶刪掉只測這些 API 的測試（`SoftDeleteTests` L330 一段、`TransactionVoidModelTests` L57–58）
- Modify: `TransactionRepository.fetchTransactions(forEventId:dateRange:)` 的結束條件 `<=` 改成與 `TransactionIndex` 一致的半開區間 `<`（測試 `testDateRangeFetchExcludesEndInstant`）
- Modify: `ProductRepository.eventProducts(forEventId:)` 只是轉呼叫，刪掉直接用 `fetchProducts(forEventId:)`
- Modify: `QRCodeRepository`（刪未用的 `now` 參數）、`ProductRepository`（刪 L343 多餘 `@discardableResult`、`ProductDeletionResult.deleted` 的字串 payload）、`UserRepository`（存檔失敗 `rollback()` 並回傳 `Bool`）

**Interfaces:**
- Produces: `extension NSManagedObjectContext { func fetchOne<T: NSManagedObject>(_ type: T.Type, id: UUID) -> T?; func saveOrRollback(_ label: String) -> Bool }`。
- Repository 寫入方法一律回傳結果（`Bool` 或 `Result`），不再 `Void` 只印 log：`EventRepository.addEvent/updateEvent/deleteEvent`、`QRCodeRepository.add/update/delete`、`ProductRepository.disableProduct/enableProduct`。呼叫端失敗時沿用該頁既有的錯誤提示（沒有既有提示的，回傳值先不處理，記到 §4）。

- [x] **Step 1: 測試** `testSaveOrRollbackDiscardsChangesOnFailure`（違反非 optional 欄位 → 回 false、`hasChanges == false`）。
- [x] **Step 2: 實作並替換。**
- [x] **Step 3: 全部測試；`grep -rn 'import SwiftUI' Tilli/Data` 應為空。**
- [x] **Step 4: 刪 App 重裝，手動走一遍：建場次→加商品→結帳→作廢→備份→還原。**（2026-12-07 使用者手動測試通過）
- [x] **Step 5: 更新 §3、§4，請使用者確認後 commit。**

---

### 第 2 批：套餐正式資料表

#### Task 2.1：`CDBundleEntity` 與 `BundleRepository`

**Files:**
- Modify: `Tilli.xcdatamodeld`（新增 `CDBundleEntity`；刪 `CDEventEntity.bundlesData`）
- Create: `Tilli/Data/CoreData/Entities/CDBundleEntity+CoreDataClass.swift`、`+CoreDataProperties.swift`、`+Mapping.swift`
- Create: `Tilli/Data/Repositories/BundleRepository.swift`
- Modify: `Tilli/Model/Domain/BundleModel.swift`（加 `imageData: Data?`、`isDisabled`、`deletedAt`、`createdAt`）
- Test: `TilliTests/BundleRepositoryTests.swift`、`EntityMappingRoundTripTests` 加一項

**欄位（全部進 `ARCHITECTURE.md` §4）：** `id`、`eventId`、`name`、`price`（Decimal）、`kind`（String：`fixed`／`chooseAny`）、`requiredCount`（Int16，fixed 時 0）、`productIdsData`（JSON `[UUID]`，fixed 可重複）、`isDisabled`、`sortOrder`、`createdAt`、`deletedAt`、`deletedWithEvent`、`imageData`（External Storage）、`imageUpdatedAt`。

**Interfaces:**
- Produces: `final class BundleRepository: ObservableObject { func fetchBundles(forEventId: UUID, includeDeleted: Bool = false) -> [BundleModel]; func save(_ bundles: [BundleModel], forEventId: UUID) -> Bool; func softDelete(_ id: UUID) -> Bool; func updateOrder(_ ids: [UUID]) -> Bool }`；以 `@EnvironmentObject` 注入，VM 在 `updateDataManagers()` 取得。

- [x] **Step 1: 測試** `testSaveThenFetchKeepsOrderAndImage`、`testSoftDeletedBundleHiddenByDefault`、`testFixedBundleKeepsDuplicateProductIds`。
- [x] **Step 2: 跑測試確認失敗。**
- [x] **Step 3: 實作。**
- [x] **Step 4: 跑測試。**

#### Task 2.2：呼叫端改用 `BundleRepository`，刪 `BundleImageStore`

**Files:**
- Delete: `BundleImageStore`（含啟動清理、`BackupImporter` L70–74、L133–136、L209–216 的照片檔處理）
- Modify: `EventRepository`（刪 `saveBundles`、`duplicateEvent` 改複製 `CDBundleEntity`，不再先複製照片檔）、`ProductRepository.fetchBundles` 移走、`EventDataSource`（套餐從 `BundleRepository` 載入）、`BundleFormViewModel`（照片直接存 `imageData`）、`InventoryViewModel.deleteBundle`、`InventoryReorderViewModel.saveBundles`、`View/.../BundleImageView`（改 `EntityImageView(imageData:)`，不在 body 讀磁碟）、`Debug/SampleDataSeeder.swift`（L168）
- Test: 既有套餐、複製場次、30 天清理測試改寫

- [x] **Step 1: 改測試**：`testDuplicateEventCopiesBundlesWithNewIdsAndRemappedProductIds`、`testDeletingEventSoftDeletesBundles`（`deletedWithEvent == true`）、`testRestoringEventRestoresBundlesDeletedWithEvent`。
- [x] **Step 2: 實作；`grep -rn BundleImageStore` 應為空。**
- [x] **Step 3: 全部測試。**

#### Task 2.3：最近刪除、軟刪除規則納入套餐

**Files:** `Service/RecentlyDeleted.swift`（同時移到 `Service/SoftDelete/`）、`SoftDeleteOps`、`docs/html/features/oversold-stock.html`（若提到套餐儲存位置）

- [x] **Step 1: 測試** `testSoftDeleteEventMarksBundlesByEventId`、`testPurgeAfter30DaysClearsBundleImageData`。（實際：`testSoftDeleteEventMarksBundlesByEventId` 不新增，見 §4 2.3；`testPurgeAfter30DaysClearsBundleImageData` 已於 2026-12-07 §4b-10 改硬刪除時換成 `testEventsDeletedOver30DaysAgoArePermanentlyDeleted…`）
- [x] **Step 2: 實作；`isListed = !isImageExpired` 改名為描述用途的 `isRestorable`。**
- [x] **Step 3: 全部測試。**

#### Task 2.4：備份格式

**Files:** `Service/Backup/BackupSnapshot.swift`（刪 `bundleImages`；`EventRecord.bundles` 改頂層 `bundles: [BundleRecord]`，`imageData` 以 base64 放在 record 內）、`BackupCodec.currentFormatVersion` +1、`BackupExporter`、`BackupImporter`（刪 L224–227 寫死的 `allEntityNames`，改從 model 取；刪 L346–352 用 `bundlesData` 重編碼排序）、`EventJSONRecords`（`activeBundles/activeDiscounts` 改名 `bundles/discounts`）、`docs/html/features/backup.html`

**Interfaces:** `struct BundleRecord: Codable`，欄位同 `CDBundleEntity`。Exporter／Importer 用 `BundleModel` ↔ `BundleRecord`，不自己再寫一層 entity 對應（第 2 層、第 3 層對應刪除，只留 `+Mapping` 與 Record 轉換）。

- [x] **Step 1: 測試** `testBackupRoundTripKeepsBundlesAndImages`、`testImportRejectsPreviousFormatVersion`、`testMergeImportUnionsBundlesByOwnerRule`。
- [x] **Step 2: 實作。**
- [x] **Step 3: 全部測試、`check_field_classification.py`。**
- [x] **Step 4: 更新 `ARCHITECTURE.md` §4/§5、`backup.html`（格式、「最後更新」）、`sequences/`（商品存檔、刪除場次）；刪 App 重裝手動驗證套餐新增／照片／作廢／備份還原。**（文件已更新；2026-12-07 使用者手動測試通過）
- [x] **Step 5: 更新 §3、§4，請使用者確認後 commit。**

---

### 第 3 批：拆 `EventRepository`

#### Task 3.1：流水帳寫入獨立

**Files:**
- Create: `Tilli/Data/Repositories/LedgerWriter.swift`（從 `EventRepository` L374–460 搬 `recordCheckout`、`recordVoid`、`insertLedgerChanges`、庫存重算）
- Modify: `CashPaymentViewModel`、`EPaymentViewModel`、`VoidTransactionViewModel`、`VoidTransactionView`（不再 `@EnvironmentObject eventRepository` 傳進 `performVoid`；VM 在 `updateDataManagers()` 取得 `LedgerWriter`）、`SampleDataSeeder`（L225、L314）、`TilliApp`（注入）
- Modify: `docs/architecture/sequences/`（結帳、作廢）、`docs/CONVENTIONS.md` 共用計算元件表（`InventoryLedger` 旁加 `LedgerWriter` 為唯一寫入點）

**Interfaces:** `final class LedgerWriter: ObservableObject { func recordCheckout(_ record: CheckoutRecorder.Record, stockUpdates: [UUID: Int], deviceName: String) -> Bool; func recordVoid(_ record: VoidRecorder.Record, stockUpdates: [UUID: Int], deviceName: String) -> Bool }`（簽名與現有相同，只換擁有者）。

- [x] **Step 1: 把既有結帳／作廢測試的 `EventRepository` 改成 `LedgerWriter`，確認編譯失敗。**
- [x] **Step 2: 搬移。**
- [x] **Step 3: 全部測試。**

#### Task 3.2：複製場次、場次驗證分出

**Files:**
- Create: `Tilli/Data/Repositories/EventDuplicator.swift`（`duplicateEvent`，L501–539）
- Create: `Tilli/Service/Event/EventDateRules.swift`（合併 `EventRepository.validateEvent` L594–639、`DateValidationHelper`、`AddEventViewModel` 的 `sharedDatesViolation`／`validateDates`／rank 邏輯，三份變一份）
- Modify: `EventRepository`（只剩場次 CRUD、最近刪除、類別存檔）、`AddEventViewModel`、`EventsViewModel`（複製流程）
- Test: `TilliTests/EventDateRulesTests.swift`（把 `DateValidationHelper` 與 AddEvent 日期相關測試搬來）

**Interfaces:** `enum EventDateRules { static func validate(_ draft: EventModel, transactionRange: ClosedRange<Date>?) -> EventDateViolation?; static func defaultEndDate(for type: EventDateType, start: Date) -> Date? }`；`enum EventDateViolation: Equatable` 只帶 case，文字由 View 以 xcstrings 顯示（取代 `EventValidationResult` 寫死的中文）。

- [x] **Step 1: 測試** 每個 violation 一個 case（結束早於開始、交易落在新期間外、永久場次無結束日…）與 `testDefaultEndDateForMultiDayIsStartPlusOne`（依現有 `EventsView` L441–463 的規則）。
- [x] **Step 2: 實作、刪除舊的三份。**
- [x] **Step 3: 全部測試；`grep -rn '"[^"]*[一-鿿]' Tilli/Data` 不應再有使用者可見中文。**
- [x] **Step 4: 更新 `CONVENTIONS.md` 的 Repository 規則（一個 Repository 一種資料；流水帳只經 `LedgerWriter`）、§3、§4，請使用者確認後 commit。**

---

### 第 4 批：分層歸位

#### Task 4.1：Service 不存狀態

**Files:**
- `Service/Backup/AutoBackupPolicy.swift` 的開關讀寫 → `Data/Local/AutoBackupSettings.swift`；`ImportFlowViewModel.writePreRestoreBackup`（L254–282，寫 defaults key）與 `fetchIds`（L286–290，直接 `NSFetchRequest`）→ `Data/Backup/`
- `ExportEventViewModel`、`BackupViewModel`、`ImportFlowViewModel` 不再持有 `NSManagedObjectContext`：改收 `BackupExporter`／`BackupImporter`（Data 層）
- `XLSXWriter.write` 寫暫存檔 → 改回傳 `Data`；寫檔與清檔集中在 `Data/Local/ExportFileStore.swift`（`ReportsViewModel` L149 的刪檔移過去）
- Test: `AutoBackupSettingsTests`、既有 XLSX 測試改比對 `Data`

- [x] **Step 1: 改測試。**
- [x] **Step 2: 搬移。**
- [x] **Step 3: `grep -rn 'UserDefaults\|FileManager\|NSManagedObjectContext' Tilli/Service Tilli/ViewModel` 只剩註明的例外。**
- [x] **Step 4: 全部測試。**

#### Task 4.2：Model 不碰 UI、不讀時鐘

**Files:**
- `EventStatus` 顏色（`EventModel.swift` L130–143）→ `View/Components/EventStatus+Style.swift`
- `TransactionHistoryViewModel` 的顏色、`SalesAnalyticsView.methodColor`（`.pink/.purple`）、`ReportPalette` 寫死色 → `DesignSystem.ChartColor`
- `EventModel.status`、`ReportTimeRange` 用 `Date()` → 收 `now: Date` 參數（呼叫端傳入）；`dayCount` 的 `.day!` 與 `ReportTimeRange` 強制解包改安全寫法
- `CategoryModel`、`TransactionModel`、`SummaryItemModel`、`Data/EventDataSource.swift` 的 `import SwiftUI` 改 `Foundation`／`Combine`
- `AddEventViewModel.buildEventForSave`、`AddNewProductViewModel` 直接呼叫 `Date()` → 由 VM 的 `now: () -> Date`（預設 `Date.init`）提供，測試可固定時間
- 新增 `EventModel.currencyValue: Currency`，取代約 16 處 `Currency(rawValue: event.currency) ?? .twd`
- Test: `EventStatusTests`（傳入 now）、`testCurrencyValueFallsBackToTWD`

- [x] **Step 1–4：測試 → 失敗 → 實作 → 全部測試；`grep -rn 'Currency(rawValue:' Tilli` 只剩 `EventModel`。**（`Currency(rawValue:)` 剩下的例外見 §4 4.2）

#### Task 4.3：Helper 收斂

**Files:**
- `MoneyHelper`：`class` → `enum`；`toDouble`／`toUIDouble` 合成一個 `toChartDouble`；`round` 預設改與幣別一致的 `.plain`（先確認沒有呼叫端依賴 bankers，有的話記 §4）；`CashPaymentViewModel.roundedTotalAmount` 手寫 `NSDecimalNumberHandler` 改 `MoneyHelper.rounded`
- `ReportWorkbooks.swift` L176 `Decimal(...) / 100` → `MoneyHelper.divide`
- `CustomImagePicker` 的裁切／轉正 → 用 `ImageProcessor`
- `ProductModel`／`QRCodeModel`／`UserProfileModel` 在 setter 裡壓縮 `UIImage` → 壓縮移到 VM 存檔前呼叫 `ImageProcessor`，Model 只存 `Data`
- `[TransactionModel].summary/.total` extension 從 `EventDataSource.swift` 移到 `Model/Domain/TransactionModel+Summary.swift`
- `MyView` L22–23 改用 `Bundle.appVersion`；`CheckoutSummaryView` L207 改 `UIApplication.endEditing()`
- `EventsView` L427、`CalendarMonthYearPicker` L30 的 `NavigationView` → `NavigationStack`
- `SuccessHUD` 圓角改 `DesignSystem.Radius`
- Test: `MoneyHelperTests` 加 `testRoundUsesCurrencyRule`、`ImageProcessorTests` 涵蓋 picker 的裁切

- [x] **Step 1–4：測試 → 失敗 → 實作 → 全部測試。**
- [x] **Step 5: 更新 `folders.md`（新檔位置）、`CONVENTIONS.md`、§3、§4，請使用者確認後 commit。**

---

### 第 5 批：MVVM 小修

#### Task 5.1：body 裡不准有副作用

**Files:** `AddEventView`、`AddNewProductView`（`let _ = viewModel.updateDataManagers(...)` 移到 `.task`／`onAppear`，只跑一次）

- [x] **Step 1: 測試** `testUpdateDataManagersIsIdempotent`（呼叫兩次只 fetch 一次）。
- [x] **Step 2: 實作。**
- [x] **Step 3: 全部測試。**

#### Task 5.2：AddEvent 不在每次重繪查資料庫

**Files:** `AddEventViewModel`（`getTransactionDateRange` 在 `load()` 算一次存成 `transactionDateRange`；`validateDates()` 改讀它）、`AddEventView`（L146、L322 改讀 VM 的 `@Published dateViolation`）

- [x] **Step 1: 測試** `testValidateDatesDoesNotFetchTransactions`（mock 計數 = 1）、`testTransactionDateRangeReloadsOnLoad`。
- [x] **Step 2–3：實作、全部測試。**

#### Task 5.3：View 內的計算與狀態移到 VM

| View | 移出的東西 | 去處 |
|------|-----------|------|
| `AddEventView` | 直接設 `viewModel.alertMessage/showAlert`（L316–333、352、437、482）、類別名稱 Binding get/set（L457–464）、`dateType`／`eventDate` onChange 算結束日（L76–79、L95–98） | VM 方法；結束日用 `EventDateRules.defaultEndDate` |
| `EventsView` | 依狀態分組（L38–52）、結束日計算（L441–463）、L199 直接傳 `qrCodeRepository.qrCodes`、`@AppStorage("selectedLanguage")` 若只為重繪則刪（驗證：刪掉後切換語言列表仍更新） | `EventsViewModel`；`EventDateRules` |
| `RootTabView` | 未使用的 `selectedLanguage`（同上驗證） | 刪 |
| `EventsCalendarView` | 排序（L146–159） | VM |
| `AddNewProductView` | 類別名稱查找（L201） | VM |
| `InventoryView` | 自己的 `timeRange`、`searchText` 鏡像與三個 onChange（L158–172）、區段標題查找（L209） | 直接綁 `viewModel.selectedTimeRange`／`searchText` |
| `ReportsView` | `@State timeRange` 與三個 onChange（L65–77） | `ReportsViewModel.timeRange`（`@Published`，`didSet` 重新載入） |
| `ReportTimeRangeSelector` | `startDateRange`／`endDateRange`（89 天、強制解包）、`selectedRangeLabel` | `ReportTimeRange.allowedStartRange(event:)`、`allowedEndRange(event:now:)`、`ReportTimeRangeType.displayName` |
| `ProductPerformanceView` | `maxValue`、`barFraction` | VM 提供 `barFraction(for:)` |
| `SalesAnalyticsView` | 時段補零（L378–380）、付款長條比例（L174–175）、每日最大值、`salesOpenDays` 與 `dailyList` 的過濾 | `SalesAnalyticsViewModel` |
| `POSBundleSection` | 成員名稱查找（L54–57） | `POSViewModel.memberNames(of:)`（與 `InventoryViewModel` 的同名邏輯共用一個 helper） |
| `CheckoutSummaryView` | `makePaymentSnapshot`（含 `Date()`） | 付款 VM |
| `MyView` | `nameInitials`（與 `UserProfileModel.nameInitials` 重複）、通知開關（刪） | Model |
| `DeviceNameEditView`／`DeviceNameRequiredSheet`／`DeviceNameSavedLabel` | 直接呼叫 `DeviceName` | `DeviceNameViewModel` |
| `QRCodeListView`／`EPaymentView` | 讀 `repository.qrCodes`、`load()` | VM；`QRCodeEditVM`／`QRCodeListVM` 改在 `updateDataManagers()` 拿 repository，不再每次呼叫傳入 |
| `EventWorkspaceView` | 把進場時的 `event` 快照傳給 `InventoryView`、`ReportsView`、`AddNewProductView`、`POSView`；L126 讀 `qrCodeRepository.qrCodes` | 一律傳 `dataSource.event` |

- 另：`ImportFlowViewModel.deviceNameSaved`（L135）、`ReportsViewModel.loadAllData`（L82）的 `objectWillChange.send()` 改成 `@Published` 狀態；`ProfileEditViewModel` 預設 `UserRepository()` 刪除，`MyView` 與 `ProfileEditView` 共用一個 VM；`TransactionHistoryViewModel` 的 `groupTransactionsByDate` 與 `computeFilteredGroups` 合一、`DailyTransactionGroup.id` 改用日期、L326／L344 的 `reduce` 改 `.total`、刪 `paymentMethodColor`；`InventoryProductItem.isLowStock` 的 `< 3` 改具名常數 `InventoryRules.lowStockThreshold`。

- [x] **Step 1: 每個移到 VM 的計算寫一個測試**（例如 `testEventsGroupedByStatusInDisplayOrder`、`testHourRowsFillGapsWithZero`、`testAllowedEndRangeForPermanentIsCappedAt89Days`、`testWorkspaceChildrenSeeImportedEventChanges`）。
- [x] **Step 2: 逐列搬移，每搬完一個頁面跑該頁測試。**
- [x] **Step 3: 全部測試；手動檢查：切語言、匯入覆蓋後工作區各頁顯示新資料。**（全部測試已完成；2026-12-07 使用者手動測試通過）

#### Task 5.4：結帳 VM 去重

**Files:**
- Create: `Tilli/ViewModel/POSPage/CheckoutSubmitter.swift`（`CashPaymentViewModel` 與 `EPaymentViewModel` 重複的 init、`validateTransactionDate`、`performCheckout` 庫存字典）
- Modify: 兩個付款 VM、`CashPaymentView`／`EPaymentView`（刪未用的 `transactionDataManager` env）

**Interfaces:** `struct CheckoutSubmitter { func submit(snapshot: PaymentSnapshot, method: PaymentMethod, qrCode: QRCodeModel?, now: Date) -> CheckoutOutcome }`；日期檢查用 `snapshot.occurredAt ?? now`。

- [x] **Step 1: 測試** `testBackdatedCheckoutValidatesOccurredDate`、`testCashAndEPaymentProduceSameStockUpdates`。
- [x] **Step 2–3：實作、全部測試。**
- [x] **Step 4: 更新 `CONVENTIONS.md` MVVM 段落（body 無副作用、View 不算資料）、`pages.md`（新 View）、§3、§4，請使用者確認後 commit。**

---

### 第 6 批：拆大檔

目標：單檔 ≤ 400 行（不硬性，以「一個檔一件事」為準）。

| 檔案（行數） | 拆法 |
|------|------|
| `AddEventViewModel`（856） | `CategoryEditor`、`DiscountEditor` 兩個值型別 struct，以 `@Published var categoryEditor` 持有（不用子 ObservableObject）；`createAlert`（L799–845）改成 View 端依 `AlertKind` enum 產生 `Alert` |
| `EventRepository`（668） | 第 3 批已拆，這批只確認 |
| `POSViewModel`（617） | 購物車操作 → `POSCart`（值型別）；折扣選取 → `POSDiscountSelection`；`createAlert` 同上 |
| `InventoryViewModel`（532） | 套餐摘要 → `InventoryBundleSummary`；`createAlert`（L390–440）同上 |
| `AddNewProductViewModel`（435） | 庫存異動輸入 → `StockChangeEditor`；`isInitialized`／`imageChanged` 旗標改由 `original != draft` 判斷 |
| 改價提醒 | `AddEventVM`、`InventoryVM`、`AddNewProductVM`、`BundleFormVM` 四份 → `Service/Bundle/RepriceReminder.swift` |
| `EventsView`（515） | 複製場次表單 → `DuplicateEventSheet` ＋ `DuplicateEventViewModel`（取出 `EventsViewModel` L35–41 的 8 個 `@Published` 與 start/confirm/cancel）；`EventsViewModel.deleteSelectedEvents` 改一次存檔；`load()` 的每場次 `effectiveSummary` 改一次查全部 |
| `POSView`（516） | `POSProductCard`、`POSGridCard`（共用 `OutOfStockBadge`，目前 L333–347 與 L405–417 重複）、`POSCheckoutFooter` |
| `AddEventView`（508） | 日期區、類別區、折扣區三個子 View |

- [x] **Step 1: 每拆一個 VM，先為抽出的值型別寫單元測試**（如 `testCategoryEditorRenameKeepsSortOrder`、`testPOSCartIncrementRespectsStock`、`testRepriceReminderListsBundlesUsingChangedProduct`）。
- [x] **Step 2: 拆分；既有該頁測試全部通過。**
- [x] **Step 3: 全部測試；`pages.md`、`folders.md` 更新；§3、§4；請使用者確認後 commit。**

---

### 第 7 批：測試分資料夾、文件總整理

#### Task 7.1：TilliTests 分資料夾

**Files:** `TilliTests/` 依 `Data/`、`Service/<領域>/`、`ViewModel/<Page>/`、`Model/` 分；`TilliSmokeTests` 用 `#filePath` 推算專案根目錄（不再寫死相對路徑）；`TestHelpers.swift` 留根目錄。

- [x] **Step 1: 搬檔（file-system-synchronized group，不改 pbxproj）。**
- [x] **Step 2: 全部測試，數量與搬前相同。**

#### Task 7.2：文件總整理

- [x] `ARCHITECTURE.md`、`CONVENTIONS.md`（共用元件表、Repository 規則、MVVM 規則、檔案組織）與程式一致。
- [x] `docs/architecture/pages.md`、`folders.md`、`sequences/*` 逐一核對；`python3 scripts/build_docs.py --check` 通過。
- [x] `docs/html/features/backup.html`、`oversold-stock.html` 規則、檔名、測試數、「最後更新」。
- [x] `CLAUDE.md` 文件表與共用元件清單。
- [x] 確認 DEBUG 種子資料開關（`seedSampleData`，實際在 `TilliApp`，不在 `Persistence`）預設值是使用者要的。（2026-12-07 使用者決定維持 `true`）
- [x] 本文件 §3 全部「完成」、§4 差異表補齊；請使用者確認後 commit。（2026-12-07 §4b-6 逐項對照 commit 與測試勾選；手動檢查、`seedSampleData` 維持不勾）

---

## 4. 實作與計畫的差異

| 批 | 計畫 | 實際 | 原因 |
|----|------|------|------|
| 1.1 | Codegen 全設 Manual/None | 模型檔本來就沒有 `codeGenerationType`（＝Manual/None），不用改 | 已是目標狀態 |
| 1.1 | `update(from:)` 寫入所有可編輯欄位 | `CDEventEntity.update(from:)` 不寫 `bundlesData`；`make(from:in:)` 寫 | `updateEvent` 本來就刻意不從 model 寫套餐（設定頁的舊快照會蓋掉套餐頁的修改），套餐只經 `saveBundles`；第 2 批套餐改正式 entity 後這條自然消失 |
| 1.1 | 各 entity 的 `update(from:)` 寫 id | `update(from:)` 不寫 id（也不寫 `createdAt`），只有 `make(from:in:)` 寫；匯入的 upsert 另外寫 id、`createdAt`、刪除狀態、擁有者 | 與介面說明一致：id、建立時間不是可編輯欄位 |
| 1.1 | Repository 手寫欄位全改 `update(from:)` | `QRCodeRepository.update` 與 `BackupImporter.Writer.mergeQRCodes` 仍只寫名稱、圖片 | 兩者的規則就是「只改名稱與圖片，排序與刪除狀態不動」；改用 `update(from:)` 會連 `sortOrder` 一起寫 |
| 1.1 | optional 對齊 | `CDEventEntity.createdAt`、`CDProductEntity.createdAt` 改非 optional（預設 1970-01-01）、`CDProductEntity.isDisabled` 改非 optional（預設 NO）；匯入的商品沒有 `createdAt` 時寫 1970-01-01（原本存 nil、讀出時變成「現在」） | 欄位對齊 model；缺值改用固定值，排序不再每次讀取都不同 |
| 1.1 | — | 匯入場次時 `dateType` 經 `EventDateType` 轉換，檔案裡無法辨識的值存成 `single`（原本照字串存，讀出時也是當 `single`） | 透過 `EventModel` 呼叫 `update(from:)` 的必然結果；顯示行為不變 |
| 1.1 | — | 複製場次：新類別寫入 `eventId`（原本只接關聯）、新商品 `createdAt` 寫複製當下（原本留空） | 經 `make(from:in:)` 建立；讀出結果與原本相同 |
| 1.1 | 刪死碼放在其他 Task | `updateCategoriesForEvent` 的 `nameChanged` 等旗標與空 `if`、`ProductRepository.updateStockWithBusinessLogic` 在本 Task 一併刪除 | 改呼叫 `update(from:)` 後這兩段沒有用處 |
| 1.1 | `Ownership` 的 CoreData extension 移到 `Entities/` | 併入 `CDEventEntity+Mapping.swift`、`CDQRCodeEntity+Mapping.swift`，`Ownership.swift` 不再 import CoreData | 擁有者欄位的對應也是 entity↔model 對應的一部分 |
| 1.1 | — | `updateProduct` 經 `update(from:)` 也寫入 `isDisabled`、`sortOrder`、`eventId`（來自編輯頁開啟時的快照） | 編輯頁是全螢幕、開啟時資料剛重新載入，同一台在編輯中無法停用或排序；只有編輯中恰好匯入備份才可能被舊值蓋掉 |
| 1.2 | 改 `EventRepository` L179、L510、L573 | 現行行號已不同：改 `saveBundles`、`duplicateEvent` 的 `bundlesData` 寫入，另改 `CDEventEntity`／`CDTransactionEntity` 的 `+Mapping`、`SoftDeleteOps.applyBundleImpact`、`EventJSONRecords.decode`（多一個 `field:` 參數） | 1.1 之後這些寫入點已搬位置 |
| 1.2 | `TransactionModel` 的 items／discounts 解碼 | 實際在 `CDTransactionEntity+Mapping.swift` 的 `items`／`appliedDiscounts` 屬性 | 1.1 已搬 |
| 1.2 | — | `appliedDiscounts` 設為空陣列仍存 nil；非空但編碼失敗不覆蓋原值 | 維持原本空陣列規則 |
| 1.2 | 測試 `testTransactionWithCorruptItemsDecodesToEmptyAndLogs` | 測試名為 `testTransactionWithCorruptItemsDecodesToEmpty`，只驗證回傳空陣列，不驗證 log 內容 | `Logger` 輸出無法在單元測試中直接斷言 |
| 1.1 | — | 商品圖片：若既有圖片位元組無法解碼成 `UIImage`，編輯後存檔會清掉圖片（原本保留） | Model 是唯一真相的必然結果；正常存入的圖片都可解碼 |
| 1.1 | — | 既有類別存檔時也寫 `eventId`（原本為 nil 的會補上） | 經 `update(from:)`；讀出結果相同 |
| 1.3 | 各 Repository 內提供 `fetchCategories(forEventId:includeDeleted:) -> [CDCategoryEntity]`、`fetchProductEntities(forEventId:includeDeleted:)` | entity 層的查詢放在 `NSManagedObjectContext` extension（`Data/CoreData/EventScopedFetch.swift`，另有 `fetchProductEntities(forCategoryId:)`）；`EventRepository.fetchCategories(forEventId:includeDeleted:)` 回傳 `[CategoryModel]`；沒有新增 `CategoryRepository` | `SoftDeleteOps`、`BackupExporter`、各 Repository 都要用同一份查詢，放在 context 上才只有一份實作 |
| 1.3 | `SoftDeleteOps` 改成收 `eventId:context:` | `deleteEvent`／`restoreEvent` 原本就是這個簽名，改成依 id 查；`deleteCategory` 多 `in context:`；`activeProductIds(of:)` 改 `activeProductIds(forEventId:in:)`；`activeCategories(of:)`、`activeProducts(of:)` 刪除（改用上一列的查詢） | 關聯拿掉後只能用 id 查 |
| 1.3 | 保留／補齊 id 屬性並設 index | `CDCategoryEntity.eventId`、`CDInventoryChangeEntity.eventId` 由 optional 改必填；fetch index 設在 Category.eventId、Product.eventId／categoryId、InventoryChange.eventId／productId、Transaction.eventId、TransactionVoid.eventId／transactionId | 取代原本必填關聯的保證（沒寫到 `eventId` 存檔就失敗）；Swift 屬性維持 `UUID?`（model 的 `eventId` 可為 nil，未存檔的 entity 讀到 nil 不會閃退）。⚠️ 舊資料庫無法輕量移轉，裝著舊版的 App／模擬器啟動會閃退，**必須刪 App 重裝** |
| 1.3 | — | `update(from:)` 遇到 model 的 `eventId` 為 nil 時不寫（類別、庫存異動）；`addEvent`／`updateEvent` 新增類別時一律寫入場次 id | 設定頁新增的類別還沒有 `eventId`，由 Repository 補；model 的 nil 不能寫進必填欄位 |
| 1.3 | `EventModel` 不再內嵌 `categories` | `addEvent(_:categories:)`、`updateEvent(_:categories:now:)`（`categories` 必填）；`AddEventView.onSave` 帶 `(EventModel, [CategoryModel])`；`AddEventViewModel(eventToEdit:categories:)` 由 `EventsViewModel.categories(for:)` 取得；`AddNewProductView`／`BundleFormView` 收 `dataSource.categories`；`EventDataSource.reload` 用 `EventRepository.fetchCategories` | 類別不在場次快照裡，每個需要類別的入口改成明確傳入。新增商品頁原本讀進工作區時的場次快照，現在讀 `dataSource.categories`（工作區內無法改類別，內容相同） |
| 1.3 | `BackupImporter` 拿掉關聯 | `Writer` 寫類別、商品、庫存異動前檢查參照：類別的 `eventId`、庫存異動的 `eventId` 要有場次，商品的 `categoryId` 要有類別，否則 throw（整份不寫，結果是 `BackupError.writeFailed`） | 原本由必填關聯在存檔時驗證失敗；改成明確檢查，行為相同（`BackupImporterTests` 的孤兒商品測試照樣通過） |
| 1.3 | — | `ProductRepository.addProduct` 寫入 `categoryId` = 找到的類別 id（原本關聯接到參數的類別、`categoryId` 來自 model） | 兩者原本應一致；只留一個欄位就以找到的類別為準 |
| 1.3 | — | `TransactionRepository.fetchTransactions(for:)` 排除已刪除場次改成 `NOT (eventId IN 已刪除場次 id)` | 原本用 `event.deletedAt` 關聯路徑；找不到場次的交易照舊包含 |
| 1.3 | 更新 `ARCHITECTURE.md` §5 關係圖 | §5 是內嵌模型表，沒有關係圖；關係圖是 `build_docs.py` 產生的資料結構分頁，改成依 `xxxId` 欄位畫參照線 | 沒有 relationship 後原本的圖沒有連線 |
| 1.3 | 新增 `EventIdQueryTests`（`testFetchCategoriesForEventIgnoresOtherEvents`） | 另加 `testFetchProductEntitiesForEventIgnoresOtherEventsAndDeleted`；`testSoftDeleteEventMarksChildrenByEventId` 放在 `SoftDeleteTests` | 商品查詢也是新介面 |
| 1.3 | 跑全部測試 | 在新建的模擬器（`Tilli-Test-1.3`）上跑；原本的 iPhone 17 模擬器裝著舊資料庫，測試宿主 App 啟動即閃退 | 見上方必填 `eventId` 那列；使用者的模擬器需刪 App 重裝 |
| 1.3 | — | 在編輯頁換過類別的商品：刪除舊類別（`SoftDeleteOps.deleteCategory`）、類別「賣過」守衛（`updateCategoriesForEvent`）、複製場次都改依 `categoryId`（使用者看到的類別）。原本編輯頁只改 `categoryId`、關聯沒跟著改，所以這三處跟著**舊**類別：刪舊類別會連商品一起刪、舊類別被新類別的賣過商品擋住、複製時商品放在舊類別的副本下 | 原本是關聯沒同步的 bug；改成與畫面一致（回歸測試 `SoftDeleteTests.testProductMovedToAnotherCategoryFollowsNewCategory`） |
| 1.3 | — | `EventScopedFetch` 的查詢失敗時用 `Logger` 記錄並 throw（不回傳空陣列）：`SoftDeleteOps.deleteEvent`／`restoreEvent` 回傳 false 不動任何資料；`updateEvent` 的類別處理與 `duplicateEvent` 撤回整次修改；`deleteProduct` 回報失敗；只有讀取顯示用的 `EventRepository.fetchCategories` 失敗時回傳空陣列 | 守衛只准拒絕：查詢失敗不能當成「沒有商品」放行刪除 |
| 1.4 | 共用件只有 `fetchOne`、`saveOrRollback` | 另加 `NSManagedObjectContext.transactionIndex(forEventId:)`（`EventRepository`、`ProductRepository` 原本各一份）；三者都在 `Data/Repositories/RepositorySupport.swift` | 計畫的 Files 列也要求 `transactionIndex` 改用共用件 |
| 1.4 | `fetchEventEntity` 改用 `fetchOne` | `fetchOne` 不排除已軟刪除的，只取代原本就不排除的單筆查詢（`fetchEventEntity`、`fetchBundles`、`isEditable`）；`fetchEvent(by:)`、`saveBundles`、`updateEvent`、商品的單筆查詢維持 `SoftDelete.and` 述詞 | 改用 `fetchOne` 會讓已刪除的資料也查得到，屬於行為改變 |
| 1.4 | 5 個 Repository 改用共用件 | 6 個（含 `UserRepository`）；`InventoryChangeRepository` 原本的 `saveContext` 沒有呼叫者，直接刪除 | — |
| 1.4 | `print` 改 `Logger` | Repository 以外的 `BundleImageStore`、`BackupImporter` 也改；「已存檔」的成功訊息刪除；`saveBundles` 的編碼失敗不再另印（`JSONFieldCodec` 已記錄欄位名）；類別守衛的訊息記類別 id 不記名稱 | 依控制端指示整個 `Tilli/Data` 不留 `print`（`Debug/SampleDataSeeder` 不動） |
| 1.4 | 移除 `import SwiftUI`（改 `import Combine`） | `EventDataSource.swift` 也改成 `Foundation`＋`Combine`，編譯通過 | `Tilli/Data` 全部不再 import SwiftUI |
| 1.4 | 寫入方法回傳結果 | `QRCodeRepository.add` 回傳 `QRCodeModel?`（存檔失敗為 nil）、`update`／`delete`／`reorder` 回傳 `Bool`（`reorder` 不在清單內，一併改）；`update`、`reorder` 刪掉沒用到的 `now`（`add`、`delete` 有用到，保留）；`EventRepository.addEvent`／`updateEvent`／`deleteEvent`、`ProductRepository.disableProduct`／`enableProduct`（共用 private `setDisabled`）、`UserRepository.saveProfile` 回傳 `Bool`；驗證不過、找不到、不是擁有者也回 false。新的回傳值不加 `@discardableResult`，不處理的呼叫端明寫 `_ =` | 「守衛只准拒絕」：拒絕也要讓呼叫端知道 |
| 1.4 | 呼叫端失敗時沿用既有錯誤提示 | 只有 `InventoryViewModel.disableProduct`／`restoreProduct` 有既有提示：失敗時放進 `pendingResultMessage`＝`productSaveFailed`（「儲存失敗，請再試一次」），確認視窗關閉後顯示（原本靜默）。**沒有既有提示、回傳值先丟掉**：`EventsViewModel.addEvent`／`updateEvent`／`deleteEvent`／`deleteSelectedEvents`；`QRCodeEditViewModel.save`（新增／改名失敗仍回 true、表單照樣關閉）；`QRCodeListViewModel.move`／`confirmDelete`；`ProfileEditViewModel.saveProfile`（畫面有 `errorMessage` 文字但沒有對應的失敗字串，不新增字串）；`EventRepository.purgeExpiredDeletedImages`（啟動時的清理，失敗已撤回並記錄）；`Debug/SampleDataSeeder` | 不新增 alert 或字串 |
| 1.4 | 刪 `SoftDeleteTests` L330 一段 | 刪掉整個 `testCrossEventTransactionQueriesExcludeDeletedEvents`（只測 `fetchTransactions(for:)`／`fetchTransactionsGroupedByEvent(for:)`）與 `testDeletedItemsHiddenFromReads` 裡 `fetchProducts(forCategoryId:)` 那行；`TransactionRepository` 的 private `deletedEventIds()` 跟著刪（只有 `fetchTransactions(for:)` 用）。上方 1.3 那列「`fetchTransactions(for:)` 排除已刪除場次」因此不再存在 | 兩個 API 都沒有正式呼叫者 |
| 1.4 | 刪 `TilliApp` 注入的 `managedObjectContext` 環境值 | 一併刪掉只給它用的 `TilliApp.persistenceController` 屬性 | 沒有任何畫面讀 `managedObjectContext`／`@FetchRequest` |
| 1.4 | §2 表第 1 批死碼 | `CategoryModel.products`、`Extensions/JSONEncoder.swift`、`updateStockWithBusinessLogic`、`nameChanged` 空 `if` 在 1.1–1.3 已刪除；`ProductRepository` 的多餘 `@discardableResult` 在原本的 `fetchEventEntity` 上，跟著該函式刪除 | — |
| 1.4 | — | `ProductDeletionResult.deleted` 拿掉字串 payload 後，`InventoryViewModel.removeProduct` 原本 `print` 該字串的那行一併刪除 | payload 只用來 `print` |
| 1.4 | 新增 `testSaveOrRollbackDiscardsChangesOnFailure`、`testDateRangeFetchExcludesEndInstant` | 放在新檔 `RepositorySupportTests`，另加 `testSaveOrRollbackReturnsTrueOnSuccess`、`testFetchOneFindsEntityById`；範圍測試的情境是「記錄時間在範圍內、實際發生時間正好等於 end」（只有這種情況會被原本的 `<=` 誤收） | 述詞已是半開區間，`<=` 只在 displayDate 篩選這一步出錯 |
| 1.4 | 刪 App 重裝、手動走查（建場次→加商品→結帳→作廢→備份→還原） | 未執行 | 實作子代理無法操作實機；請使用者自行確認 |
| 2.1 | Files：刪 `CDEventEntity.bundlesData` | 本 Task 只新增 `CDBundleEntity`、`BundleRepository`；`bundlesData` 保留到 Task 2.2（§4 標「刪除」），呼叫端仍讀寫 `bundlesData` | 控制端指示：2.2 一次改完所有呼叫端再刪，避免中間狀態兩邊都要寫 |
| 2.1 | `BundleModel` 加 `imageData`、`isDisabled`、`deletedAt`、`createdAt` | `isDisabled`、`createdAt` 原本就有；只加 `imageData`、`deletedAt`（預設 nil）。兩者不在 `CodingKeys`，`bundlesData` 的 JSON 格式不變 | 2.2 之前套餐仍存 JSON；照片不能塞進 JSON |
| 2.1 | `make(from:in:)` | `CDBundleEntity.make(from:eventId:in:)` 多一個 `eventId` 參數；`update(from:)` 不寫 `eventId` | `BundleModel` 沒有 `eventId`（場次由 Repository 指定） |
| 2.1 | `softDelete(_ id: UUID) -> Bool` | `softDelete(_:now:)`（`now` 有預設值）；同商品清掉 `imageData` | 測試可指定時間；軟刪除規則同商品 |
| 2.1 | — | `BundleRepository` 帶擁有者守衛：不是擁有者時 `save` 只接受排序變更（新增、改內容拒絕），`softDelete` 拒絕，`updateOrder` 允許並記為這台排過；`save` 遇到屬於別的場次的 id 拒絕 | 與現行 `EventRepository.saveBundles`、`ProductRepository` 規則一致，2.2 改呼叫端時行為不變 |
| 2.1 | — | 新增 `NSManagedObjectContext.fetchBundleEntities(forEventId:includeDeleted:)`（`EventScopedFetch.swift`） | 依場次查 entity 只留一份，2.2／2.3 的軟刪除也要用 |
| 2.1 | — | `BackupExporterTests.testEveryCoreDataAttributeIsCoveredByBackup` 暫時略過 `CDBundleEntity` | 備份格式在 Task 2.4 才改；目前套餐仍隨場次的 `bundles` 匯出 |
| 2.1 | TilliApp 注入、VM 在 `updateDataManagers()` 取得 | 只在 `TilliApp` 注入 `@EnvironmentObject`；VM 取得留給 2.2 | 2.2 才切換呼叫端 |
| 2.2 | 只改呼叫端 | `EventModel.bundles` 刪除：套餐改由 `EventDataSource.bundles`（`attach(bundleRepository:)` 必填）提供；`POSViewModel` 多 `bundles`、`ReportInput` 多 `bundles`（必填）、`BundleFormViewModel`／`BundleFormView` 多 `bundles:` 參數 | 套餐和類別一樣依 `eventId` 另外查；留著 `EventModel.bundles` 會變成只有工作區才有值的半套欄位 |
| 2.2 | `InventoryViewModel.deleteBundle`、`InventoryReorderViewModel.saveBundles` | 兩個 VM 的 `updateRepositories` 改收 `BundleRepository`（不再收 `EventRepository`，原本只拿來存套餐）；`AddEventViewModel.updateDataManagers` 多 `bundleRepository:`；刪套餐走 `softDelete`、下架／上架與表單存檔走 `save([單一套餐])`、排序走 `save(全部套餐)` | VM 在注入點取得 Repository（控制端裁示） |
| 2.2 | — | `BundleFormViewModel.bundlesToSave()`（回傳整個陣列）改成 `bundleToSave()`（只回傳要存的那一個）；照片在存檔時用 `ImageProcessor.processForLocal(.thumbnail)` 轉成 `imageData`，處理失敗與存檔失敗同樣顯示失敗提示 | `BundleRepository.save` 以 id upsert，不需要整份清單 |
| 2.2 | `SoftDeleteOps.applyBundleImpact` 規則不變 | 規則（哪些套餐一併刪、哪些組合修剪）不變；簽名改為 `applyBundleImpact(_:now:in:) -> Bool`，一併刪除的改成軟刪除（標 `deletedAt`、清 `imageData`）而不是從 JSON 拿掉；查詢或編碼失敗回傳 false 不改資料 | 套餐改正式 entity；照片與刪除同一次存檔，不再「存檔後刪檔」 |
| 2.2 | — | 刪商品的連帶處理改依商品的 `eventId` 查套餐（原本先找場次 entity，找不到就略過）；改價守衛查套餐失敗時拒絕（原本當成沒有套餐） | 守衛只准拒絕；查詢失敗不放行 |
| 2.2 | 2.1 審查帶過來的問題 | (a) `CDBundleEntity.update(from:)` 遇到已軟刪除的 entity 不寫 `imageData`（`EntityMappingRoundTripTests` 對應斷言改成照片不變）；所有呼叫端傳的都是從 entity 讀出、帶 `imageData` 的 model。(b) 不是擁有者時 `save` 送來的必須正好是場次目前全部未刪除的套餐、只改排序（`BundleRepositoryTests` 的部分清單改為拒絕）。(c) 找不到場次時 `save` 一律回傳 false（含空清單） | 控制端裁示 |
| 2.2 | — | `BundleRepository.softDelete` 場次不存在或已刪除時拒絕（2.1 版找不到場次視為可編輯） | 舊 `saveBundles` 在場次被刪後失敗，`InventoryDeletionFlowTests` 依此驗證失敗訊息 |
| 2.2 | 備份格式不變 | 格式不變；匯出的 `EventRecord.bundles` = 未刪除的套餐＋跟著場次一起刪除的（`deletedWithEvent`），依顯示順序，`imageData`／`deletedAt` 拿掉、照片放 `bundleImages`。匯入寫場次時把該場次的 `CDBundleEntity` 整份換成檔案裡的：檔案沒有的**直接從 context 刪除**（不是軟刪除），照片用檔案的、檔案沒帶就保留這台的；場次已刪除時套餐標 `deletedWithEvent` | 與舊行為等價（舊 JSON 整份取代、照片檔「檔案沒帶就保留」）；正式的套餐備份區塊在 Task 2.4 |
| 2.2 | — | 30 天清理與永久刪除改清場次底下所有 `CDBundleEntity.imageData`（含已刪除），與商品圖片同一次存檔 | 照片不再是檔案 |
| 2.2 | `BundleImageView` 改 `EntityImageView(imageData:)` | `View/Components/BundleImageView.swift` 刪除，收銀頁與管理頁直接用 `EntityImageView(imageData: bundle.imageData, contentMode: .fill)`；`imageUpdatedAt` 保留但不再用來重讀檔 | 只剩一行轉呼叫；Components 不在 `pages.md` |
| 2.2 | — | 測試調整：`BundleModelPersistenceTests` 的 `saveBundles` 測試刪除（同等案例已在 `BundleRepositoryTests`），只留「更新場次不動套餐」；`EventsViewModelLoadTests` 的「別的 Repository 寫入後重新載入」改用場次改名驗證（場次列表不再帶套餐）；`JSONFieldCodecTests` 的壞 JSON 案例改成 `productIdsData`；`BundleImageLifecycleTests` 改寫成 `imageData` 版；測試 fixture 用 `CDEventEntity.insertBundles(_:)`／`storedBundles()`／`removeAllBundles()`（`TestHelpers.swift`） | `bundlesData`、照片檔已不存在 |
| 2.3 | 新增 `testSoftDeleteEventMarksBundlesByEventId` | 不新增：`SoftDeleteTests.testDeletingEventSoftDeletesBundles`／`testRestoringEventRestoresBundlesDeletedWithEvent` 已在 2.2 涵蓋（依 `eventId` 標記、只救回 `deletedWithEvent`） | 避免重複測試 |
| 2.3 | 軟刪除規則納入套餐 | 「最近刪除」只列場次，套餐跟著場次復原／清理，`RecentlyDeleted` 規則本身不需改；只搬到 `Service/SoftDelete/`、`isListed` 改名 `isRestorable`、`purgeExpiredDeletedImages` 改回傳 Bool（存檔失敗回傳 false、全部撤回），新增 `testPurgeAfter30DaysClearsBundleImageData`、`testIsRestorableOnlyWithin30Days` | 控制端裁示 |
| 2.4 | `testMergeImportUnionsBundlesByOwnerRule` | 改名 `testMergeImportBundlesFollowOwner`：套餐是場次設定，合併時跟著擁有者（採用的一邊整份寫入，含照片），交易兩個方向都取聯集 | 控制端裁示：擁有者制下套餐不取聯集 |
| 2.4 | 舊格式顯示「格式不支援」 | 沒有新增錯誤種類：`formatVersion` 比 App 舊 → 既有的 `BackupError.unreadable`（「檔案無法讀取」），解碼階段就拒絕，不寫入任何資料 | 只有 `.newerFormat`、`.unreadable` 兩種既有訊息；App 尚未上架，不做格式轉換 |
| 2.4 | `BundleRecord` 欄位同 `CDBundleEntity` | `kind`（`BundleKind`）＋`requiredCount`（fixed 為 0）＋`productIds`；新增 `BundleMode(kind:requiredCount:)`、`storedRequiredCount` 給 `+Mapping` 與 `BundleRecord` 共用。`BundleModel`、`BundleMode` 不再 Codable（只剩備份在用），`BundleModelPersistenceTests`、`BundleOrderTests` 的 JSON 測試改用 `BundleRecord`，`testDecodingOldBundleJSONWithoutNewFields` 刪除（同等案例併入預設值測試） | mode 轉換只留一份；不留沒人用的 JSON 寫法 |
| 2.4 | 刪第 2、3 層對應 | Event／Category／Product／Bundle Record 加 `init(_ model:…)`（model 沒有的刪除狀態、`purgedAt` 由參數帶入）與 `toModel()`；`BackupExporter.eventRecord`／`productRecord`／`bundleRecord` 只剩 `toModel()` + Record init 一行；`Writer` 各 upsert 用 `record.toModel()` + `update(from:)`，只有 id、createdAt、刪除狀態、`purgedAt`、擁有者明確寫。場次折扣改由 `update(from:)`（`JSONFieldCodec`）寫，不再另外 `JSONEncoder().encode` | 不再手寫逐欄位對應 |
| 2.4 | — | 套餐的刪除狀態照 record（`deletedAt`、`deletedWithEvent`），不再由場次的 `deletedAt` 推；套餐的 `eventId` 指到檔案與這台都沒有的場次 → `MissingReference` 整份不寫（同類別） | 套餐成為獨立 record，規則同商品；匯出端本來就只帶未刪除＋跟著場次刪除的，結果等價 |
| 2.4 | — | 「檔案沒帶照片時保留這台原本的」照舊：record 的 `imageData` 為 nil 時沿用這台的照片 | 只改格式、不改規則（`testAdoptedMergeRemovesMissingBundlesAndKeepsLocalPhotoWhenFileHasNone` 仍成立） |
| 2.4 | 刪 L224–227 `allEntityNames`、L346–352 `bundlesData` 重編碼 | `allEntityNames` 改 `deleteAllEntities(in:)` 從 `persistentStoreCoordinator.managedObjectModel.entities` 取；model 沒有任何 relationship，刪除順序不影響。`bundlesData` 重編碼已在 2.2 隨 `sortOrders`／`restore` 改寫時移除；`activeBundles` 已在 2.2 刪除，這次只把 `CDEventEntity.activeDiscounts` 改名 `discounts` | — |
| 2.4 | — | 匯出的 `bundles` 依 `eventId`、`sortOrder`、`createdAt`、`id` 排序（只為了檔案內容固定，自動備份的內容雜湊才穩定；顯示順序仍由 `sortedForDisplay`） | — |
| 2.4 | — | 新增測試：`BackupCodecTests.testBundleRecordCarriesImageAsBase64AtTopLevel`、`BackupExporterTests.testIndividuallyDeletedBundleIsNotExported`、`AutoBackupTests.testContentHashChangesWhenBundleOrPhotoChanges`；`testEveryCoreDataAttributeIsCoveredByBackup` 拿掉 `CDBundleEntity` 的略過（`productIdsData` 對 `productIds`） | 控制端要求：套餐或照片改了，自動備份的雜湊要變 |
| 2.4 | 刪 App 重裝手動驗證套餐新增／照片／作廢／備份還原 | 未執行 | 實作子代理無法操作實機；請使用者自行確認 |
| 3.1 | 只搬 `recordCheckout`、`recordVoid`、`insertLedgerChanges` | 庫存重算 `recomputeStock` 與私有的 `fetchProductEntities(by:)` 一併搬到 `LedgerWriter`（簽名不變；只有測試呼叫） | 流水帳寫入集中在同一個擁有者 |
| 3.1 | VM 在 `updateDataManagers()` 取得 `LedgerWriter` | `CashPaymentViewModel`、`EPaymentViewModel`、`VoidTransactionViewModel` 新增 `updateDataManagers(ledgerWriter:)`（View 的 onAppear 呼叫），`performCheckout`／`performVoid` 不再收 `EventRepository` 參數；尚未注入時視為失敗（`showCheckoutFailed`／`.voidFailed`） | 守衛只准拒絕；付款頁與作廢視窗的 `@EnvironmentObject` 改為 `LedgerWriter` |
| 3.1 | `SampleDataSeeder`、`TilliApp` 注入 | `seedIfNeeded` 新增 `ledgerWriter` 參數；`TilliApp` 建 `LedgerWriter` 並 `.environmentObject` | Debug 種子資料走同一個寫入點 |
| 3.2 | `EventDuplicator` 的注入方式 | 與 `LedgerWriter` 相同：`ObservableObject`，`TilliApp` 建立並 `.environmentObject`，`EventsView` 在 onAppear 傳給 `EventsViewModel.updateDataManagers(eventDuplicator:)`；`duplicate` 簽名與回傳同原本 `duplicateEvent`，但不再呼叫 `fetchEvents()`（`EventsViewModel.duplicateEvent` 之後本來就 `load()`） | 複製場次不是場次 CRUD，`EventRepository` 只剩場次 CRUD、最近刪除、類別存檔 |
| 3.2 | 介面只有 `validate(_:transactionRange:)`、`defaultEndDate` | `validate` 多一個 `onlyExtending original: EventModel? = nil`（傳給過別台的場次只能延長，最先檢查）；另加 `validateTransactionDate(_:in:)` 取代 `DateValidationHelper`（收銀與兩個付款 VM 呼叫） | 三份規則都要收進來；「是否傳給過別台」仍由 VM 的 `datesOnlyExtend` 判斷（讀 UserDefaults，不放進 Service） |
| 3.2 | 文字由 View 以 xcstrings 顯示 | 文字由 `EventDateViolation.message(for:)`（在 `EventDateRules.swift`）用 `String.localized` 取 xcstrings，VM 呼叫；收銀的訊息依場次類型與期間顯示，所以要帶場次 | 同 `BundleUnavailableReason.displayText`、`BundleDeletionImpact.confirmationMessage` 的既有寫法；`AddEventViewModel.validateDates()` 仍回傳 `(isValid, errorMessage)`，`AddEventView` 不改（alert 整理是第 6 批） |
| 3.2 | 三份規則的聯集 | 以設定頁（`AddEventViewModel`）為準；Repository 原本的「多日沒有結束日」「永久有結束日」併入（設定頁存的 draft 不會碰到）。`EventRepository` 寫入守衛改呼叫 `EventDateRules.validate(model, transactionRange: nil)`，因此**多了「多日最多 31 天」**（原本只有設定頁擋；設定頁與複製場次的日期選擇器本來就限制在 31 天內，使用者碰不到）；名稱不可空白留在 Repository 守衛（不是日期規則） | 三份不一致時以使用者實際會碰到的設定頁為準 |
| 3.2 | — | 刪掉設定頁的「多日至少 2 天」檢查與 xcstrings `addEventMinDays`：前一行「結束日晚於開始日」已保證至少 2 天，永遠走不到。收銀的 `checkoutDateWarningDefault`、`paymentDateOutOfRange` 只是 `DateValidationHelper` 一定有訊息時的備用字串，一併刪除 | 不留不可能觸發的分支與沒人用的字串 |
| 3.2 | `EventRepository` 的中文改 xcstrings | `validateEvent` 的中文訊息只寫進 log、從未顯示給使用者，改成 log 違規 case（`String(describing:)`），不新增 xcstrings key | 使用者看不到；`grep -rn '"[^"]*[一-鿿]' Tilli/Data` 剩下的都不是使用者可見文字（`Logger` 訊息、`Persistence` 的 `fatalError`、`BackupStore` 的文件註解） |
| 3.2 | 把 AddEvent 日期測試搬到 `EventDateRulesTests` | 規則案例（延長、開始日前後移、類型放寬／縮小、未改動）搬到 `EventDateRulesTests`；`AddEventSharedDatesTests` 留 3 個接線測試（訊息、未共用不限制、已結束仍限制）。`DateValidationHelper` 原本沒有測試，改在 `EventDateRulesTests` 補收銀案例；新增 `EventRepositoryDateGuardTests`（寫入守衛只拒絕） | 「設定頁有沒有接上共用限制」仍需 VM 測試 |
| 3.2 | `EventsView` 的預設結束日 | `AddEventView`、`EventsView` 切到多日與改開始日時、`AddEventViewModel.init`、`EventsViewModel.startDuplicateEvent` 都改用 `EventDateRules.defaultEndDate(for: .multi, start:)`；單日回傳開始日、永久回傳 nil | 預設結束日只算一份 |
| 4.1 | VM 改收 `BackupExporter`／`BackupImporter` | 兩者從 `enum` 改成 `struct`，帶 `context`（預設 viewContext）並加實例方法，內部呼叫原本的 static 版；static 版保留給自動備份（背景 context）與既有測試。VM 用 init 注入（預設值），不走 `updateDataManagers` | 三個 VM 本來就由 View 以 init 建立、不在工作區內；static 版有 30 多處測試呼叫，保留可避免大量改測試，實作仍只有一份 |
| 4.1 | `fetchIds` 移到 Data/Backup | 成為 `BackupImporter.existingTransactionIds()`／`existingProductIds()`（內部共用一個 private 泛型），VM 不再引用 `CDxxxEntity` | VM 不碰 CoreData 型別 |
| 4.1 | `writePreRestoreBackup` 移到 Data/Backup | 新增 `Data/Backup/PreRestoreBackup.swift`（`@MainActor write(at:protecting:)`），VM 在 init 用注入的 exporter、`preRestoreStore`、`defaults` 建立 | 標 `@MainActor`：讀資料用 viewContext，必須留在主執行緒 |
| 4.1 | 開關讀寫 → `AutoBackupSettings` | `AutoBackupSettings` 也收下 `AutoBackupScheduler` 的四個 key（上次時間、檔名、雜湊、還原前備份檔名）與 `BackupStatus.make`（改為 `status(iCloudAvailable:)`）；`AutoBackupSetting` enum 刪除。key 字串不變 | 一個地方管自動備份的 UserDefaults；`BackupStatus` 仍是 Service 的純結構 |
| 4.1 | — | 收銀頁網格／列表的 UserDefaults 讀寫從 `POSViewModel` 移到 `Data/Local/POSLayoutPreference.swift`（key `ProductLayoutMode` 不變） | Step 3 的 grep：VM 直接讀寫 key 不算合理例外 |
| 4.1 | `XLSXWriter.write` 改回傳 `Data` | `XLSXWriter` 原本就有 `data(for:)`，直接刪掉 `write`；`ExportFileStore.writeTemporary(_:fileName:)` 寫暫存檔（檔名淨化、路徑同原本），`remove(_:)` 刪檔；`ReportsViewModel`、`InventoryViewModel` 改用。`XLSXWriterTests` 的寫檔測試改成比對 `Data`（可讀、同輸入同位元組），寫檔測試移到 `ExportFileStoreTests` | 不重複提供兩個回傳 `Data` 的 API |
| 4.1 | 清檔集中在 `ExportFileStore` | 只把 `ReportsViewModel` 原本的刪檔（產生期間切換子頁時刪掉舊檔）改呼叫 `ExportFileStore.remove`；**分享完成後不刪檔**，維持原行為 | 原本分享後就沒有刪檔；加上會改行為（暫存檔，系統會自行清理），需要的話另外決定 |
| 4.1 | Step 3 的 grep 只剩例外 | `Tilli/Service` 沒有任何命中。`Tilli/ViewModel` 剩下的命中都是 `defaults: UserDefaults` 注入參數，只轉交給 `Data/Local`／`Utilities/Identity` 的 helper（測試傳入獨立 suite），VM 內沒有任何 key 字串或 `defaults.set/string/bool/object`：`EventsViewModel`、`ExportEventViewModel`、`ImportFlowViewModel`、`BackupViewModel`、`POSViewModel`、`EPaymentViewModel`、`AddEventViewModel`／`AddNewProductViewModel`／`InventoryViewModel`／`BundleFormViewModel` 的 `sharedDefaults`；`FileManager`、`NSManagedObjectContext` 在 VM 已無命中 | 把注入用的 `UserDefaults` 再包一層型別沒有實際好處；規則寫進 `CONVENTIONS.md` MVVM 規則 6 |
| 4.1 | — | `AutoBackupTests.testBackupStatusText` 刪除，改由 `AutoBackupSettingsTests.testStatusCombinesSettingsWithICloudAvailability` 涵蓋 | 被測的 `BackupStatus.make` 移到 `AutoBackupSettings` |
| 4.2 | `EventModel.status` 改函式 | 計算屬性 `status` 改 `status(now: Date)`；`EventsViewModel` 新增 `var now: () -> Date = Date.init`（排序、預設分頁）、`EventsView` 篩選用 `eventsVM.now()`、行事曆圓點傳 `Date()` | Model 不讀時鐘；語意不變 |
| 4.2 | `ReportTimeRange` 的日期 API 收 `now` | 範圍不存 `now`（`==` 維持合成）；`actualStart`、`actualEnd`、`dayCount`、`exceedsSixtyDays`、`dateInterval`、`displayText` 改成 `(now:)` 函式，呼叫端在使用當下傳現在時間（VM 用注入的 `now`／`today`，View 傳 `Date()`，匯出用 `WorkbookContext.exportedAt`），跨日行為與原本相同。init 的 `now:` 只決定無限期場次自訂結束日的初始值。`ReportInput` 加 `var now: Date = Date()`（VM 載入時明確傳入；預設值保留是為了不改動大量測試） | Model 不讀時鐘且不改行為；`ReportInput.now` 預設值仍是 Model 內的一次時鐘讀取 |
| 4.2 | `AddEventViewModel`／`AddNewProductViewModel` 不新增 `now` | 兩個 VM 本來就有可注入的 `today: () -> Date`，`buildEventForSave` 與庫存異動的 `Date()` 直接改用它，不另加 `now` | 避免兩個重複的時間注入點；既有測試與 init 呼叫不變 |
| 4.2 | 顏色 | `EventStatus.color/textColor` 移到 `View/Components/EventStatus+Style.swift`；`ReportPalette` 與 `SalesAnalyticsView.methodColor` 的寫死色改引用 `DesignSystem.ChartColor`（`categoryPalette`、`cashMethod`、`ePaymentMethod`，色值不變）；`TransactionHistoryViewModel.paymentMethodColor`（無人呼叫）刪除 | Model／VM 不碰 SwiftUI Color |
| 4.2 | `Currency(rawValue:)` 剩下的例外 | `EventModel.currencyValue` 之外，其餘命中輸入都不是 `EventModel`：`MoneyHelper`（幣別代碼字串）、`DiscountCalculator`、`RevenueAllocator`（參數 `currency: String`）、`PriceMismatchFinder`（場次不存在時退回交易的幣別字串）、`AddEventViewModel.currentCurrency`（表單選的代碼）。`SampleDataSeeder` 改用 `eventModel.currencyValue` | 這些位置沒有 `EventModel` 可呼叫 |
| 4.2 | `import SwiftUI` 剩餘 | `ProductModel`、`UserProfileModel`、`QRCodeModel` 仍 import（持有 `UIImage`），留給 Task 4.3 | 與計畫一致 |
| 4.2 | 未處理 | `ProductModel`／`QRCodeModel`／`BundleModel` 的 `createdAt: Date = Date()` 預設值仍在 Model；`ReportWorkbooks`／`BackupSnapshot` 的 `= Date()` 預設參數也維持 | 計畫只列 `status` 與 `ReportTimeRange`；改了要動許多 mock 與建立處 |
| 4.3 | `round` 預設改 `.plain` | 確認過：`MoneyHelper.round` 除了 `average`／`sum` 內部（一律帶明確的 `roundingMode`）之外沒有任何呼叫端用預設值，改預設不影響任何結果；`.bankers` 仍可明確指定（`testRoundKeepsExplicitBankersMode`） | 與計畫一致，記下確認結果 |
| 4.3 | `toDouble`／`toUIDouble` | 兩者實作完全相同（`NSDecimalNumber.doubleValue`，不捨入），合成 `toChartDouble`，報表圖表與比例長條全部改用 | 與計畫一致 |
| 4.3 | 圖片：Model 只存 `Data` | 三個 Model 的 `image` 計算屬性刪除，只 import Foundation。壓縮：`ProfileEditViewModel`（頭貼，`.thumbnail`）、`QRCodeEditViewModel`（收款碼，`.qrCode`）存檔前呼叫 `ImageProcessor.processForLocal`；`AddNewProductViewModel` 本來就在建 model 時壓縮。顯示：`AddNewProductViewModel`／`ProfileEditViewModel` 用 `UIImage(data:)` 解成編輯中的圖，`EPaymentView` 加 `selectedQRImage`（解不開時同原本不能完成付款）。規格與處理次數不變，存下的位元組相同（`testQRCodeEditSaveStoresProcessedPNG`） | 與計畫一致 |
| 4.3 | `CustomImagePicker` 裁切 | `ImageProcessor` 新增 `cropToSquare`（轉正＋取中間正方形、不縮放），與 `resizeToSquare` 共用 private `centerSquare`；picker 刪掉自己的兩個函式 | 與計畫一致 |
| 4.3 | 未處理：非 `.up` 照片的裁切位置 | 寫 `ImageProcessorTests` 時發現：`normalizedOrientation` 用預設 renderer（螢幕倍率，例如 3x）重畫，`.cgImage` 是像素座標，但裁切框用的是點座標，非 `.up` 照片會裁到左上角一小塊。原本 picker 與 `resizeToSquare` 都是同一段寫法，這次照搬不改；picker 開了 `allowsEditing`，`editedImage` 通常是 `.up`，影響有限 | 修正會改變存下的圖片，依「不改行為」原則留待另外決定（修法：裁切框乘上 `normalized.scale`，或 renderer format 設 `scale = image.scale`） |
| 4.3 | `MyView` 版本號 | 改用 `Bundle.main.appVersion`；找不到 `CFBundleShortVersionString` 時顯示空字串而非 `"1.0.0"` | Info.plist 一定有這個 key，畫面不變；版本號只有一份讀法 |
| 4.3 | `SuccessHUD` 圓角 | `DesignSystem.Radius` 沒有 24 的 token，新增 `Radius.hud = 24`（註明只給 `SuccessHUD` 用），值與原本的 `Spacing.lg` 相同，畫面不變 | DESIGN.md 只允許 12／16 兩種圓角；HUD 的 24 是既有例外，要不要改回 16 由設計另外決定 |
| 4.3 | `NavigationView` → `NavigationStack` | 場次複製表單、行事曆年月選擇兩處替換；兩者都是 sheet 內單層、沒有 push，預期外觀相同。未能在模擬器目視確認 | 子代理無法操作畫面 |
| 5.1 | `updateDataManagers` 移到 `onAppear`，且只載入一次 | `AddEventView`、`AddNewProductView` 在 `.onAppear` 呼叫；VM 以 `loadCount` 判斷，第二次呼叫只更新 Repository 引用、不重查。第一幀 body 時載入結果還是空的，onAppear 之後才填入；載入結果（`transactionIndex`、`categoriesWithSoldProducts`、`transactionDateRange`）都是 `@Published private(set)`，載入完成會觸發重繪，所以第一幀可能短暫看不到交易筆數、鎖定與日期錯誤提示，下一次重繪即補上。測試用 `TransactionRepository` 子類別數 fetch 次數，沒有另建 mock | 與計畫一致（計畫寫 `.task`／`onAppear`，專案其他頁都用 `onAppear`） |
| 5.2 | `dateViolation` 是計算屬性、不是 `@Published` | `AddEventViewModel.load()` 算好 `transactionDateRange` 快取；`dateViolation` 讀快取與表單欄位即時算出（日期欄位本身已是 `@Published`，View 會跟著重繪），不查資料庫。`validateDates()` 保留（儲存前驗證與既有測試用），內部讀 `dateViolation`。`updateDataManagers` 內呼叫新的 `load()`；`load()` 可重複呼叫重新讀取 | 避免為了 `@Published` 在每個日期欄位加 `didSet` 同步；行為與訊息不變 |
| 5.1／5.2 | 測試先寫後驗 | 新測試與實作同一輪完成，沒有留下單獨的 RED 輸出 | 實作子代理省略 |
| 5.3a | `EventsView` 的 `@AppStorage("selectedLanguage")` 若只為重繪則刪 | **保留**，加一行註解說明是重繪觸發；`RootTabView` 的同名屬性刪除 | 驗證：`String.localized` 用 `Bundle.appLocalized`，每次呼叫讀 `UserDefaults["selectedLanguage"]`，不跟 `\.locale` 環境值走。`TilliApp` 改 `\.locale` 只會讓 `Text(LocalizedStringKey)` 重新解析，不會讓不依賴任何狀態的 body 重算。`EventsView` body 內有 `String.localized`（導覽列標題、搜尋提示、空狀態文字），刪掉後在「我的」頁切語言，返回按鈕上的場次頁標題會停在舊語言。`RootTabView` body 沒有任何 `String.localized`，刪掉無影響 |
| 5.3a | `AddEventView`／`EventsView` 的 `onChange` 算結束日 → VM 方法 | 改成 VM 屬性的 `didSet`（`AddEventViewModel.dateType`／`eventDate`、`EventsViewModel.duplicateEventDateType`／`duplicateEventDate`），條件與原本的 `onChange` 相同（切到多日；多日時開始日移到結束日當天或之後） | 畫面不用再轉送，測試直接設屬性；`startDuplicateEvent` 最後會明確設定結束日，`didSet` 的中間值不影響結果 |
| 5.3a | 31 天上限改由 `EventDateRules` 導出 | 新增 `EventDateRules.maxEndDate(start:)`（開始日 + `maxMultiDayCount - 1` 天，保留時刻）；`AddEventViewModel.endDateRange` 傳 `startOfDay`、`duplicateEndDateRange` 傳原日期，兩者的範圍與原本完全相同。複製多日場次沿用原天數時多一個上限（不超過 `maxEndDate`），只影響本來就不合規則的超長舊場次 | 第 3.2 審查留下的項目 |
| 5.3a | `EventsView` 依狀態分組移到 VM | 搜尋文字也一併移到 `EventsViewModel.searchText`；新增 `displayedEvents`、`statusSections`（`EventStatusSection`）；區塊標題的 `LocalizedStringKey` 對應留在 View | 分組與搜尋讀同一份狀態，畫面只對應標題 |
| 5.3a | 匯出畫面的收款碼不由 View 讀 Repository | 場次頁：`EventsViewModel.exportableQRCodes`（`updateDataManagers` 多收 `qrCodeRepository`）；工作區：`EventDataSource.exportableQRCodes`（`reload()` 讀到的收款碼排除已刪除的，順序與 Repository 相同） | 工作區內一律走資料源；收款碼存檔會把資料源標成過期，下次 `reloadIfNeeded` 即更新 |
| 5.3a | `EventWorkspaceView` 一律傳 `dataSource.event` | 刪掉 `let event` 快照；`InventoryView` 不再收 `event` 參數，改讀 `viewModel.event`（= `dataSource.event`）；`ReportsView`、`AddNewProductView` 傳 `dataSource.event`。`ReportsView` 本身的 `@State timeRange` 留給 5.3b | 子頁的 VM 本來就讀資料源；這裡只換掉 View 層的快照 |
| 5.3a | `InventoryView` 的 `searchText` 鏡像 | 直接刪除：View 裡沒有任何輸入欄綁它，`onChange` 從未觸發 | 死碼 |
| 5.3a | 測試先寫後驗 | 新測試與實作同一輪完成，沒有留下單獨的 RED 輸出（新 API 在舊程式碼上無法編譯） | 實作子代理省略；中斷後重新開始時直接實作 |
| 5.3b | `ReportsView` 的 `@State timeRange` → `ReportsViewModel.timeRange` | `@Published timeRange`，`didSet`：類型變了就重算，自訂起訖日變了只在類型是「自訂」時重算（與原本三個 `onChange` 相同）。`reloadAllData(timeRange:)`／`loadAllData(timeRange:)` 改成不帶參數；`ReportsView` 不再收 `event`，改讀 `viewModel.event`（= `dataSource.event`）。範圍內的 `event` 仍是建立時的快照（與原本的 `@State` 一樣），選擇器的可選日期用最新的 `event` | 工作區的 VM 與原本的 `@State` 一樣跟著工作區存活，選擇在分頁間保留 |
| 5.3b | `ReportsViewModel.loadAllData` 的 `objectWillChange.send()` | 改成 `@Published private(set) var isCurrentTabExportDisabled`（原本是方法），每次載入或切分頁後更新；工作區的匯出按鈕讀這個屬性 | 原本 send 只是讓工作區重讀匯出按鈕狀態（2026-12-07 §4b-3 已改回：`isCurrentTabExportDisabled` 是計算屬性、`loadAllData` 手動 `objectWillChange.send()`，見 §4b 第 3 項） |
| 5.3b | `ReportTimeRangeType.displayName` | 放在現有的巢狀型別 `ReportTimeRange.RangeType.displayName`（沒有獨立的 `ReportTimeRangeType`）。`allowedEndRange` 的 89 天換算不再強制解包（失敗時退回開始日） | 名稱沿用現有型別 |
| 5.3b | 時間範圍選擇器的「今天」 | `ReportTimeRangeSelector` 多收 `now: Date`：報表頁傳 `ReportsViewModel.now()`，管理商品頁傳 `InventoryViewModel.today()`；統計範圍文字、天數、可選結束日都用它 | View 不再自己呼叫 `Date()` |
| 5.3b | `ImportFlowViewModel.deviceNameSaved` 的 `objectWillChange.send()` | `hasDeviceName` 改成 `@Published private(set)`，建立時與 `deviceNameSaved()` 時從 `DeviceName` 讀 | 匯入按鈕與「收銀裝置：…」跟著更新 |
| 5.3b | `ProfileEditViewModel` 預設 `UserRepository()` 刪除、`MyView` 與 `ProfileEditView` 共用一個 VM | `UserRepository` 改成 `ObservableObject`，由 `TilliApp` 建立一份放進環境；`MyView` 以 `@StateObject` 建 VM，onAppear 用 `updateDataManagers(userRepository:)` 注入，推入 `ProfileEditView(viewModel:)`（`@ObservedObject`）。回到「我的」時呼叫新的 `reloadSaved()`：丟掉編輯頁沒存的頭貼與錯誤訊息再重讀（原本兩頁各一個 VM，取消後「我的」不會看到沒存的頭貼）。`nameInitials`、收銀裝置名稱改由 VM 提供（`UserProfileModel.nameInitials`、`DeviceName.current`） | 與其他 Repository 一樣經 `updateDataManagers` 注入，View 不建 Repository |
| 5.3b | `MyView` 通知開關 | 刪除開關、那一列與上方分隔線，以及只有它用的字串 `myNotifications`；`pages.md` 的「我的」說明同步拿掉「通知」 | 計畫 §1 決策 |
| 5.3b | `DeviceNameViewModel` | 新增於 `ViewModel/MyPage/`，三種模式：`.edit`（我的 → 收銀裝置名稱）、`.required`（匯入／匯出前必填）、`.display`（「收銀裝置：<名稱>」標示）；讀寫都經 `DeviceName`，`savedName`／`currentName` 每次讀都是目前設定。「我的」頁那一列的名稱由 `ProfileEditViewModel.deviceName` 提供 | 標示原本每次重畫都讀目前設定，VM 用計算屬性維持一樣的行為 |
| 5.3b | `QRCodeListView`／`EPaymentView` 不讀 `repository.qrCodes` | `QRCodeListViewModel`、`QRCodeEditViewModel`、`EPaymentViewModel` 都在 `updateDataManagers` 拿 `QRCodeRepository`（`EPaymentViewModel.updateDataManagers` 多一個必填參數），VM 提供 `@Published qrCodes`。清單在 onAppear、排序／刪除後、新增視窗關閉時（`sheet onDismiss`）、匯入後（`localDataDidChange`）重讀；付款頁進頁面時 `loadQRCodes()` 重讀並選預設，匯入後只重讀不改選取 | 不用 Combine 訂閱 Repository（CONVENTIONS 禁止），改成明確的重新載入點 |
| 5.3b | `CheckoutSummaryView.makePaymentSnapshot` | 移到 `CheckoutSummaryViewModel.makePaymentSnapshot(pricing:categoryName:)`，`checkout(...)` 先存快照（`@Published paymentSnapshot`）再檢查日期；`PaymentSnapshot` 改成 internal 放在 VM 檔。VM 加 `now` 注入，補記帳範圍與日期檢查的「現在」也改用它 | 時間可測 |
| 5.3b | `POSBundleSection` 成員名稱 | 共用 helper 放在 `BundleModel.memberNames(in:)`；`POSViewModel.memberNames(of:)`（收銀頁的商品清單）與 `InventoryViewModel.bundleSummary`（資料源的商品）都呼叫它 | 兩邊原本各寫一份 |
| 5.3b | `TransactionHistoryViewModel` 分組合一 | 刪掉 `groupedTransactions`（只有展開狀態與測試在用）與 `groupTransactionsByDate`；展開狀態保留的日期直接從 `transactions` 算；測試改讀 `filteredGroupedTransactions`（篩選「全部」、新→舊時內容相同）。`paymentMethodColor` 在 4.2 已刪 | 只剩一份分組 |
| 5.3b | `EventsViewModel.updateDataManagers` 的 `qrCodeRepository` | 改成必填（5.3a 審查留下的項目），測試一併傳入 | — |
| 5.3b | 測試先寫後驗 | 新測試與實作同一輪完成，沒有留下單獨的 RED 輸出（新 API 在舊程式碼上無法編譯） | 同 5.3a |
| 5.3b | 手動檢查（切語言、匯入覆蓋後工作區各頁） | 未執行 | 實作子代理無法操作實機；請使用者確認 |
| 5.4 | 介面 `submit(snapshot:method:qrCode:now:)` | `CheckoutSubmitter` 是 `struct`，建立時帶 `event`、`ledgerWriter: LedgerWriter?`、`productRepository: ProductRepository?`（付款 VM 在 init 建一份沒有寫入點的，`updateDataManagers` 再換成有的）；`submit` 介面與計畫相同。`CheckoutOutcome`：`.saved`、`.dateRejected(EventDateViolation)`、`.saveFailed`（沒有寫入點或存檔失敗）。放 `ViewModel/POSPage/`（計畫指定的位置；持有 Repository 實例，不符合 Service「無狀態」，所以不放 `Service/Checkout/`），沒有新增資料夾 | 寫入邊界要讀目前庫存與寫入，必須持有 Repository |
| 5.4 | `PaymentSnapshot` 帶補記帳日期 | `PaymentSnapshot` 新增 `occurredAt`，由 `CheckoutSummaryViewModel.makePaymentSnapshot` 填入 `occurredAtValue`；兩個付款 VM 與 View 的 init 改成 `(event:snapshot:)`（原本 6 個參數），`totalAmount` 改成讀 `snapshot.total` | 計畫介面用 `snapshot.occurredAt`；去掉兩個 VM 重複的 init |
| 5.4 | 刪付款 VM 的 `validateTransactionDate` | 兩個付款 VM 的 `validateTransactionDate()` 沒有任何呼叫者（用 `Date()`，補記帳也不看），刪除；日期檢查改在 `CheckoutSubmitter.submit` 內，用 `snapshot.occurredAt ?? now`。**行為差異**：原本只在訂單摘要按付款方式時檢查一次，現在送出時再檢查一次。正常操作結果相同（訂單摘要已擋），只有停在付款頁跨過場次最後一天的午夜後才按「完成」會被拒絕（原本會寫入一筆場次期間外的交易）。付款頁因此新增「無法新增交易」提示框，標題、按鈕、訊息與訂單摘要的相同（共用新的 `checkoutDateWarningAlert`，訂單摘要也改用它） | Review Focus 4；守衛放在寫入邊界、只拒絕 |
| 5.4 | 提示框狀態 | 兩個付款 VM 的 `showCheckoutFailed`／`showDateWarning`／`dateWarningMessage` 合成 `@Published var alerts: CheckoutAlerts`（值型別，`apply(_:event:)` 依送出結果設定，與 `CheckoutSubmitter` 同檔）；現金付款 VM 未使用的 `errorMessage` 刪除 | 兩份相同的結果處理只留一份 |
| 5.4 | 付款 VM 的時間 | 兩個付款 VM 新增 `var now: () -> Date = Date.init`，送出時傳給 `submit`（原本 `Date()`） | 時間可測，同 5.3b 的 `CheckoutSummaryViewModel.now` |
| 5.4 | `performCheckout` 參數 | `ProductRepository` 改在 `updateDataManagers` 注入（`CashPaymentViewModel.updateDataManagers(ledgerWriter:productRepository:)`、`EPaymentViewModel.updateDataManagers(ledgerWriter:productRepository:qrCodeRepository:)`），`performCheckout()`／`performCheckout(paymentQRCode:defaults:)` 不再收 Repository | MVVM 規則 2：Repository 一律經 `updateDataManagers` |
| 5.4 | 測試 | 新增 `CheckoutSubmitterTests`（9 個：補記帳日期檢查、補記帳在期間內而現在已過仍可寫入、沒補記帳時用現在、兩種付款扣庫存相同、沒有寫入點拒絕且不寫、兩個付款 VM 沒有寫入點時顯示結帳失敗且不寫、付款 VM 成功寫入、日期不在期間顯示日期提示）；`VoidTransactionViewModelTests.testVoidWithoutLedgerWriterFailsAndWritesNothing`（3.1 審查留下的項目）；`testPaymentSnapshotCarriesTheBackdatedDate` | 控制者要求補上沒有寫入點時的拒絕測試 |
| 5.4 | CONVENTIONS MVVM 段落 | MVVM 規則新增第 7 條「`body` 沒有副作用、View 不算資料」；「共用計算元件」表新增 `CheckoutSubmitter`／`CheckoutAlerts`。`pages.md` 沒有新增 View，只在現金付款、電子支付的說明補上送出時的日期提示 | 計畫 Step 4 |
| 6a | `EventRepository`（668）這批只確認 | 第 3 批已拆成 `EventRepository`（288 行）／`LedgerWriter`／`EventDuplicator`，本批沒有改 | 已是目標狀態 |
| 6a | 值型別以 `@Published var categoryEditor` 持有 | `AddEventViewModel` 持有 `categoryEditor`、`discountEditor`（`ViewModel/EventsPage/`），方法名沿用 VM 原本的（`tryAddCategory`、`validateDiscountValue`…），存檔前收進輸入欄的邏輯移成 `commitPendingInput()`／`commitPendingInputs()`；VM 只留需要交易索引或 Repository 的判斷（能否改名、能否刪、刪除影響）與畫面動作 | View 與測試改成 `viewModel.categoryEditor.xxx`，行為不變 |
| 6a | `createAlert` 改成 View 端依 `AlertKind` 產生 `Alert` | `AddEventAlertKind`／`POSAlertKind`／`InventoryAlertKind`（與 VM 同檔），VM 只暴露 `@Published var alert`；原本的 `showAlert`、`alertMessage`、`alertTitle`、`categoryPendingDeletion`／`productPendingDeletion`、`…PendingRestore`、`isDisableAction`、`confirmDeletionAction`／`confirmRestoreAction`／`cancel…Action` 全部改成 `confirmAlert(_:)`（取消不需要動作）；enum 附 `title`／`message`／`categoryId`（`productId`）給測試與 View 讀。管理商品頁「確認視窗關閉後顯示結果」改看 `alert == nil` | 狀態只剩一個 optional，按鈕動作直接帶 id，不會有「待刪除 id 與視窗內容不一致」的組合；標題、內文、按鈕與動作照舊 |
| 6a | 購物車操作 → `POSCart` | `POSCart` 包住既有的 `Cart`（`Model/Domain`），負責增減、庫存佔用檢查、套餐行快照、取消組合、移除失效行、空了清掉取消組合；「無庫存提醒」與套餐可用性判斷留在 VM（要讀商品、類別）。`POSViewModel.cart` 改成唯讀計算屬性 | `Cart` 是定價與可用性共用的資料結構，不改名；`POSCart` 只放操作 |
| 6a | 套餐摘要 → `InventoryBundleSummary` | 是衍生資料，不是編輯狀態：VM 的 `bundleList` 依資料源快照與搜尋字即時建立（商品字典建一次），`fixedBundles`／`comboBundles` 轉給它；VM 的 `bundleSummary(_:)`／`bundleWarning(_:)` 刪除，`InventoryView` 每個區塊建一次 `bundleList` 傳給每一列 | 原本每列的警告各建一次商品字典 |
| 6a | `isInitialized`／`imageChanged` 改由 `original != draft` 判斷 | 兩個旗標直接刪除，不另做比對 | 沒有任何程式讀 `imageChanged`（表單沒有「未儲存變更」提示，存檔一律重新壓縮目前的圖片），屬死碼 |
| 6a | 庫存異動輸入 → `StockChangeEditor` | 一併搬入庫存輸入欄（`quantity`）、位數上限與提示門檻、`isManualStockAllowed`、超賣提示、存檔時要記的異動（`change(productId:timestamp:)`：新增記進貨入庫、編輯記差額）；`stockHintText` 刪除，View 直接用 `addProductStockHint` | 庫存輸入與異動是同一件事；新增與編輯的異動原本在 `save` 兩個分支各組一次 |
| 6a | 改價提醒四份 → `RepriceReminder` | 四份比對後規則一致（編輯既有項目、金額相關欄位不同、場次共用中；場次以存檔後的結束日判斷；刪除套餐只看共用中），收成 `isNeeded(original:saved:eventIsShared:)` 三個多載＋`isNeededAfterDeletingBundle`；「共用中」由 VM 經 `SharedEventRegistry.isShared` 讀好以 `@autoclosure` 傳入（只在有改價時才讀）。提醒的顯示時機（`showsRepriceReminder`、`repriceReminderPending`）留在各 VM | Service 不碰 UserDefaults（CONVENTIONS 放置判斷） |
| 6a | 測試 `testRepriceReminderListsBundlesUsingChangedProduct` | 沒寫這個測試；改寫規則測試（`RepriceReminderRuleTests`：商品／套餐改價、折扣不看順序、只有改價才讀共用狀態、刪除套餐） | 改價提醒不列出受影響的套餐，計畫的測試名描述的行為不存在 |
| 6a | 拆完單檔 ≤ 400 行 | `AddEventViewModel` 483 行、`POSViewModel` 567 行、`InventoryViewModel` 463 行 | 依計畫的拆法拆完；剩下的是同一頁的區塊、驗證與日期規則，再拆就跨到 6b 的 View 拆分或要新增計畫外的型別 |
| 6a | （5.3b 審查帶過來的小修） | `ProductPerformanceViewModel.barFraction(for:)`、`SalesAnalyticsViewModel.dailyBarFraction`／`monthlyBarFraction` 的最大值改在 `report` 設定時算一次（原本每列重算，O(n²)）；`DeviceNameViewModel` 刪掉 `.display` 模式，「收銀裝置：<名稱>」標示改呼叫 `DeviceNameViewModel.savedName()`（不再建一個帶輸入欄與儲存的 VM） | 行為不變 |
| 6b | 複製場次 → `DuplicateEventSheet`＋`DuplicateEventViewModel` | `DuplicateEventViewModel`（`ViewModel/EventsPage/`）由 `EventsView` 以 `@StateObject` 持有並傳給視窗；屬性改名去掉 `duplicate` 前綴（`name`、`startDate`、`endDate`、`dateType`、`endDateRange`、`isConfirmDisabled`，方法 `start`／`nameChanged`／`confirm`／`cancel`），`didSet` 連動與 31 天上限原樣搬過去。`confirm()` 呼叫 `EventDuplicator`，回傳 true 時 `EventsView` 重新載入列表（原本是 `EventsViewModel.duplicateEvent` 內 `load()`）。`EventsViewModel` 不再持有 `EventDuplicator`（`updateDataManagers` 少一個參數），`duplicateEvent(_:…)` 刪除 | 視窗名稱照計畫用 `Sheet` 結尾（同 `DeviceNameRequiredSheet`），所以 `pages.md` 不加一段，改寫在 `EventsView` 那段；原 `DuplicateEventDateTests` 改名 `DuplicateEventViewModelTests` 並補送出／取消／空白名稱測試 |
| 6b | `deleteSelectedEvents` 改一次存檔 | 新增 `EventRepository.deleteEvents(_:now:)`：每個場次照 `SoftDeleteOps.deleteEvent`（類別、商品、套餐標 `deletedWithEvent`），最後存檔一次；任何一個刪不了（找不到、查詢失敗）或存檔失敗就 `rollback`、一個都不刪 | 原本逐筆存檔，中途失敗會留下刪一半的狀態；原本畫面沒有顯示刪除失敗的訊息，現在也沒有（沒有新增文案）。「其中一個找不到就全部不刪」同 `restoreEvents` |
| 6b | `load()` 每場次 `effectiveSummary` 改一次查全部 | 新增 `TransactionRepository.effectiveSummaries(forEventIds:)`：交易與作廢紀錄各一次 `eventId IN` 查詢，依場次分組後各自建 `TransactionVoidIndex`、依 displayDate 排序加總，結果與單場次版本相同（測試逐場次比對）。**查詢失敗時的行為不同**：現在任一查詢失敗就記錄後當成沒有交易，每個場次都顯示 (0, 0)；原本逐場次查，失敗的只有那個場次顯示 0，或交易查到、作廢紀錄沒查到時把已作廢的交易算進去（筆數與金額偏高） | 原本 N 個場次 2N 次查詢 |
| 6b | `POSProductCard`、`POSGridCard`、`OutOfStockBadge`、`POSCheckoutFooter` | 各一個檔（`View/POSPage/`）。卡片只收商品、幣別、是否缺貨、點擊 closure，增減元件由 `POSView` 以 `@ViewBuilder` 傳入（卡片不碰 VM）；`OutOfStockBadge` 含「無庫存」紅標與「庫存: N」兩種狀態（原本兩張卡片重複的就是這整段）；`POSCheckoutFooter` 收折扣清單、選取判斷、提醒、小計、`CartPricing` 與清除／結帳 closure，折扣 chip 區一併搬入 | 畫面不變；`POSView` 521 → 333 行 |
| 6b | `AddEventView` 日期區、類別區、折扣區三個子 View | `AddEventDateSection`、`AddEventCategorySection`、`AddEventDiscountSection`（`View/EventsPage/`）。日期區含類型選擇；類別區含已停用類別；子 View 收 `@Binding`（`CategoryEditor`／`DiscountEditor`／日期欄位）、`FocusState` binding、值與 closure，不持有 VM；新增後游標移回輸入欄的動作隨區塊搬入 | 名稱用 `Section` 結尾（不是 `View`），不算畫面，`pages.md` 不加段落；`AddEventView` 509 → 216 行 |
| 6b | （6a 審查帶過來的小修） | `InventoryViewModel.fixedBundles`／`comboBundles` 改呼叫 `InventoryBundleSummary.listed(_:kind:searchText:)`（static），不再每次存取都建整個摘要與商品字典；`bundleList` 只在 `InventoryView` 畫區塊時建一次 | 輸出相同 |
| 6b | 拆完單檔 ≤ 400 行 | `EventsView` 494 → 416 行 | 剩下的是列表、選取列、各種 sheet／alert 的接線，再拆要新增計畫外的子 View |
| 7.1 | 依 `Data/`、`Service/<領域>/`、`ViewModel/<Page>/`、`Model/` 分 | 另外用到 `Utilities/Helpers/`、`Utilities/Identity/`、`View/Components/`、`View/POSPage/`、`View/ReportsPage/`（排版、互動、金額工具、裝置名稱的測試），資料夾名稱與 `Tilli/` 完全相同；跨好幾頁的 VM 測試（`AddFormLoadTests`、`PageRefreshAfterImportTests`、`ReportsAndMyPageViewLogicTests`）放 `ViewModel/` 根目錄；`OwnershipTests` 放 `Data/Repositories/`（測的是各 Repository 與匯入的擁有者守衛）；共用工具 `SectionFixture`、`InteractionHarness`、`XLSXTestReader` 與 `TilliSmokeTests` 留根目錄 | 照「主要被測對象所在的資料夾」放；規則寫進 `CONVENTIONS.md`「測試規範」與 `CLAUDE.md` |
| 7.1 | `TilliSmokeTests` 用 `#filePath` 推算根目錄 | 從 `#filePath` 往上找第一個含 `Tilli.xcodeproj` 的資料夾；另外斷言找得到 `.swift` 檔（路徑錯時不會變成「沒有檔案所以通過」） | 測試檔放哪一層都適用 |
| 7.1 | （審查帶過來的小修） | `BackupExporter.snapshot(…context:)` 與 `BackupImporter` 收 context 的 `overwrite`／`overwriteEvent`／`mergeEvent`／`localOnlyCounts`／`localOnlyTransactionCount` 改 `private static`，外部一律用實例 API（`AutoBackupScheduler` 與測試改用 `BackupExporter(context:)`／`BackupImporter(context:)`）；`ImportFlowViewModel` 不再收 `exporter`，還原前備份用 `BackupExporter(context: importer.context)` | 讀寫同一個 context 不會被呼叫端拆開 |
| 7.1 | （審查帶過來的小修） | `ReportInput.now` 拿掉 `= Date()` 預設值（Model 不讀時鐘），測試一律傳入固定的 `now`；三個報表 VM 的 `let now = now()` 改名 `current`（`ProductPerformanceViewModel` 同樣寫法一併改） | 避免遮蔽 `now` 屬性 |
| 7.1 | （審查帶過來的小修） | `TransactionRepository.effectiveSummary(forEventId:)` 改呼叫 `effectiveSummaries(forEventIds:)`（唯一實作）；`fetchOne` 的 entity 名稱改用 `type.entity().name`；`BackupExporter` 的套餐排序改用 `sortedForDisplay()`（依場次 id 分組後組內排序，順序與原本相同） | 單一實作 |
| 7.1 | （審查帶過來的小修） | 刪死碼 `TransactionRepository.fetchTransactions(forEventId:dateRange:)` 與 `BundleRepository.updateOrder`（連同只剩它用的 `isEditable(eventId:)`），兩者都沒有正式程式呼叫；刪除只測它的 `RepositorySupportTests.testDateRangeFetchExcludesEndInstant`，`BundleRepositoryTests` 拿掉呼叫 `updateOrder` 的兩行 | 測試總數 968 → 967（搬檔本身前後相同，差的 1 個是刪掉的死碼測試）；半開區間規則仍由 `TransactionIndex` 與 `EventDataSourceTransactionRangeTests` 驗證 |
| 7.1 | （審查帶過來的小修） | DEBUG 種子資料：新增收款碼失敗時記錄並停止、找不到商品時跳過交易，不再強制解包（`Calendar` 日期運算與 `Decimal(string:)` 字面值的解包保留）；測試裡丟掉 `updateEvent`／`deleteEvent` 結果的地方改成斷言；電子支付「沒有寫入元件」測試補斷言 `showDateWarning == false`；`MoneyHelper` 多餘空行、`OwnershipTests` 對齊與重複的兩行賦值 | 外觀整理，行為不變 |
| 7.2 | 確認 `Persistence` 的 `seedSampleData` 預設值 | 開關實際在 `TilliApp.seedSampleData`（`Persistence` 沒有）；目前值 `true`，沒有改。相關說明（`TilliApp` 註解、`SampleDataSeeder` 標頭、`FEATURE_PLAN_V2.md` 測試段落、`folders.md`、啟動循序圖）都寫「Debug 建置、打開才匯入、測完改回 false」，與程式一致 | 預設值由使用者決定 |
| 7.2 | 5.3 Step 3 已勾選 | 改回未勾，註明「手動檢查未執行，待使用者」；其他含手動檢查的步驟（1.4 Step 4、2.4 Step 4）本來就未勾 | 該步驟的手動檢查實際沒做（§4 5.3b 已記錄） |
| 7.2 | 只改文件 | 另外修正程式註解：`ImageProcessor.ImageType`、`ProductModel`／`QRCodeModel`／`UserProfileModel` 的 `imageData` 註解把「200x200px／512x512px」改成「200×200pt／512×512pt（×螢幕倍率）」；`UIGraphicsImageRenderer` 用螢幕倍率輸出，實際像素是點數乘倍率。另修 5 個檔案標頭的檔名（`TransactionRepository`、`TransactionHistoryViewModel`、`InventoryViewModel`、`TransactionModel`、`SummaryItemModel` 原本寫舊名或 `Untitled.swift`）。程式行為不變 | 註解寫錯單位或檔名（CONVENTIONS 檔案標頭規範） |
| 7.2 | `oversold-stock.html` 測試數、「最後更新」 | 規則與 `StockChangeEditor` 一致，6a 已更新成 2026-12-05；這頁沒有測試數區塊，未改 | 內容已是最新 |
| 最終審查 | §1「圖片欄位 `imageData` 開 Allows External Storage」 | 第 2 批只有 `CDBundleEntity.imageData` 開了；最終審查補開 `CDProductEntity`、`CDQRCodeEntity`、`CDUserProfileEntity` 的 `imageData`，四個圖片欄位設定一致（ARCHITECTURE §4 說明欄、§8 記錄） | 照 §1 決策；App 未上架，不做遷移（需刪 App 重裝） |
| 最終審查 | §4 2.2「改價守衛查詢失敗時拒絕」 | 原本只有套餐查詢失敗會拒絕，商品查詢用的是失敗時回傳 `[]` 的 `fetchProducts(forEventId:)`（等於沒有違規、放行）；改用會 throw 的 `fetchProductEntities(forEventId:)`，失敗時回傳 `.failed`、不寫入。新增 `BundleGuardTests.testPriceChangeIsRejectedWhenProductQueryFails`；測試輔助新增 `FetchFailingContext`／`TestStore.makeFetchFailingContainer`（指定的查詢會 throw） | 守衛只准拒絕 |
| 最終審查 | `EventDuplicator` 只靠 VM 擋空白名稱與日期 | `duplicate` 開頭檢查名稱空白與 `EventDateRules.validate`（新場次沒有交易），不合就回傳 nil、不寫入（`DuplicateEventViewModel` 原本就忽略回傳值、照樣重新載入；合法輸入的行為不變）。新增 `EventDuplicatorTests` | 寫入邊界與 `EventRepository.isWritable` 一致 |
| 最終審查 | `ProductLayoutMode` 定義在 `POSViewModel.swift` | 移到 `Data/Local/POSLayoutPreference.swift`（偏好本身的值型別），Data 層不再依賴 ViewModel | 分層方向 Data → Model → Service → ViewModel |
| 最終審查 | 商品表單（場次工作區內）自己查 Repository | `AddNewProductViewModel` 不再收 `TransactionRepository`（刪 `updateDataManagers`、`loadCount`），交易索引與同名檢查用的商品改由 `EventWorkspaceView` 從 `EventDataSource`（`transactionIndex`、`products`）在開表單時傳入，同 `BundleFormView`；`checkDuplicateName()` 不再收 Repository；`save(using:)` 仍收 `ProductRepository` 寫入。兩個參數必填（沒有預設值）。同名檢查的資料改成開表單時的快照（原本按儲存時查 DB）：開表單期間只有匯入會改到商品，差別可忽略 | CLAUDE.md「場次工作區內的資料一律經 `EventDataSource`」 |
| 最終審查 | 個人資料、收款碼存檔失敗仍回傳成功 | `ProfileEditViewModel.saveProfile` 存檔失敗回傳 false、`profile` 不換成沒存進去的內容；`QRCodeEditViewModel.save` 回傳 `add != nil`／`update` 的結果。畫面照舊：失敗時頁面不關（沒有新增錯誤文字） | 寫入方法回傳結果；失敗不能當成功 |
| 最終審查 | 場次設定 sheet 每次重畫都查類別 | `EventsViewModel.categories(for:)` 改成 `startEditing(_:)`：點「編輯」時讀一次存進 `@Published editingCategories`，sheet 只讀這份。`EventsView` 416 → 418 行 | MVVM 規則 7：`body` 不查 Repository |
| 最終審查 | （測試整理） | `ReportTimeRangeTests` 全部改用固定的 `fixedNow`；`ReportTimeRangeSelectorLayoutTests`、`ReportWorkbooksTests` 兩個測試同樣改固定時間；`XCTAssertEqual(range, range)` 換成檢查今天範圍的起點；拿掉關聯時留下的重複賦值（約 40 行，分布在 20 個測試檔）；「從 JSON 拿掉」「原本在 View 裡」等註解改寫成目前行為。其他讀時鐘的測試（`ReportsAndMyPageViewLogicTests`、`SalesAnalyticsViewModelTests`、`ExportFlowTests`、`CheckoutSubmitterTests`、`EventDateRulesTests`）沒有改：要先讓這些 VM 的時間全部可注入 | 跨午夜跑測試不會偶發失敗；其餘需要改 VM，留待之後 |
| 1.1 | 刪 App 重裝、手動走查 | 未執行 | 由實作子代理執行，無法操作實機；請使用者自行確認 |

## 4b. 重構後追加修正（2026-12-07 使用者測試回饋，**全部有結論才實作**）

| # | 項目 | 結論 | 狀態 |
|---|------|------|------|
| 1 | 複製場次天數超過 31 天時靜默不建立 | 改：開始日往前移時結束日縮到 `EventDateRules.maxEndDate`；被拒絕時視窗留著，並顯示新文案提醒：標題「無法複製場次」，內容「多日場次最多 31 天，請調整日期。」（存檔失敗也用同一個） | ✅ eeabfe4 |
| 2 | 成功提示圓角 24（DESIGN.md 只允許 12／16） | 改成 16 | ✅ 431b339 |
| 3 | 交易明細第一次滑到商品績效只滑一半 | 真正原因（使用者切回 `feature/ReportsAndExport` 確認重構前就有）：12-03 效能修正 db8a509 改成「切到哪頁才算哪頁」，用手滑到一半時才算、頁面從空白換成報表，翻頁動畫就停在一半（用點的不會）。改：進報表頁（或範圍、資料改變）時交易明細與正在看的那頁當下算，其他分頁立刻在背景算好；還沒算完就滑過去顯示載入中；匯出按鈕改回畫面畫的時候才判斷 | ✅ 本次（實作差異見下） |
| 4 | 刪除收款碼／類別時列先消失又跳回，再跳確認視窗 | 改：滑動刪除鈕拿掉 `role: .destructive`，改 `.tint(alertRed)`；`QRCodeListView`、`AddEventCategorySection` 兩處 | ✅ c889227 |
| 5 | 5 個測試檔讀系統時間（跨午夜偶發失敗） | 改：測試設 `vm.now` 固定時間；報表頁子 VM 拿報表頁的 `now` | ✅ bd9ed42 |
| 6 | 本文件 §3 打勾 | 改：逐項對照 commit 與測試，只勾實際做完的；手動測試與待使用者決定的維持不勾並註明 | ✅ 本次（§3 勾選） |
| 7 | 合併時檔案裡的套餐沒有照片 → 保留這台原本的照片（商品則跟著檔案清掉） | 改成和商品一樣：採用檔案設定時照片照檔案（沒有就清掉）；同步更新 `docs/html/features/backup.html` | ✅ f091569 |
| 10 | 永久刪除改成硬刪除場次與底下所有資料（含交易），只留極小的刪除紀錄 | 改：<br>・手動永久刪除與刪除滿 30 天（啟動時自動、不另外提醒）都硬刪除場次與底下類別、商品、套餐、交易、作廢、庫存異動<br>・刪除紀錄放新資料表（只有場次 id 與刪除時間），整機備份帶著它<br>・匯入（合併／開檔）遇到已永久刪除的場次要問：標題「這個場次已永久刪除」，內容「要用檔案內容重新匯入嗎？只會有檔案裡的資料。」，按鈕「重新匯入」／「不要」；重新匯入只用檔案內容重建、拿掉刪除紀錄，擁有者照檔案；選「不要」略過，下次匯入同一檔案仍會再問<br>・整機還原：照備份回來，刪除紀錄以備份為準 | ✅ 446d9c1（實作差異見下；需刪 App 重裝） |
| 8 | 匯出 Excel 暫存檔分享完不刪 | 不改 | —（不改） |
| 11 | 個人資料、收款碼存檔失敗時畫面沒有提示 | 改：存檔失敗跳「無法儲存」，內容「請再試一次。」；按確定後留在原畫面，填的內容不動（`showingSaveFailed`） | ✅ 本次 |
| 12 | 付款頁過了場次最後一天午夜就不能結帳 | 不改（使用者 2026-12-07 確認） | —（不改） |
| 13 | 批次刪除場次只要有一個刪不了就全部不刪 | 不改（使用者 2026-12-07 確認） | —（不改） |
| 14 | `seedSampleData` 預設開啟 | 維持（使用者 2026-12-07 確認） | —（不改） |
| 15 | 進已結束場次的查看分析，畫面出現後約 0.2～0.8 秒閃一下（背景預先算好商品績效、銷售分析時，翻頁元件裡的頁面被重畫；交易明細本身只畫一次。推測，未在實機證實） | 已知、暫不修（使用者 2026-12-07：沒有好解方、不影響使用）。可能的方向：進頁面三頁都當下算（交易多時進頁面變慢）、或找出單頁更新牽動整個翻頁元件的原因 | —（不改） |
| 9 | 非正向照片裁切到左上角（`ImageProcessor.centerSquare`） | 不改 | —（不改） |

**實作與結論的差異**（2026-12-07）：

| # | 結論寫的 | 實際做的 | 原因 |
|---|---------|---------|------|
| 3 | 三個子頁報表計算移到背景、計算中顯示載入中 | 進報表頁時沒在看的分頁在背景預先算（`ReportsViewModel.prefetchRemainingTabs`、子頁 `loadDataInBackground`＋世代編號丟掉舊結果）；正在看的那頁與交易明細當下算 | 第一次（0099f30，切頁時才在背景算）與第二次（6bc4e20，回到切頁當下算）都沒對到原因：只要頁面內容在滑到一半時被換掉就會卡。原則是滑過去之前就要算好；`testEnteringTheReportsPagePrecomputesTheOtherTabsInTheBackground`、`testChangingTheRangeRecomputesEveryTabAndDropsStaleResults`、`testSwitchingTabsPublishesOnlyTheTabChange` |
| 5 | 測試設 `vm.now` 固定時間 | 另外 `SectionFixture` 記下建立時的 `startDate`，報表頁測試把它當「現在」 | 共用 fixture 的場次日期也要跟測試的「現在」同一天 |
| 4 | 拿掉 `.destructive` 修好「列先消失又跳回」 | 同結論 | 重構前也用 `.destructive` 卻不會跳；推測（未實際驗證）是重構後清單改放在頁面自己的 ViewModel（收款碼）或拆成子區塊（類別），按刪除記下「準備刪哪一個」時清單跟著重算，碰上系統的移除動畫。使用者 2026-12-07 確認已修好、不追 |
| 審查 | 整機還原 | 還原後備份裡沒有的場次，清掉這台的場次紀錄（`EventPurge.clearLocalRecords`）；有刪除紀錄但這台還有這個場次時不算已永久刪除 | 最終審查小問題 4、5 |
| 第二輪審查 | 背景預先算其他分頁 | 開始背景重算時先清掉那兩頁的舊結果並讓還在算的舊結果作廢（`discardReport()`），改範圍後馬上滑過去看到載入中、不是舊範圍的數字；「最近刪除」確認視窗改用 `presenting:` 取動作；永久刪除測試先等合併完成再驗存檔；`pages.md` 報表頁說明更新 | 第二輪審查（4412727..3974607）重要 1、2 與小問題 3、5、7、8；4（被取代的背景計算仍跑完）、6（其他確認視窗）不改 |
| 審查 | 補測試：存檔失敗全部撤回 | 沒補 | 永久刪除改在背景 context 執行後，測試沒有可注入存檔失敗的地方；為了測試加掛鉤不值得 |
| 10 | 啟動時自動永久刪除（主執行緒） | 手動與滿 30 天都改在背景 context 刪除，畫面用的 context 自動合併；刪完不重讀場次列表（本來就不含已刪除的場次），手動刪除後只重列「最近刪除」 | 審查指出資料多時會卡畫面；使用者 2026-12-07 同意 |
| 10 | （背景刪除後的錯誤） | 「最近刪除」確認視窗的按鈕改成按下當下記下動作，再交給 `RecentlyDeletedViewModel.confirm(_:using:)`；原本稍後執行的工作才去讀 `pendingAction`，但視窗關閉時已清空，導致全部復原／全部刪除／單列復原都沒作用（ecf7b13 引入，使用者手測發現）。測試照「記下動作 → 視窗清空 → 執行」的順序跑 | 使用者 2026-12-07 選維持背景刪除、修讀取時機（不改回手動當下刪） |
| 10 | 選「不要」略過 | 單一場次檔只有一個場次，略過就是關閉匯入視窗、什麼都不寫 | — |
| 10 | 清 `PaymentQRCodePreference`、`SharedEventRegistry` 的場次紀錄 | 另外清 `OwnershipLocalState` 的「自己排過順序」 | 同一類這台的場次紀錄；留著會讓日後重新匯入的場次被當成自己排過、保留這台順序 |
| 10 | — | 寫入邊界：`BackupImporter.overwriteEvent`／`mergeEvent` 沒帶 `reimportPurged: true` 就丟 `BackupError.eventPurged`、不寫入；畫面先問所以一般走不到 | 守衛放在寫入邊界、只拒絕 |
| 10 | — | 硬刪除只有一份實作 `EventPurge`（`Data/CoreData/`），單一場次覆蓋匯入清舊資料也改用它；新增循序圖 `08-permanent-delete.md` | 共用元件只准一份；新的主要流程要有循序圖 |


## 5. 版本記錄

| 日期 | 內容 |
|------|------|
| 2026-12-04 | 建立：逐檔審查結果併入七批 |
| 2026-12-05 | 第 6 批 6a：ViewModel 拆值型別、三頁提醒視窗改 `AlertKind`、`RepriceReminder`；§4 補 6a 差異 |
| 2026-12-05 | 第 6 批 6b：複製場次視窗與 VM、批次刪除一次存檔、場次摘要一次查完、收銀與場次設定拆子 View；第 6 批完成；§4 補 6b 差異 |
| 2026-12-05 | 第 7 批 7.1：測試分資料夾、`TilliSmokeTests` 用 `#filePath`、審查帶過來的小修；§4 補 7.1 差異 |
| 2026-12-05 | 第 7 批 7.2：文件總整理；§3 第 7 批完成；5.3 Step 3 改回未勾（手動檢查待使用者）；§4 補 6b 摘要查詢失敗的行為差異與 7.2 差異 |
| 2026-12-07 | 最終整支分支審查修正：圖片欄位外部儲存、改價守衛查詢失敗拒絕、複製場次寫入邊界、`ProductLayoutMode` 分層、商品表單經 `EventDataSource`、個人資料／收款碼存檔結果、場次設定類別只讀一次、測試固定時鐘與整理、循序圖 01／02 失敗分支、DESIGN.md 過時名稱；§4 補最終審查差異 |
| 2026-12-07 | §4b 重構後追加修正 1–7、10 完成（8、9 不改）；§3 逐項對照 commit 與測試打勾，手動檢查與 `seedSampleData` 維持不勾；§4b 補狀態與實作差異 |
| 2026-12-07 | §4b 第二輪：3 改回重構前寫法（撤回背景計算）；10 改在背景刪除；11 存檔失敗提示；記下 12–14 不改；審查小問題（文件用詞、字串註解、整機還原清場次紀錄、這台還有的場次不算已永久刪除、補測試、MARK 順序） |
| 2026-12-07 | §4b-3 第三次：查到真正原因（12-03 db8a509 切頁才算），改成進報表頁時在背景預先算其他分頁 |
| 2026-12-07 | 最近刪除確認按鈕修正；§4b 補 15（已知閃一下、暫不修）；手動測試全部通過，§3 手動步驟打勾 |
