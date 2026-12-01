# 第 2 批：本機備份、iCloud 自動備份、覆蓋／合併匯入 Implementation Plan

> **歷史文件（2026-12-01 第 2 批完成）**：本計畫是 2026-11-12 的原始實作步驟。之後的合併規則已改為場次擁有者制、管理權固定（沒有刪除確認與復原清單、`updatedAt` 已移除），目前規則以 `docs/superpowers/specs/2026-11-11-local-backup-and-deletion-design.md` 為準，差異見 `docs/plans/FEATURE_PLAN_V2.md` 第 2 批「實作與計畫的差異」。

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 攤商可以匯出 `.tilli` 備份（整個 App 或單一場次＋選定收款碼），自動備份到 iCloud Drive，並在另一台以「覆蓋」或「合併」匯入；合併時別台刪除的資料先問、已刪除場次可選擇復原、超賣與「價格跟目前不同」會提示；共用中的場次改價時提醒重新匯出。

**Architecture:** 三段式：`BackupExporter`（CoreData → `BackupSnapshot`）、`BackupMerger`（**純函式**：兩份 snapshot → 提案＋待決清單 → 依使用者決定產生結果）、`BackupImporter`（結果 → CoreData，**一次存檔**，失敗 rollback）。刪除、復原、重算庫存一律呼叫第 1 批的 `SoftDeleteOps`／`StockRecalculator`，不另寫一份。檔案存取與 iCloud 包在 `BackupStore`（可注入目錄，方便測試）。

**Tech Stack:** Swift / SwiftUI / CoreData / `JSONEncoder`（單一 JSON 檔，圖片為 base64）/ iCloud Documents（ubiquity container）/ `UIApplication.beginBackgroundTask` / XCTest。

**Spec:** `docs/superpowers/specs/2026-11-11-local-backup-and-deletion-design.md`（§7–§9、§12；§7.4、§9.5 為 2026-11-13 新增）

**Branch:** 第 1 批計畫（`docs/superpowers/plans/2026-11-12-remove-firebase-soft-delete.md`）全部完成後，**從 `feature/RemoveFirebaseSync` 開 `feature/LocalBackup`**。本計畫依賴第 1 批的 `deletedAt`、`deletedWithEvent`、`SoftDeleteOps`、`StockRecalculator`、`InventoryLedger`、`DeviceName`、`PaymentQRCodePreference`、多收款碼。**兩批都完成後才一起併入 `develop`**（使用者 2026-11-12 決定；併之前先問使用者）。查看分析與 CSV 改為第 3 批，排在本批之後。

## Global Constraints

- 全部 Global Constraints 同第 1 批計畫（測試先寫、不准自行 commit、`MoneyHelper`、`Localizable.xcstrings`、文件同步、`check_field_classification.py`）。
- 副檔名 **`.tilli`**；格式版本 `BackupCodec.currentFormatVersion = 1`；比 App 新的版本拒絕匯入並提示更新 App。
- 自動備份：**預設關閉**，使用者在「我的」備份區打開「自動備份到 iCloud」才會備份（開關存 `UserDefaults`，關掉不刪已有備份）。打開時：App 切到背景、上次備份後有任何 `updatedAt` 較新、且距上次備份 **≥ 1 小時** 才備份；保留最近 **7** 份；iCloud 不可用時不報錯。
- 任何還原開始前先自動備份目前資料一份（一律本機；自動備份開關打開時也存 iCloud）。
- 單一場次檔：可選覆蓋或合併（覆蓋只取代這個場次，其他場次、收款碼、個人資料不動）；這台已有資料也能覆蓋，覆蓋前確認；保留所有 id；含該場次全部流水帳與匯出時勾選的收款碼（依勾選順序）；不含個人資料。
- 匯入**永不靜默刪除**；收款碼只新增不取代；有交易的商品、類別不列入刪除清單、不自動下架。
- 刪除確認清單：預設全勾，**B 有交易的場次預設不勾**；場次列在清單時其子項不另外列。復原清單：預設全勾。兩份清單都在寫入前決定，取消＝整個不寫入。
- 結帳流程不得被備份或匯入擋住。
- 「共用中的場次」紀錄只存 `UserDefaults`（key 以場次 id 區分），**不寫進場次資料、不進備份**；改價提醒**只提醒、不擋存檔**。
- 價格不一致只比對**新併入**的交易與合併**後**的商品價格；只提示、不改任何資料。

## Review Focus

1. **把自己的備份合併回自己**：不該有任何清單、任何變更（冪等）→ Task 3 加測試。
2. **iCloud 上的備份還沒下載到本機**（`.icloud` 佔位檔）：清單要能顯示，點選時先下載再讀，不能當成壞檔 → Task 5 加測試。
3. **App 尚未開啟時從 LINE／檔案點開 `.tilli`**（冷啟動）：要能進入匯入流程 → Task 6 手動測試＋`onOpenURL` 測試。
4. **合併時正好開著該場次的工作區**：合併後收銀、管理商品要看到新資料，已刪除的商品從購物車列為失效 → Task 4 加測試（合併後發 `localDataDidChange` 通知、`EventDataSource` 重載）。
5. **這台裝置名稱還是預設值時匯入別台檔案**：提醒一次改名（spec §4）→ Task 6 加測試。

---

### Task 1: 備份格式與編解碼

**Files:**
- Create: `Tilli/Service/Backup/BackupSnapshot.swift`、`Tilli/Service/Backup/BackupCodec.swift`
- Modify: `Tilli/Model/Domain/TransactionVoidModel.swift`（加 `Codable`）
- Test: `TilliTests/BackupCodecTests.swift`

**Interfaces:**
- Produces:
  - `enum BackupScope: Codable, Equatable { case full; case event(UUID) }`
  - `struct BackupManifest: Codable, Equatable { var formatVersion: Int; var appVersion: String; var createdAt: Date; var deviceName: String; var scope: BackupScope }`
  - `struct EventRecord`、`CategoryRecord`、`ProductRecord`（`Codable, Equatable`，欄位對應 CoreData：含 `updatedAt`、`deletedAt`、`deletedWithEvent`；`EventRecord` 帶完整 `bundles: [BundleModel]`、`discounts: [DiscountModel]`（含已刪除）；`ProductRecord.imageData: Data?`）。只有 `id`、`updatedAt` 必填，其他用 `decodeIfPresent` 給預設值（字串 `""`、數字 0、Bool `false`、陣列 `[]`、日期必填欄位缺少時用 `updatedAt`）。
  - `struct BackupSnapshot: Codable, Equatable { var manifest: BackupManifest; var events: [EventRecord]; var categories: [CategoryRecord]; var products: [ProductRecord]; var transactions: [TransactionModel]; var voids: [TransactionVoidModel]; var inventoryChanges: [InventoryChangeModel]; var qrCodes: [QRCodeModel]; var profile: UserProfileModel?; var bundleImages: [UUID: Data] }`
  - `enum BackupCodec { static let currentFormatVersion = 1; static let fileExtension = "tilli"; static func encode(_ s: BackupSnapshot) throws -> Data; static func decode(_ data: Data) throws -> BackupSnapshot }`，`enum BackupError: Error, Equatable { case unreadable; case newerFormat(Int); case writeFailed }`。日期用 `.iso8601`（含毫秒，`updatedAt` 比較要精準）。

- [x] **Step 1: 寫失敗的測試**

```swift
func testRoundTripPreservesEverything()          // 含已刪除項、bundleImages、Decimal 價格、毫秒級 updatedAt → decode(encode(s)) == s
func testUnknownFieldsAreIgnored()               // JSON 多一個 "futureField" → 解碼成功
func testMissingOptionalFieldsUseDefaults()      // ProductRecord 只有 id、updatedAt → name == ""、stock == 0、deletedWithEvent == false
func testNewerFormatIsRejected()                 // formatVersion 2 → throws .newerFormat(2)
func testGarbageIsUnreadable()                   // Data("abc".utf8)、截斷的 JSON → throws .unreadable
```

- [x] **Step 2: 跑測試確認失敗** Run: `xcodebuild test -project Tilli.xcodeproj -scheme Tilli -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:TilliTests/BackupCodecTests` Expected: 編譯失敗
- [x] **Step 3: 實作**
- [x] **Step 4: 跑測試** Expected: PASS
- [x] **Step 5: Commit（先問使用者）** `"第 2 批：備份檔格式與編解碼"`

---

### Task 2: 匯出（整個 App／單一場次）

**Files:**
- Create: `Tilli/Data/Backup/BackupExporter.swift`
- Test: `TilliTests/BackupExporterTests.swift`

**Interfaces:**
- Consumes: Task 1 型別；`BundleImageStore.load`（原始檔案 Data，新增 `static func data(for id: UUID) -> Data?` 若沒有）；`DeviceName.current()`。
- Produces: `enum BackupExporter { static func snapshot(scope: BackupScope, qrCodeIds: [UUID] = [], context: NSManagedObjectContext, deviceName: String, appVersion: String, now: Date) throws -> BackupSnapshot }`
  - `.full`：所有 entity（含已刪除）、所有收款碼（含已刪除）、個人資料、所有套餐照片；忽略 `qrCodeIds`。
  - `.event(id)`：該場次＋其類別、商品（含已刪除）、該場次全部交易／作廢／異動、該場次套餐照片、`qrCodeIds` 指定的收款碼**依傳入順序**；`profile == nil`。

- [x] **Step 1: 寫失敗的測試**

```swift
func testFullSnapshotIncludesDeletedAndAllImages()
func testEventSnapshotContainsOnlyThatEventAndItsLedger()   // 另一場次的商品、交易都不在
func testEventSnapshotIncludesSelectedQRCodesInOrder()      // qrCodeIds [C, A] → qrCodes.map(\.id) == [C, A]
func testEventSnapshotWithNoQRCodes()                       // qrCodeIds [] → qrCodes 為空
func testManifest()                                         // scope、deviceName、formatVersion == 1、createdAt == now
func testEveryCoreDataAttributeIsCoveredByBackup() {
    // 逐一走 managedObjectModel 每個 entity 的每個 attribute，確認匯出的 JSON 對應 record 有同名 key
    // （對照表：CDEventEntity→events、CDCategoryEntity→categories、CDProductEntity→products、CDTransactionEntity→transactions、
    //  CDTransactionVoidEntity→voids、CDInventoryChangeEntity→inventoryChanges、CDQRCodeEntity→qrCodes、CDUserProfileEntity→profile；
    //  CoreData 存成 Data 的 JSON 欄位 itemsData/appliedDiscountsData/bundlesData/discountsData 對應 items/appliedDiscounts/bundles/discounts）
    // 漏掉任何一個 → 失敗訊息列出 entity.attribute。之後任何批次新增欄位都會被這個測試擋下。
}
```

- [x] **Step 2–4:** 跑測試確認失敗 → 實作 → PASS
- [x] **Step 5: Commit（先問使用者）** `"第 2 批：備份匯出"`

---

### Task 3: 合併規則（純函式）

**Files:**
- Create: `Tilli/Service/Backup/BackupMerger.swift`
- Test: `TilliTests/BackupMergerTests.swift`

**Interfaces:**
- Consumes: Task 1 型別；`TransactionIndex`（判斷 B 端有沒有交易）。
- Produces:

```swift
enum MergeItemRef: Hashable { case event(UUID), category(UUID), product(UUID), bundle(eventId: UUID, id: UUID), discount(eventId: UUID, id: UUID), qrCode(UUID) }
struct DeletionCandidate: Equatable { let ref: MergeItemRef; let name: String; let eventId: UUID?; let eventName: String?; let localTransactionCount: Int; let defaultSelected: Bool }
struct BlockedDeletion: Equatable { let ref: MergeItemRef; let name: String; let eventName: String }   // B 有交易的商品／類別
struct RestoreCandidate: Equatable { let eventId: UUID; let eventName: String; let restoredElsewhere: Bool; let newTransactionCount: Int }
struct MergeProposal: Equatable {
    let merged: BackupSnapshot              // 套用 §9.1、§9.2 不需詢問的部分後的「B 的完整新狀態」
    let deletions: [DeletionCandidate]
    let blocked: [BlockedDeletion]
    let restores: [RestoreCandidate]
    let newTransactionCount: Int
    let newProductCount: Int
}
struct MergeDecision: Equatable { var delete: Set<MergeItemRef>; var restoreEventIds: Set<UUID> }
struct MergeResult: Equatable {
    let snapshot: BackupSnapshot            // 已套用「保留」（updatedAt = now）
    let deletions: [MergeItemRef]           // 只含 event／category／product，交給 Importer 用 SoftDeleteOps 套用（套餐、折扣、收款碼的刪除 resolve 已直接寫進 snapshot：deletedAt = now、收款碼 imageData = nil，套餐照片 id 列在 deletedBundleImageIds）
    let deletedBundleImageIds: [UUID]       // Importer 存檔成功後刪這些套餐照片檔
    let restoreEventIds: [UUID]             // 交給 Importer 用 SoftDeleteOps.restoreEvent
    let affectedProductIds: Set<UUID>       // 交給 StockRecalculator
}
enum BackupMerger {
    static func propose(local: BackupSnapshot, incoming: BackupSnapshot) -> MergeProposal
    static func resolve(_ p: MergeProposal, local: BackupSnapshot, decision: MergeDecision, now: Date) -> MergeResult
    static func defaultDecision(for p: MergeProposal) -> MergeDecision   // 依 defaultSelected、restores 全勾
}

// spec §9.5：只比對新併入的交易；同場次、同商品、同快照單價合成一列；同價、已刪除商品不列
struct PriceMismatch: Equatable { let eventName: String; let productName: String; let soldPrice: Decimal; let currentPrice: Decimal; let quantity: Int; var difference: Decimal /* (current − sold) × quantity，用 MoneyHelper */ }
enum PriceMismatchFinder {
    static func find(newTransactions: [TransactionModel], products: [ProductModel], eventNames: [UUID: String]) -> [PriceMismatch]
}
```

規則（spec §9，逐條對應測試）：
- 流水帳以 id 聯集，B 已有的不覆蓋。
- 文件類：只在一邊 → 加入（A 的 tombstone 也加入）；兩邊都在、都沒刪 → `updatedAt` 新者勝。
- A 已刪、B 在：若 B 的 `updatedAt` > A 的 `deletedAt` → 保留不問；否則若為商品／類別且 B 有交易 → `blocked`；否則 → `deletions`（場次在 B 有交易時 `defaultSelected = false`，其餘 `true`）。場次列入 `deletions` 時，其子項不另外列入 `deletions`／`blocked`。
- A 在、B 已刪：一律維持刪除；若為**場次**且（A 的 `updatedAt` > B 的 `deletedAt`，或 A 帶來 B 沒有的該場次交易）→ `restores`（兩個原因分別填 `restoredElsewhere`、`newTransactionCount`）。
- 兩邊都刪 → 維持刪除。
- 套餐、折扣在場次 JSON 內逐筆照同樣規則（`bundle`／`discount` ref）。
- 收款碼以 id 合併，永不取代 B 的其他收款碼。個人資料 `updatedAt` 新者勝（單一場次檔沒有個人資料，不動 B 的）。
- `resolve`：未選刪除的 `deletions` 項目在 snapshot 裡 `updatedAt = now`；`affectedProductIds` = 有新異動或被刪除／復原的商品。

- [x] **Step 1: 寫失敗的測試**（每條對應 spec §12.1 的編號）

```swift
func testLedgerUnion_53_54_55()
func testOnlyInIncomingIsAdded_58() / testIncomingTombstoneAddedHidden_59()
func testNewerUpdatedAtWinsBothDirections_60()
func testDeletedElsewhereListedWhenNoLocalTransactions_61()
func testDeletedProductWithLocalTransactionsIsBlocked_62()
func testDeletedEventWithLocalTransactionsDefaultUnchecked_63()
func testDeletedEventWithoutTransactionsDefaultChecked_64()
func testChildrenNotListedWhenEventListed_65()
func testLocalDeletionKeptWhenIncomingIsOlder_66()
func testRestoreCandidateWhenRestoredElsewhere_66b()
func testProductEditedAfterLocalDeleteStaysDeleted_66c()
func testBothDeletedStaysDeleted_67()
func testKeptItemNotAskedAgain_68()                   // resolve 保留 → 再 propose 同一份 incoming → deletions 為空
func testRedeletedElsewhereAskedAgain_69()            // incoming deletedAt 晚於上次保留 → 再列入
func testRestoreCandidateForNewTransactionsIntoDeletedEvent_71()
func testRestoreCandidateListsBothReasonsOnce_71b()
func testBundleAndDiscountMergePerItem_72()
func testQRCodesAddedNeverReplaced_73()
func testProfileNewerWins_74()
func testPriceMismatchListsOldPriceWithDifference_90()  // 60 元 3 件、目前 70 → difference 30；同價不列
func testPriceMismatchSplitsByDistinctOldPrice_91()     // 60、65 → 兩列
func testPriceMismatchIgnoresExistingAndDeleted_92()    // newTransactions 以外不比；已刪除商品不列
func testMergingOwnBackupChangesNothing()            // Review Focus 1：propose(local: s, incoming: s) → 無 deletions/blocked/restores、newTransactionCount 0、merged == s
func testMergingSameFileTwiceIsIdempotent_86()
```

- [x] **Step 2–4:** 跑測試確認失敗 → 實作 → PASS
- [x] **Step 5: Commit（先問使用者）** `"第 2 批：合併規則（純函式）"`

---

### Task 4: 匯入寫入（覆蓋／合併）

**Files:**
- Create: `Tilli/Data/Backup/BackupImporter.swift`
- Modify: `Tilli/Service/EventDataSource.swift`、各頁面 `onAppear` 重載（監聽 `localDataDidChange`）
- Test: `TilliTests/BackupImporterTests.swift`

**Interfaces:**
- Consumes: Task 2 `BackupExporter`、Task 3 `MergeResult`；第 1 批 `SoftDeleteOps`、`StockRecalculator`、`BundleImageStore`、`PaymentQRCodePreference.setLastUsed`。
- Produces:
  - `enum BackupImporter { static func overwrite(with s: BackupSnapshot, context: NSManagedObjectContext) throws; static func overwriteEvent(with s: BackupSnapshot, eventId: UUID, incomingQRCodeIds: [UUID], context: NSManagedObjectContext, now: Date) throws; static func localOnlyTransactionCount(eventId: UUID, comparedWith s: BackupSnapshot, context: NSManagedObjectContext) -> Int  /* 確認視窗用 */; static func applyMerge(_ r: MergeResult, incomingScope: BackupScope, incomingQRCodeIds: [UUID], context: NSManagedObjectContext, now: Date) throws -> [OversoldItem] }`
  - `struct OversoldItem: Equatable { let eventName: String; let productName: String; let count: Int }`（`count` = 超賣件數，正數）
  - `applyMerge` 改回傳 `struct MergeReport: Equatable { let oversold: [OversoldItem]; let priceMismatches: [PriceMismatch] }`（存檔成功後，用 Task 3 `PriceMismatchFinder` 比對本次新併入的交易與合併後的商品）。
  - `incomingScope == .event(id)` 匯入成功後呼叫 `SharedEventRegistry.markShared(id, at: now)`（Task 6b）。
  - `extension Notification.Name { static let localDataDidChange }`：匯入成功後發送；`EventDataSource` 收到就重新載入。
  - 兩個方法都是「全部寫進 context → 一次 `save()`」；任何錯誤 `rollback()` 並 throw `BackupError.writeFailed`；套餐照片檔在存檔成功後才寫入／刪除。
  - `applyMerge`：upsert snapshot 每筆 → `SoftDeleteOps` 套用 `deletions` 與 `restoreEventIds` → `StockRecalculator.recompute(affectedProductIds)` → 回傳 `stock < 0` 的商品。`incomingScope == .event(id)` 且 `incomingQRCodeIds` 非空時，`PaymentQRCodePreference.setLastUsed(incomingQRCodeIds[0], eventId: id)`。
  - `overwrite`：刪除所有 entity 與 `BundleImages/` 後寫入 snapshot（含 tombstone）。
  - `overwriteEvent`：只刪除同 id 場次（含已刪除的）與它的類別、商品、交易、作廢、異動、套餐照片，寫入 snapshot 的這個場次，`StockRecalculator.recompute`；收款碼依 id upsert、不刪；不碰個人資料與其他場次。成功後 `SharedEventRegistry.markShared`、`setLastUsed(incomingQRCodeIds[0])`。同樣一次存檔、失敗全部撤回、套餐照片存檔成功後才寫入／刪除。

- [x] **Step 1: 寫失敗的測試**

```swift
func testOverwriteRoundTripIsIdentical_45_75()   // export(.full) → 另一 container overwrite → 再 export → 除 manifest.createdAt 外相等
func testOverwriteLeavesNothingFromBefore_76()   // 包含 tombstone、套餐照片檔
func testMergeAppliesDeletionsAndRestores_70()
func testMergeRecomputesStockAndReportsOversold() // 兩邊各賣 6、初始 10 → OversoldItem(count: 2)
func testEventOverwriteReplacesOnlyThatEvent_77()      // 其他場次、收款碼、個人資料不變
func testEventOverwriteAddsWhenEventMissing_77b()
func testLocalOnlyTransactionCount_77b()
func testOverwriteAllowedWhenDeviceHasData_77c()
func testFailureRollsBackEverything_78()          // 注入會在 save 失敗的情況（例如寫入違反驗證的 entity）→ context 無變更
func testEventImportSetsLastUsedQRCode_79()
func testImportPostsLocalDataDidChange()          // Review Focus 4
func testMergeReportsPriceMismatchesAfterMerge()  // 合併後價格 70、新交易 60 → MergeReport.priceMismatches 一筆
func testEventImportMarksEventShared_93()         // UserDefaults 有紀錄、場次 updatedAt 不變
```

- [x] **Step 2–4:** 跑測試確認失敗 → 實作 → PASS
- [x] **Step 5: Commit（先問使用者）** `"第 2 批：匯入寫入（覆蓋與合併，一次存檔）"`

---

### Task 5: 備份存放、iCloud 與自動備份

**Files:**
- Create: `Tilli/Data/Backup/BackupStore.swift`、`Tilli/Service/Backup/AutoBackupPolicy.swift`、`Tilli/Data/Backup/AutoBackupScheduler.swift`
- Modify（**Step 5 由使用者在 Xcode 完成，agent 只檢查結果**）: `Tilli/Tilli.entitlements`（iCloud Documents：`com.apple.developer.icloud-container-identifiers`＝`iCloud.com.little.neroli.studio.Tilli`、`com.apple.developer.icloud-services`＝`CloudDocuments`、`com.apple.developer.ubiquity-container-identifiers`）、`Tilli/Info.plist`（`NSUbiquitousContainers` → 該容器 `NSUbiquitousContainerIsDocumentScopePublic = YES`、`NSUbiquitousContainerName = Tilli`、`NSUbiquitousContainerSupportedFolderLevels = None`）、`Tilli/TilliApp.swift`（`scenePhase == .background` 觸發）
- Test: `TilliTests/AutoBackupTests.swift`、`TilliTests/BackupStoreTests.swift`

**Interfaces:**
- Produces:
  - `enum AutoBackupPolicy { static let minInterval: TimeInterval = 3600; static let keepCount = 7; static func shouldBackup(isEnabled: Bool, lastBackupAt: Date?, latestChangeAt: Date?, now: Date) -> Bool }`（`isEnabled == false` 一律 false）
  - `enum AutoBackupSetting { static func isEnabled(defaults:) -> Bool  /* 沒設過 = false */; static func setEnabled(_:defaults:) }`（`UserDefaults`，不進備份）
  - `struct BackupFile: Equatable { let url: URL; let createdAt: Date; let isDownloaded: Bool }`
  - `final class BackupStore { init(directory: URL?, fileManager: FileManager = .default); static func iCloud() -> BackupStore  /* directory nil = iCloud 不可用 */; var isAvailable: Bool; func write(_ data: Data, createdAt: Date) throws -> URL; func list() -> [BackupFile]  /* 新到舊，含未下載的 .icloud 佔位檔 */; func read(_ file: BackupFile) async throws -> Data  /* 未下載時 startDownloadingUbiquitousItem 並等待 */; func prune(keep: Int) }` 檔名 `Tilli-yyyyMMdd-HHmmss.tilli`。另有本機目錄 `Application Support/Backups/`（還原前備份用、iCloud 不可用時也能救回），同一個 class 用不同 `directory` 建立。
  - `AutoBackupScheduler.runIfNeeded(now:)`：開關關閉直接略過；讀 `UserDefaults` 的 `lastAutoBackupAt`、CoreData 所有 entity 的最大 `updatedAt`；`shouldBackup` 為真時在 `beginBackgroundTask` 內 export(.full) → write → prune(7)，成功才更新 `lastAutoBackupAt`。iCloud 不可用直接略過（不拋錯）。
  - 「我的」頁備份區要的狀態：`BackupStatus { isEnabled: Bool; lastBackupAt: Date?; iCloudAvailable: Bool }`（關閉 → 「自動備份已關閉」；打開 → 上次備份時間或「iCloud 未開啟」）。

- [x] **Step 1: 寫失敗的測試**

```swift
func testDisabledByDefaultAndNeverBacksUpWhenOff_80b()   // 沒設過 isEnabled == false；關閉時有新資料也不備份
func testTurningOffKeepsExistingBackups_80b()
func testBacksUpWhenNewerChangeAndIntervalElapsed_80()
func testSkipsWhenNoNewChanges_80()
func testSkipsWithinOneHour_81()                 // 59 分 → false；60 分 → true
func testPruneKeepsNewestSeven_82()              // 寫 8 份 → list().count == 7，最舊的不在
func testUnavailableStoreDoesNotThrow_83()       // BackupStore(directory: nil).isAvailable == false；scheduler 不拋錯
func testListIncludesNotDownloadedPlaceholder()  // Review Focus 2：目錄有 ".Tilli-….tilli.icloud" → isDownloaded false、createdAt 由檔名解析
```

- [x] **Step 2–4:** 跑測試確認失敗 → 實作 → PASS
- [x] **Step 5: ⛔ 停下來，請使用者在 Xcode 設定 iCloud（需要使用者的開發者帳號，agent 不可代做、不可跳過）。** 把下列步驟原樣告訴使用者，等使用者回覆完成後才繼續：
  1. Xcode 打開 `Tilli.xcodeproj` → 左側選 Tilli 專案 → TARGETS 選 **Tilli** → **Signing & Capabilities**
  2. 確認 Team 是你的開發者帳號
  3. 按左上「**+ Capability**」→ 加入 **iCloud**
  4. 在 iCloud 區塊勾 **iCloud Documents**（不要勾 CloudKit）
  5. Containers 按「+」，輸入 `iCloud.com.little.neroli.studio.Tilli` → OK，並確認它被勾選（若出現紅字，按旁邊的重新整理）
  6. 回覆「iCloud 設定好了」
  使用者完成後，agent 確認 `Tilli/Tilli.entitlements` 有 `com.apple.developer.icloud-container-identifiers`、`com.apple.developer.icloud-services`（含 `CloudDocuments`）、`com.apple.developer.ubiquity-container-identifiers`，再在模擬器（已登入 iCloud 的）跑一次自動備份，確認「檔案」App 的 iCloud 雲碟出現 Tilli 資料夾。
- [x] **Step 6: Commit（先問使用者）** `"第 2 批：iCloud 備份存放與自動備份"`

---

### Task 6: 匯出、還原與合併畫面

**Files:**
- Create:
  - `Tilli/ViewModel/MyPage/BackupViewModel.swift`、`Tilli/View/MyPage/BackupView.swift`（「我的」頁備份區進入：「自動備份到 iCloud」開關（預設關）、上次備份時間、iCloud 狀態、「匯出備份」、「從備份還原」清單＋「從檔案選擇」）
  - `Tilli/ViewModel/EventsPage/ExportEventViewModel.swift`、`Tilli/View/EventsPage/ExportEventView.swift`（收款碼勾選清單，預設全勾）
  - `Tilli/ViewModel/MyPage/ImportFlowViewModel.swift`、`Tilli/View/MyPage/ImportFlowView.swift`（步驟：選覆蓋／合併（整個 App 與單一場次都有兩個選項）→ 覆蓋：確認視窗（範圍；單一場次加「這台有 N 筆交易不在檔案裡」）→ 寫入 → 結果；合併：刪除確認清單 → 復原清單 → 寫入 → 結果）
- Modify: `Tilli/Info.plist`（`UTExportedTypeDeclarations`：`com.little.neroli.studio.tilli.backup`，conforms to `public.data`，副檔名 `tilli`；`CFBundleDocumentTypes` 指向它）、`Tilli/TilliApp.swift`（`.onOpenURL` → 開 `ImportFlowView`）、`Tilli/View/MyPage/MyView.swift`、`Tilli/View/EventsPage/EventsView.swift`（場次 ⋯ 選單加「匯出這個場次」）
- Test: `TilliTests/ImportFlowViewModelTests.swift`、`TilliTests/ExportEventViewModelTests.swift`

**Interfaces:**
- Consumes: Task 1–5 全部。
- Produces:
  - `ImportFlowViewModel(data: Data, context:, backupStores:, now: @escaping () -> Date)`，狀態 `enum Step { case chooseMode, confirmDeletions, confirmRestores, finished(ImportSummary), failed(BackupError) }`；`var allowsOverwrite: Bool`（`scope == .full`）；`var deletionGroups: [(eventName: String?, items: [DeletionCandidate])]`（收款碼放最後一組）；`var selectedDeletions`、`var selectedRestores`（初值 `BackupMerger.defaultDecision`）；`func cancel()`（不寫入）；`func commit()`（先寫「還原前備份」到本機與 iCloud，再 overwrite／applyMerge）；`var shouldPromptDeviceName: Bool`（`!DeviceName.isCustomized()`）。
  - `struct ImportSummary { newTransactionCount: Int; newProductCount: Int; oversold: [OversoldItem]; priceMismatches: [PriceMismatch] }`
  - `ExportEventViewModel`：`qrCodes`、`selected: [UUID]`（預設全部、維持清單順序）、`func makeFile() throws -> URL`（暫存目錄，交給分享面板；成功後 `SharedEventRegistry.markShared(eventId, at: now)`）。
- 畫面文字（新 key，中文原文寫在註解）：匯入結果「新增交易 N 筆」「新增商品 N 個」「賣超過庫存」＋「場次・商品　超賣 N 件」＋說明「可能是初始庫存數錯或補貨沒記。到「管理商品」編輯庫存即可修正。」；「價格跟目前不同」＋「場次・商品　以 X 元賣出 N 件（目前 Y 元，差 Z 元）」（負數寫「多收 Z 元」）＋說明「另一台收款時用的是舊價格。交易金額照實際收的記錄，報表不會錯；這裡只是讓你知道差多少。」；刪除清單標題「另一台刪除了這些資料」、說明「勾選的會在這台刪除；沒勾的保留」、有交易場次的警告「這台有 N 筆交易，刪除後畫面上看不到（30 天內可在「最近刪除」復原）」、「這台已有交易，不能刪，只能下架」、按鈕「全部保留」「刪除勾選的 (N)」；復原清單標題「這些場次在這台已刪除」、說明「要復原嗎？」、原因「另一台復原了它」「另一台有 N 筆新交易」、按鈕「復原勾選的 (N)」「都不用」；格式太新「請更新 App 後再匯入」；壞檔「檔案無法讀取」。

- [x] **Step 1: 寫失敗的測試**

```swift
func testEventFileDoesNotAllowOverwrite_77()
func testDeletionGroupsByEventWithQRCodesLast()
func testCancelWritesNothing_71d()
func testCommitWritesPreRestoreBackupFirst_75()     // 兩個 store 都多一份檔
func testUnreadableAndNewerFormatSurfaceAsFailed()  // .failed(.unreadable) / .failed(.newerFormat(2))
func testPromptsDeviceNameWhenNotCustomized()       // Review Focus 5
func testExportEventDefaultsToAllQRCodesInListOrder()
func testExportEventMarksEventShared_93()
func testSummaryCarriesPriceMismatches()
```

- [x] **Step 2–4:** 跑測試確認失敗 → 實作 ViewModel → PASS
- [x] **Step 5: 畫面** 依 `DESIGN.md` 與現有清單樣式實作上列 View；`onOpenURL` 處理 security-scoped URL（`startAccessingSecurityScopedResource`）。
- [x] **Step 6: 文件** — `pages.md` 新增 `BackupView`、`ExportEventView`、`ImportFlowView`；新增 `docs/architecture/sequences/07-backup-merge.md`（匯出 → 傳送 → 匯入 → 清單 → 寫入）。
- [x] **Step 7: 跑全部測試** Expected: PASS
- [x] **Step 8: Commit（先問使用者）** `"第 2 批：備份、還原與合併畫面"`

---

### Task 6b: 共用中的場次：改價提醒（spec §7.4）

**Files:**
- Create: `Tilli/Utilities/SharedEventRegistry.swift`
- Modify: `Tilli/ViewModel/InventoryPage/AddNewProductViewModel.swift`、`Tilli/View/InventoryPage/AddNewProductView.swift`、`Tilli/ViewModel/InventoryPage/BundleFormViewModel.swift` 與其 View、`Tilli/ViewModel/EventsPage/AddEventViewModel.swift` 與其 View（折扣）、`docs/CONVENTIONS.md`（列入共用計算元件）
- Test: `TilliTests/SharedEventRegistryTests.swift`、相關 ViewModel 測試

**Interfaces:**
- Produces:
  - `enum SharedEventRegistry { static func markShared(_ eventId: UUID, at: Date, defaults: UserDefaults = .standard); static func lastSharedAt(_ eventId: UUID, defaults:) -> Date?; static func isShared(_ event: EventModel, today: Date, defaults:) -> Bool }` — `isShared` = 有紀錄且（`endDate == nil` 或 今天 ≤ `endDate` 那天）。只存 `UserDefaults`。
  - 三個 ViewModel 存檔成功後設 `@Published var showsRepriceReminder: Bool`：場次 `isShared` 且這次存檔改了商品單價／套餐價格／折扣（新增、修改、刪除）。改名、改圖、調庫存不觸發。
  - 提示文字（新 key，中文原文寫在註解）：「這個場次已和其他手機共用，對方手機上還是舊價格。要現在重新傳給對方嗎？」按鈕「重新匯出」（開 `ExportEventView`）、「稍後」。

- [x] **Step 1: 寫失敗的測試**

```swift
func testIsSharedOnlyWhenMarkedAndNotEnded_94()   // 沒紀錄 false；有紀錄、endDate nil true；endDate 昨天 false；endDate 今天 true
func testMarkSharedDoesNotTouchEvent_93()         // 場次 updatedAt 不變
func testPriceChangeOnSharedEventShowsReminder_94()
func testRenameOrStockChangeDoesNotShowReminder_94()
func testBundlePriceAndDiscountChangesShowReminder_94()
func testUnsharedEventNeverShowsReminder_94()
```

- [x] **Step 2–4:** 跑測試確認失敗 → 實作 → PASS
- [x] **Step 5: Commit（先問使用者）** `"第 2 批：共用中場次改價提醒"`

---

### Task 7: 幫手來回整合測試、文件、手動測試

**Files:**
- Create: `TilliTests/HelperRoundTripTests.swift`（兩個 in-memory container 模擬兩台）
- Modify: `docs/plans/FEATURE_PLAN_V2.md`（第 2 批表格狀態、「實作與計畫的差異」表、手動測試紀錄）、`PRODUCT.md`（備份段落）、`docs/CONVENTIONS.md`（`BackupMerger` 列入共用計算元件）

- [x] **Step 1: 寫失敗的測試**

```swift
func testHelperImportKeepsIds_84()
func testHelperSalesMergeBackWithoutDuplicates_85()   // 交易數、effectiveSummary 營收、庫存皆正確
func testMergingTwiceIsIdempotent_86()
func testHelperDeletedProductAskedOnceThenKept_87()
func testOwnerDeletedEventThenHelperReturns_88()      // restores 有該場次；勾選 → 交易出現；不勾 → 維持刪除但交易在
func testSecondRoundMergesIntoExistingEvent_89()
func testDoubleVoidRestocksOnce()                     // M13 的自動版
```

- [x] **Step 2–4:** 跑測試確認失敗 → 修正前面 Task 的實作直到 PASS（這組測試不應需要新功能；若需要，回到對應 Task 補測試再修）
- [x] **Step 5: 文件** 更新上列檔案；`python3 scripts/build_docs.py --check` Expected: 通過。
- [ ] **Step 6: 手動測試** 依 spec §12.2 執行 **M6–M16**（兩台實機或兩個模擬器），結果記進 `FEATURE_PLAN_V2.md` 第 2 批。
- [x] **Step 7: Commit（先問使用者）** `"第 2 批：幫手來回整合測試、文件與手動測試紀錄"`

### Task 8: 手動測試回饋：檔名、還原入口、狀態更新、匯出提示（spec §7.1–§7.3、§7.5，使用者 2026-11-24 決定）

**Files:**
- Modify: `Tilli/Extensions/DateFormatter.swift`（`fileTimestamp` 固定 `en_US_POSIX`，CSV 與備份共用）
- Modify: `Tilli/Data/Backup/BackupStore.swift`（`Kind`：auto／before-restore；檔名 §7.5；本機改放 App `Documents/`；拿掉列表、讀取、下載；`prune` 依種類與建立時間，可保護正在匯入的檔）
- Modify: `Tilli/Data/Backup/BackupFileIO.swift`（分享檔名帶時間）
- Modify: `Tilli/Data/Backup/AutoBackupScheduler.swift`（記上次備份檔名、寫完發 `autoBackupDidFinish`）
- Modify: `Tilli/ViewModel/MyPage/BackupViewModel.swift`、`Tilli/View/MyPage/BackupView.swift`（拿掉備份清單；顯示上次備份與上次還原前備份檔名；收到通知與回到前景時更新；匯出成功 alert）
- Modify: `Tilli/ViewModel/MyPage/ImportFlowViewModel.swift`（還原前備份用 before-restore 檔名、記檔名、保護正在匯入的檔）
- Modify: `Tilli/ViewModel/EventsPage/ExportEventViewModel.swift`、`Tilli/View/EventsPage/ExportEventView.swift`（匯出成功 alert）
- Modify: `Tilli/Info.plist`（`UIFileSharingEnabled`、`LSSupportsOpeningDocumentsInPlace` 打開，還原前備份出現在「檔案」App › 我的 iPhone › Tilli）
- Modify: `Tilli/Localizable.xcstrings`、`docs/architecture/pages.md`、`docs/plans/FEATURE_PLAN_V2.md`
- Test: `TilliTests/BackupStoreTests.swift`、`TilliTests/AutoBackupTests.swift`、`TilliTests/BackupViewModelTests.swift`、`TilliTests/ImportFlowViewModelTests.swift`

- [x] **Step 1: 測試**（spec §12.1 的 82、82b–82e）
- [x] **Step 2: 實作** 上列檔案
- [x] **Step 3: 全部測試、`python3 scripts/build_docs.py --check`**
- [x] **Step 4: Commit** `"第 2 批：手動測試回饋：備份檔名用當地時間與種類、還原改從檔案選擇、自動備份後頁面即時更新、匯出成功提示"`
- [ ] **Step 5: 手動測試** 重跑 M6、M7、M8b、M14b（含新增步驟）

### Task 9: 手動測試回饋：還原前備份只存本機、匯出成功提示改 CSV 寫法（spec §7.2、§7.3，使用者 2026-11-25 決定）

**Files:**
- Modify: `Tilli/ViewModel/MyPage/ImportFlowViewModel.swift`（還原前備份不寫 iCloud，`backupStores` 不再需要 iCloud）
- Modify: `Tilli/ViewModel/MyPage/BackupViewModel.swift`、`Tilli/View/MyPage/BackupView.swift`、`Tilli/ViewModel/EventsPage/ExportEventViewModel.swift`、`Tilli/View/EventsPage/ExportEventView.swift`（分享面板回報完成就跳「匯出成功」，拿掉 `onDismiss` 的等待）
- Modify: `docs/architecture/pages.md`、`docs/architecture/sequences/07-backup-merge.md`、`docs/plans/FEATURE_PLAN_V2.md`
- Test: `TilliTests/ImportFlowViewModelTests.swift`、`TilliTests/BackupViewModelTests.swift`

- [x] **Step 1: 測試**（82c、82e）
- [x] **Step 2: 實作** 上列檔案
- [x] **Step 3: 全部測試、`python3 scripts/build_docs.py --check`**
- [x] **Step 4: Commit**
- [ ] **Step 5: 手動測試** 重跑 M7、M14b 第 4–5 步、M8（匯出場次）

### Task 10: 場次擁有者制、整個 App 只能覆蓋、換新手機、移除用不到的欄位（spec §4、§7.1–§7.3、§9.2–§9.7，使用者 2026-11-25 決定）

**Files（主要）:**
- Create: `Tilli/Utilities/DeviceIdentity.swift`（Keychain 裝置 ID）、`Tilli/Utilities/Ownership.swift`（擁有者判斷、可接手清單、這台排過順序的場次）
- Modify: CoreData model（Event、QRCode 加 `ownerDeviceId`、`ownerDeviceName`、`ownerSince`；刪全部 `updatedAt`、Category／UserProfile 的 `createdAt`、InventoryChange 的 `bundleId`）
- Delete: `Tilli/Data/CoreData/UpdatedAtStamp.swift`；`BundleModel`、`DiscountModel` 的 `updatedAt`、`deletedAt`（刪除直接從 JSON 拿掉）
- Modify: `BackupSnapshot`（manifest 加裝置 ID、換機代碼；Record 加擁有者、拿掉 `updatedAt`）、`BackupExporter`、`BackupImporter`（單一場次合併改擁有者規則；收款碼 §9.3b）、`BackupMerger`（只留收款碼排序）、`AutoBackupScheduler`／`AutoBackupPolicy`（比對內容雜湊）
- Modify: `ImportFlowViewModel`、`ImportFlowView`、`ImportFlowSteps`（整個 App 只能覆蓋；拿掉刪除確認、復原清單；結果提示）
- Modify: `BackupViewModel`、`BackupView`（換新手機）、場次列表（來自 X、已交給新手機、改由這台管理、全部接手提示、刪除時還沒傳回的筆數）
- Modify: 場次、商品、套餐、折扣、庫存、收款碼的編輯入口（不是擁有者時拒絕與鎖住）；排序（不是擁有者時記為這台排過）
- Modify: `docs/ARCHITECTURE.md` §4、§5、`docs/CONVENTIONS.md`、`CLAUDE.md`（拿掉 `UpdatedAtStamp`）、`docs/plans/FEATURE_PLAN_V2.md`、`docs/architecture/pages.md`、`docs/architecture/sequences/`
- Test: spec §12.1 的 100–119；調整受影響的既有測試，刪掉 58–74、87 對應的測試

- [x] **Step 1: 欄位與裝置 ID**：model 改欄位、`DeviceIdentity`、拿掉 `UpdatedAtStamp` 與所有 `touch`、套餐折扣改直接刪除；自動備份改比對內容
- [x] **Step 2: 擁有者**：建立時記擁有者、匯出帶擁有者、單一場次合併規則（§9.3、§9.3b）、整個 App 只能覆蓋、匯入流程畫面
- [x] **Step 3: 不是擁有者時的限制**（§9.7）與排序保留
- [x] **Step 4: 換新手機與接手**（§9.6）
- [x] **Step 5: 全部測試、`python3 scripts/check_field_classification.py`、`python3 scripts/build_docs.py --check`、commit**
- [ ] **Step 6: 手動測試** M7、M8、M9、M10、M11、M11b、M16

