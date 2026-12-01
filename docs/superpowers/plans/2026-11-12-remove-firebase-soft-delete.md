# 第 1 批：移除 Firebase、軟刪除、多收款碼 Implementation Plan

> **歷史文件（2026-11-17 第 1 批完成）**：本計畫是原始實作步驟。之後 `updatedAt`／`touch(at:)` 已移除（2026-11-25），有交易的商品可改價、類別刪除改看底下還在的商品、復原場次只救回一起刪的（2026-11-30）；目前規則以 `docs/superpowers/specs/2026-11-11-local-backup-and-deletion-design.md` 為準。

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** App 變成純本機（無登入、無 Firestore），欄位清乾淨，刪除改軟刪除並有「最近刪除」，庫存由異動推導（可超賣），交易記錄收銀裝置與收款碼，收款碼可有多個。

**Architecture:** 沿用現有分層（Data → Model → Service → ViewModel ↔ View）。新增的規則都做成無狀態的共用計算元件（`InventoryLedger`、`RecentlyDeleted`、`PaymentQRCodePreference.resolve`、`DeviceName`），Repository 只負責寫入邊界。軟刪除以 `deletedAt` 欄位＋集中的 `NSPredicate` 實作；場次 JSON 內的套餐、折扣以「存檔時比對差異」標記刪除，呼叫端不用改。

**Tech Stack:** Swift / SwiftUI / CoreData / XCTest；Firebase 只留 Core＋Analytics＋Crashlytics。

**Spec:** `docs/superpowers/specs/2026-11-11-local-backup-and-deletion-design.md`（§3–§6、§10、§12）

**Branch:** `feature/RemoveFirebaseSync`。第 2 批（備份）另一份計畫 `docs/superpowers/plans/2026-11-12-local-backup.md`，在本計畫完成後從本分支開出 `feature/LocalBackup`。**兩批都完成後才一起併入 `develop`**（使用者 2026-11-12 決定），本分支完成時不要併入。

## Global Constraints

- App 尚未上架：CoreData 直接改 model，不做 migration；測試前在模擬器刪 App 重裝。
- **測試先寫**：每個 Task 先寫失敗的測試、跑一次看它失敗，再實作。
- **不准自行 commit**：每個 Commit 步驟都要先問使用者同意（專案規則）。commit 時 pre-commit hook 會重新產生 `docs/architecture/`。
- 金額一律 `MoneyHelper`；使用者可見文字一律 `Localizable.xcstrings`（lowerCamelCase key，上方註解中文原文）。
- 註解只寫目前行為，不寫「以前是…」（改了什麼寫在本文件或 `FEATURE_PLAN_V2.md`）。
- 測試用 `TestStore.makeInMemoryContainer()`、直接建 `CDxxxEntity` 當 fixture；Mock 放 `TilliTests/TestHelpers.swift`；`assertionFailure` 會 trap，純判斷與 assertion 拆開。
- 改 CoreData model 或 `ARCHITECTURE.md` §4 後必跑 `python3 scripts/check_field_classification.py`。
- 新增／刪除畫面要同步 `docs/architecture/pages.md`；改到結帳、作廢、商品存檔、刪除場次、啟動流程要同步 `docs/architecture/sequences/`。
- 「最近刪除」保留天數 **30**；圖片「跟著場次刪」保留 **30 天**；刪除標記永遠保留。
- 收銀裝置預設 `UIDevice.current.model`；異動紀錄／交易明細**只在該場次有兩台以上裝置時**顯示裝置名稱。
- 有交易的商品、類別仍不能刪（既有守衛不變），App 永遠不自動下架。

## Review Focus

1. **刪掉商品後再建同名商品**：「同類別不能同名」的檢查必須忽略已刪除的商品 → Task 5 加測試。
2. **使用者把收銀裝置名稱清空**：空白（含全形空白）視為沒設定，退回預設 → Task 3 加測試。
3. **刪掉被設為預設的收款碼**：電子支付要退回排序第一個，不能顯示空白 → Task 8 加測試。
4. **庫存已是負數時編輯庫存**：從 −2 改成 5，差額 +7、原因清單是「增加」那組 → Task 4 加測試。
5. **已刪除場次的交易出現在跨場次查詢**（`fetchTransactions(for:)`、`fetchTransactionsGroupedByEvent(for:)`）→ Task 5 加測試，必須排除。

---

### Task 0: 刪除 `_Deprecated`

**Files:**
- Delete: `Tilli/_Deprecated/`（13 個不參與編譯的舊檔）
- Modify: `Tilli.xcodeproj/project.pbxproj`（`PBXFileSystemSynchronizedBuildFileExceptionSet` 的 `membershipExceptions` 刪掉 13 行 `_Deprecated/…`，只留 `Info.plist`）、`CLAUDE.md`（刪「`_Deprecated/` 是不參與編譯的舊程式碼…」那句，`docs/archive/` 的說明保留）、`scripts/build_docs.py`（`EXCLUDED_DIRS` 拿掉 `"_Deprecated"`）
- 不改：`docs/ARCHITECTURE.md`、`docs/CONVENTIONS.md` 裡提到 `_Deprecated` 的是歷史紀錄

- [x] **Step 1:** 確認沒有引用：`grep -rn "SessionsView\|EventDetailView\|InventoryTabView\|ProfileView\|TestDataGenerator\|CalendarView\b\|ContentView\|ProductDetailView\|SessionDetailFromCalendar" Tilli TilliTests --include='*.swift' | grep -v _Deprecated` Expected: 沒有輸出（`EventsCalendarView` 等名稱不同的不算）
- [x] **Step 2:** 刪除資料夾與上列設定
- [x] **Step 3:** 建置＋全部測試：`xcodebuild test -project Tilli.xcodeproj -scheme Tilli -destination 'platform=iOS Simulator,name=iPhone 17'` Expected: PASS；`python3 scripts/build_docs.py --check` Expected: 通過
- [x] **Step 4: Commit（先問使用者）** `"刪除 _Deprecated 舊程式碼"`

---

### Task 1: 移除登入與 Firestore，App 直接進主畫面

**Files:**
- Delete: `Tilli/Data/Auth/AuthenticationManager.swift`、`Tilli/View/MyPage/SignInView.swift`、`Tilli/Data/Local/LocalDataManager.swift`、`Tilli/Data/Local/ImageCacheStore.swift`、`Tilli/Utilities/Helpers/NetworkMonitor.swift`、`TilliTests/LocalDataManagerTests.swift`、`functions/`
- Modify: `Tilli/TilliApp.swift`、`Tilli/View/Root/RootTabView.swift`、`Tilli/View/MyPage/MyView.swift`、`Tilli/View/MyPage/ProfileEditView.swift`、`Tilli/ViewModel/MyPage/ProfileEditViewModel.swift`、`Tilli/View/MyPage/TilliProSheetView.swift`、`Tilli/Data/Repositories/UserRepository.swift`、`Tilli/Model/Domain/UserProfileModel.swift`、`Tilli/View/Components/EntityImageView.swift`、`Tilli/Data/Repositories/{Event,Product,QRCode}Repository.swift`、`Tilli/Info.plist`、`Tilli/Tilli.entitlements`、`Tilli.xcodeproj/project.pbxproj`
- Test: `TilliTests/TilliSmokeTests.swift`

**Interfaces:**
- Produces: `UserRepository`（純本機）：`func loadProfile() -> UserProfileModel?`、`func saveProfile(_ profile: UserProfileModel)`。`UserProfileModel` 只剩 `id: UUID`、`name: String`、`imageData: Data?`、`createdAt: Date`、`updatedAt: Date`。`EntityImageView` 不再有 `imageURL` 參數。
- 個人資料改由「我的」頁的 ViewModel（`ProfileEditViewModel`）讀寫，不再有 `AuthenticationManager` environment object。

- [x] **Step 1: 寫失敗的測試** — 在 `TilliSmokeTests` 加：

```swift
func testUserRepositorySavesAndLoadsProfileLocally() {
    let repo = UserRepository(container: TestStore.makeInMemoryContainer())
    XCTAssertNil(repo.loadProfile())
    let profile = UserProfileModel(id: UUID(), name: "小美", imageData: nil, createdAt: Date(), updatedAt: Date())
    repo.saveProfile(profile)
    XCTAssertEqual(repo.loadProfile()?.name, "小美")
}

func testSourceHasNoFirebaseSyncImports() throws {
    // 掃描 Tilli/ 下所有 .swift（不含 _Deprecated），不可出現這些 import
    let banned = ["import FirebaseAuth", "import FirebaseFirestore", "import FirebaseFunctions",
                  "import FirebaseStorage", "import GoogleSignIn", "import Alamofire", "import Kingfisher"]
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Tilli")
    let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)!
        .compactMap { $0 as? URL }
        .filter { $0.pathExtension == "swift" && !$0.path.contains("_Deprecated") }
    for file in files {
        let text = try String(contentsOf: file, encoding: .utf8)
        for b in banned { XCTAssertFalse(text.contains(b), "\(file.lastPathComponent) 還有 \(b)") }
    }
}
```

- [x] **Step 2: 跑測試確認失敗**
Run: `xcodebuild test -project Tilli.xcodeproj -scheme Tilli -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:TilliTests/TilliSmokeTests`
Expected: 編譯失敗（`loadProfile` 不存在）

- [x] **Step 3: 移除登入**
- 刪除上列檔案。`TilliApp`：拿掉 `AuthenticationManager`、裝置衝突 alert、`scenePhase` 的 `checkDeviceId`；保留 `FirebaseApp.configure()`。
- `RootTabView`：拿掉 loading／`needsSetup` 全螢幕建立個人資料，直接顯示場次列表。
- `MyView`：拿掉登入提示、登入、登出、刪除帳號、`signOutSection`、未同步警告；會員狀態列暫時只顯示 Free/Pro 的 Debug 切換（`TilliProSheetView` 改讀本機 `@AppStorage("debugIsPro")`，第 4 批換 StoreKit）。
- 3 個 Repository 的 `Auth.auth().currentUser?.uid ?? UserProfileModel.guestUserId` 先改成固定字串 `"local"`（Task 2 會連同 `userId` 欄位一起刪）。
- `EntityImageView`：刪 `imageURL`、`entityId`、`entityType` 參數與 `KFImage` 分支，只吃 `imageData`；更新所有呼叫端。
- `Info.plist` 刪 Google 的 `CFBundleURLTypes`；`Tilli.entitlements` 刪 `com.apple.developer.applesignin`。
- `project.pbxproj`：移除 package products FirebaseAuth、FirebaseFirestore、FirebaseStorage、FirebaseFunctions、GoogleSignIn、GoogleSignInSwift、Alamofire、Kingfisher（`XCSwiftPackageProductDependency`、target 的 `packageProductDependencies`、Frameworks build phase 三處都要刪），以及 GoogleSignIn-iOS、Alamofire、Kingfisher 三個 `XCRemoteSwiftPackageReference`。保留 firebase-ios-sdk 與 FirebaseAnalytics。
- 刪除 `functions/` 資料夾。
- 清掉跟登入相關、已不再使用的 `Localizable.xcstrings` key（`mySignIn`、`mySignOut`、`myDeleteAccount*`、`deviceConflict*`、`auth*`、`mySignOutDataLossMessage`、`myNotLoggedIn`、`myLoginHint`）。

- [x] **Step 4: 加 Crashlytics**
- `project.pbxproj`：同一個 firebase-ios-sdk package 加 product `FirebaseCrashlytics` 到 Tilli target。
- 新增 Run Script build phase（放在最後）：`"${BUILD_DIR%/Build/*}/SourcePackages/checkouts/firebase-ios-sdk/Crashlytics/run"`，Input Files：`${DWARF_DSYM_FOLDER_PATH}/${DWARF_DSYM_FILE_NAME}`、`${DWARF_DSYM_FOLDER_PATH}/${DWARF_DSYM_FILE_NAME}/Contents/Resources/DWARF/${PRODUCT_NAME}`、`${DWARF_DSYM_FOLDER_PATH}/${DWARF_DSYM_FILE_NAME}/Contents/Info.plist`、`$(TARGET_BUILD_DIR)/$(UNLOCALIZED_RESOURCES_FOLDER_PATH)/GoogleService-Info.plist`、`$(TARGET_BUILD_DIR)/$(EXECUTABLE_PATH)`。
- Debug 與 Release 的 `DEBUG_INFORMATION_FORMAT` 設 `dwarf-with-dsym`。

- [x] **Step 5: 跑全部測試**
Run: `xcodebuild test -project Tilli.xcodeproj -scheme Tilli -destination 'platform=iOS Simulator,name=iPhone 17'`
Expected: 全部 PASS（`LocalDataManagerTests` 已刪除）

- [x] **Step 6: 文件**
`docs/architecture/pages.md`：刪 `SignInView` 段落、更新 `RootTabView`、`MyView`、`ProfileEditView`；`docs/architecture/sequences/06-app-launch.md` 改成無登入版本。跑 `python3 scripts/build_docs.py --check`，Expected: 無錯誤。

- [x] **Step 7: Commit（先問使用者）**
`git commit -m "第 1 批：移除登入、Firestore、Functions 與相關套件，加入 Crashlytics"`

---

### Task 2: 欄位清理、`touch(at:)` 取代 `markPendingSync`

**Files:**
- Modify: `Tilli/Data/CoreData/Tilli.xcdatamodeld/Tilli.xcdatamodel/contents`、`Tilli/Data/CoreData/Entities/*+CoreDataProperties.swift`、各 `+CoreDataClass.swift` 的 `update(from:)`／`toModel()`、`Tilli/Model/Domain/*.swift`、所有呼叫 `markPendingSync` 的檔案（25 處）
- Delete: `Tilli/Data/CoreData/PendingSyncStamp.swift`、`Tilli/Data/CoreData/SyncStatus.swift`
- Create: `Tilli/Data/CoreData/UpdatedAtStamp.swift`
- Test: rename `TilliTests/PendingSyncStampTests.swift` → `TilliTests/UpdatedAtStampTests.swift`
- Docs: `docs/ARCHITECTURE.md` §4、§5

**Interfaces:**
- Produces: `extension NSManagedObject { func touch(at date: Date = Date()) }`（設定 `updatedAt`；entity 沒有 `updatedAt` 時 `assertionFailure`，判斷抽成 `static func hasUpdatedAt(_ entity: NSEntityDescription) -> Bool` 供測試）。
- CoreData 欄位最終狀態（後續 Task 依賴）：

| Entity | 刪除 | 新增 |
|---|---|---|
| 全部 8 個 | `syncStatus` | — |
| Event、Category、Product、QRCode | `userId` | `deletedAt: Date?` |
| Category、Product | — | `deletedWithEvent: Bool = NO` |
| Product、QRCode | `imageURL` | — |
| QRCode | — | `name: String = ""`、`sortOrder: Int16 = 0`；`imageData` 改 optional |
| Transaction | `userId` | `deviceName: String = ""`、`paymentQRCodeId: UUID?`、`paymentQRCodeName: String?` |
| TransactionVoid | `userId` | `deviceName: String = ""` |
| InventoryChange | `userId` | `deviceName: String = ""`、`voidId: UUID?` |
| UserProfile | `uid`、`email`、`photoURL`、`provider`、`accountStatus`、`membership`、`expiryDate`、`currentDeviceId` | `id: UUID` |

- 關聯刪除規則：Event→categories、Category→products、Event→inventoryChanges、Product→inventoryChanges 全部改 **Nullify**。
- Domain model 對應：`ProductModel`、`BundleModel` 刪 `imageURL`；`CategoryModel`、`InventoryChangeModel` 的 `eventId` 註解改成「所屬場次」；`InventoryChangeModel` 加 `deviceName: String = ""`、`voidId: UUID? = nil`；`TransactionModel` 加 `deviceName: String = ""`、`paymentQRCodeId: UUID? = nil`、`paymentQRCodeName: String? = nil`；`TransactionVoidModel` 加 `deviceName: String`（init 參數預設 `""`）；`EventModel` 加 `deletedAt: Date? = nil`；`QRCodeModel` 見 Task 8。

- [x] **Step 1: 寫失敗的測試** — `UpdatedAtStampTests`：

```swift
func testTouchSetsUpdatedAt() {
    let ctx = TestStore.makeInMemoryContainer().viewContext
    let p = CDProductEntity(context: ctx)
    let t = Date(timeIntervalSince1970: 1_000)
    p.touch(at: t)
    XCTAssertEqual(p.updatedAt, t)
}

func testEveryEntityHasUpdatedAtAndNoSyncStatus() {
    let model = TestStore.makeInMemoryContainer().managedObjectModel
    for e in model.entities {
        XCTAssertTrue(NSManagedObject.hasUpdatedAt(e), e.name ?? "")
        XCTAssertNil(e.attributesByName["syncStatus"], e.name ?? "")
        XCTAssertNil(e.attributesByName["userId"], e.name ?? "")
    }
}
```

- [x] **Step 2: 跑測試確認失敗**（`-only-testing:TilliTests/UpdatedAtStampTests`）Expected: 編譯失敗

- [x] **Step 3: 依上表改 model、entity 屬性檔、domain model、`update(from:)`／`toModel()`；建立 `UpdatedAtStamp.swift`；全專案 `markPendingSync(` → `touch(`；刪除所有 `TODO: [SYNC-PENDING]` 註解、「同步到 Firestore」註解，以及只為 enqueue 存在的變數（`savedModel`、`changeModels`、`deletedChangeIds`、`newEventId`、`updatedModels`、`CategoryChanges` 結構與回傳值）；刪 `EventRepository.debugAllTransactions`、`debugTransactionStatus` 及呼叫。Repository 的 `userId` 參數先暫時移除（Task 3 換成 `deviceName`）。更新 `TestHelpers.swift` 的 mock（刪 `imageURL` 參數）。

- [x] **Step 4: 跑全部測試** Expected: 全部 PASS

- [x] **Step 5: 文件** — `ARCHITECTURE.md` §4、§5 依上表更新（`BundleModel` 的 `updatedAt`、`deletedAt`、`imageUpdatedAt` 在 Task 6 再加）。Run: `python3 scripts/check_field_classification.py` Expected: 通過。

- [x] **Step 6: Commit（先問使用者）** `"第 1 批：刪除雲端預留欄位與 syncStatus，touch(at:) 取代 markPendingSync"`

---

### Task 3: 收銀裝置名稱

**Files:**
- Create: `Tilli/Utilities/DeviceName.swift`、`Tilli/View/MyPage/DeviceNameEditView.swift`
- Modify: `Tilli/Data/Repositories/EventRepository.swift`（`recordCheckout`、`recordVoid`、`duplicateEvent`）、`Tilli/Data/Repositories/ProductRepository.swift`（`addProduct`、`updateProduct`）、`Tilli/Data/Repositories/InventoryChangeRepository.swift`（`insertChange`）、`Tilli/View/MyPage/MyView.swift`、`Tilli/ViewModel/ReportsPage/TransactionDetailViewModel.swift`、`Tilli/View/ReportsPage/TransactionDetailView.swift`
- Test: `TilliTests/DeviceNameTests.swift`、`TilliTests/AtomicLedgerWriteTests.swift`

**Interfaces:**
- Produces:
  - `enum DeviceName { static let defaultsKey = "deviceName"; static func current(defaults: UserDefaults = .standard, model: String = UIDevice.current.model) -> String; static func set(_ name: String, defaults: UserDefaults = .standard); static func isCustomized(defaults: UserDefaults = .standard) -> Bool }` — `set` 去頭尾空白（含全形）後為空就移除 key。
  - `static func showsDeviceNames(_ names: [String]) -> Bool`（放 `DeviceName`）：非空且相異名稱 ≥ 2 時 true。
  - Repository 寫入參數一律 `deviceName: String = DeviceName.current()`（取代 `userId`）；`InventoryChangeRepository.insertChange(_:event:product:deviceName:at:in:)`。

- [x] **Step 1: 寫失敗的測試**

```swift
// DeviceNameTests
func testDefaultsToDeviceModel() {
    let d = UserDefaults(suiteName: #function)!; d.removePersistentDomain(forName: #function)
    XCTAssertEqual(DeviceName.current(defaults: d, model: "iPhone"), "iPhone")
    XCTAssertFalse(DeviceName.isCustomized(defaults: d))
}
func testBlankNameFallsBackToDefault() {   // Review Focus 2
    let d = UserDefaults(suiteName: #function)!; d.removePersistentDomain(forName: #function)
    DeviceName.set("小美的 iPhone", defaults: d)
    DeviceName.set(" 　 ", defaults: d)
    XCTAssertEqual(DeviceName.current(defaults: d, model: "iPad"), "iPad")
}
func testShowsDeviceNamesOnlyWithTwoOrMore() {
    XCTAssertFalse(DeviceName.showsDeviceNames(["A", "A", ""]))
    XCTAssertTrue(DeviceName.showsDeviceNames(["A", "B"]))
}

// AtomicLedgerWriteTests（沿用既有 fixture）
func testCheckoutRecordsDeviceNameOnTransactionAndChanges()   // recordCheckout(..., deviceName: "主機") → 交易與每筆異動 deviceName == "主機"
func testVoidRecordsDeviceNameOnVoidAndRestockChanges()       // recordVoid(..., deviceName: "幫手") → 作廢紀錄與回流異動 deviceName == "幫手"
func testOldTransactionKeepsDeviceNameAfterRename()           // 寫入後 DeviceName.set 改名，重讀交易仍是舊名
```

- [x] **Step 2: 跑測試確認失敗** Expected: 編譯失敗
- [x] **Step 3: 實作 `DeviceName`；把 Repository 的 `userId` 參數換成 `deviceName`，寫入 entity 與 model（`TransactionModel`、`TransactionVoidModel`、`InventoryChangeModel`）。**
- [x] **Step 4: UI** — `MyView` 加一列「收銀裝置名稱」→ `DeviceNameEditView`（TextField＋說明「交易會記下是哪台手機收的」，存檔呼叫 `DeviceName.set`）。`TransactionDetailViewModel` 加 `showsDeviceName: Bool`（用同場次全部交易的 `deviceName` 呼叫 `DeviceName.showsDeviceNames`），View 加一列「收銀裝置」。新 key：`myDeviceName`、`deviceNameEditHint`、`transactionDetailDevice`。
- [x] **Step 5: 跑全部測試** Expected: PASS
- [x] **Step 6: 文件** — `pages.md` 新增 `DeviceNameEditView`；`sequences/01-checkout.md`、`02-void-transaction.md` 加上寫入 `deviceName`。
- [x] **Step 7: Commit（先問使用者）** `"第 1 批：交易、作廢、庫存異動記錄收銀裝置名稱"`

---

### Task 4: 庫存由異動推導、超賣畫面

**Files:**
- Create: `Tilli/Service/InventoryLedger.swift`
- Modify: `Tilli/Service/VoidRecorder.swift`、`Tilli/Data/Repositories/EventRepository.swift`（`insertLedgerChanges` 拿掉 `max(…, 0)`；新增 `recomputeStock`）、`Tilli/ViewModel/InventoryPage/InventoryViewModel.swift`、`Tilli/View/InventoryPage/InventoryProductCard.swift`、`Tilli/ViewModel/InventoryPage/AddNewProductViewModel.swift`、`Tilli/View/InventoryPage/AddNewProductView.swift`、`docs/CONVENTIONS.md`（共用計算元件清單）
- Test: `TilliTests/InventoryLedgerTests.swift`、`TilliTests/VoidRecorderTests.swift`

**Interfaces:**
- Produces:
  - `enum InventoryLedger { static func stock(changes: [InventoryChangeModel], voidIndex: TransactionVoidIndex) -> [UUID: Int] }` — 依商品加總；`.voidRestock` 只有在 `voidId == voidIndex.voidRecord(for: transactionId)?.id` 時計入（`voidId` 為 nil 的回流照計，相容單機）。
  - `VoidRecorder.makeRecord` 產生的回流異動 `voidId = voidModel.id`。
  - `enum StockRecalculator { static func recompute(productIds: Set<UUID>, in context: NSManagedObjectContext) }`（`Tilli/Data/CoreData/StockRecalculator.swift`，**不存檔**）：讀這些商品所屬場次的異動與作廢，用 `InventoryLedger` 重算並寫回 `stock`、`touch`。`EventRepository.recomputeStock(productIds:) -> Bool` 包一層並存檔。第 2 批合併與 Task 7 復原都用 `StockRecalculator`，讓它們能跟其他寫入同一次存檔。
  - `InventoryProductItem.isOversold: Bool`（`currentStock < 0`）、`oversoldCount: Int`（`-currentStock`）；`CONVENTIONS.md` 加「庫存一律由 `InventoryLedger` 推導」。

- [x] **Step 1: 寫失敗的測試**

```swift
// InventoryLedgerTests
func testStockIsSumOfChanges()                       // +10, -3, -2 → 5
func testOversoldStockIsNegativeNotClamped()         // +10, -6, -6 → -2
func testOnlyEffectiveVoidRestockCounts() {
    // 交易 T 售出 -1；兩筆作廢 v1(voidedAt 1000)、v2(2000)，各有一筆 +1 回流（voidId 分別 v1、v2）
    // 期望：stock == 初始 10（只回補一次）
}
func testEffectiveVoidWithoutRestockDoesNotRestock() // v1(最早, restocked false 無回流)、v2 有回流 → 不回補
// VoidRecorderTests
func testRestockChangesCarryVoidId()                 // record.inventoryChanges.allSatisfy { $0.voidId == record.void.id }
// 既有 AtomicLedgerWriteTests 增加
func testCheckoutCanDriveStockNegative()            // stock 1，結帳 3 → stock == -2（不夾 0）
// AddNewProductViewModel 測試（Review Focus 4）
func testEditingNegativeStockComputesPositiveDelta() // originalStock -2，quantity "5" → stockDelta 7、availableReasons == [.purchase, .returnIn, .adjustment]
```

- [x] **Step 2: 跑測試確認失敗**
- [x] **Step 3: 實作 `InventoryLedger`、`voidId`、移除夾 0、`StockRecalculator`＋`recomputeStock`；`AddNewProductViewModel` 讓庫存欄位接受原本的負數初值（輸入框顯示 `-2`，可改成非負數）。**
- [x] **Step 4: 超賣畫面（spec §5.5）** — `InventoryProductCard`：`isOversold` 時收合顯示紅色「⚠︎ 超賣 N 件」（key `inventoryOversoldBadge`：「超賣 %lld 件」），展開狀態標籤顯示「超賣」（`inventoryChangeOversold`），大數字照實顯示負數。異動紀錄每列在 `InventoryViewModel.showsDeviceNames`（`DeviceName.showsDeviceNames(該場次異動的 deviceName)`）為 true 時顯示裝置名稱。CSV 庫存摘要狀態欄超賣時寫 `csvOversold`（「超賣」）。編輯商品的庫存區顯示「原本 −2」。POS 不改（`isOutOfStock` 已是 `stock <= 0`，補一個 `testNegativeStockIsOutOfStock`）。
- [x] **Step 5: 跑全部測試** Expected: PASS
- [x] **Step 6: Commit（先問使用者）** `"第 1 批：庫存由異動推導、可超賣，重複作廢只回補一次"`

---

### Task 5: 場次、類別、商品軟刪除

**Files:**
- Create: `Tilli/Data/CoreData/SoftDelete.swift`（`SoftDelete` 與 `SoftDeleteOps`）
- Modify: `Tilli/Data/Repositories/EventRepository.swift`（`fetchEvents`、`fetchEvent`、`deleteEvent`、`updateCategoriesForEvent`、`duplicateEvent` 只複製未刪除的）、`Tilli/Data/Repositories/ProductRepository.swift`（`deleteProduct`、所有 fetch）、`Tilli/Data/Repositories/InventoryChangeRepository.swift`（刪 `deleteChanges(forProductId:)`、`deleteChanges(forProductIds:)`）、`Tilli/Data/Repositories/TransactionRepository.swift`（跨場次查詢）、`Tilli/Model/Domain/EventModel.swift`、`CategoryModel.swift`（`init(entity:)` 排除已刪除子項）、`Tilli/ViewModel/InventoryPage/AddNewProductViewModel.swift`（同名檢查）、`Tilli/ViewModel/EventsPage/EventsViewModel.swift`
- Test: `TilliTests/SoftDeleteTests.swift`、更新 `ProductDeletionGuardTests.swift`、`CategoryDeletionBundleGuardTests.swift`

**Interfaces:**
- Produces:
  - `enum SoftDelete { static let notDeleted = NSPredicate(format: "deletedAt == nil"); static func and(_ p: NSPredicate) -> NSPredicate }`。
  - `enum SoftDeleteOps`（**都不存檔**，只改 context；Repository 包一層後存檔；第 2 批合併直接呼叫以便整批一次存檔）：`static func deleteEvent(_ eventId: UUID, now: Date, in context: NSManagedObjectContext) -> Bool`、`static func deleteCategory(_ entity: CDCategoryEntity, now: Date)`、`static func deleteProduct(_ entity: CDProductEntity, now: Date)`（只標記＋清圖，不含守衛；守衛留在 Repository）。
  - `EventRepository.deleteEvent(_ eventId: UUID, now: Date = Date())`：場次 `deletedAt = now`；底下**尚未刪除**的類別、商品 `deletedAt = now`、`deletedWithEvent = true`；全部 `touch(at: now)`；不刪圖片、不刪套餐照片檔；交易、異動、作廢不動。
  - 類別移除（`updateCategoriesForEvent`）：類別與其未刪除商品 `deletedAt = now`（`deletedWithEvent = false`）。守衛不變。
  - `ProductRepository.deleteProduct(_:now:)`：守衛不變；成功時 `deletedAt = now`、`imageData = nil`、`touch`；異動保留。
  - 所有讀取（場次、類別、商品、`EventDataSource` 經 Repository 取得的資料、`TransactionRepository.fetchTransactions(for:)`／`fetchTransactionsGroupedByEvent(for:)` 以 `event.deletedAt == nil` 過濾）排除已刪除。

- [x] **Step 1: 寫失敗的測試**（`SoftDeleteTests`，fixture 直接建 entity）

```swift
func testDeleteProductKeepsInventoryChanges()           // 刪後 deletedAt != nil、異動筆數不變、imageData == nil
func testDeleteCategorySoftDeletesItsProducts()         // 類別與商品 deletedAt != nil，deletedWithEvent == false
func testDeleteEventMarksChildrenDeletedWithEvent()     // 場次、類別、商品 deletedAt == now；類別商品 deletedWithEvent == true；之前已單獨刪的商品 deletedWithEvent 仍 false
func testDeleteEventWithTransactionsIsAllowedAndKeepsLedger() // 交易、作廢、異動筆數不變
func testDeleteEventKeepsProductImages()                // imageData 仍在
func testProductWithTransactionStillCannotBeDeleted()   // 回 .failed，deletedAt == nil，isDisabled == false
func testDeletedItemsHiddenFromReads()                  // fetchEvents、fetchProducts(forEventId:)、fetchProducts(forCategoryId:)、EventModel.categories 都不含已刪除
func testCrossEventTransactionQueriesExcludeDeletedEvents() // Review Focus 5：fetchTransactions(for:) 與 fetchTransactionsGroupedByEvent(for:) 不含已刪除場次的交易
func testSameNameAllowedAfterProductDeleted()           // Review Focus 1：刪「抹茶」後，同類別新增「抹茶」通過同名檢查
func testDuplicateEventSkipsDeletedItems()              // 複製場次不帶已刪除類別、商品
func testGuardsIgnoreDeletedProductsAndBundles()       // 已刪除的商品不擋類別刪除；已刪除的套餐不擋商品刪除／改價
```

- [x] **Step 2: 跑測試確認失敗**
- [x] **Step 3: 實作**（套用 `SoftDelete.notDeleted` 到所有 fetch；`EventModel.init(entity:)` 帶出 `deletedAt` 並過濾子項；`BundleValidator`／`TransactionIndex` 的呼叫端只拿未刪除的商品）
- [x] **Step 4: 跑全部測試** Expected: PASS（既有守衛測試照舊通過）
- [x] **Step 5: 文件** — `sequences/05-delete-event.md` 改成軟刪除；`sequences/03-save-product.md` 若涉及刪除一併更新；`FEATURE_PLAN_V2.md` §2.2 表格標註已改軟刪除。
- [x] **Step 6: Commit（先問使用者）** `"第 1 批：場次、類別、商品改為軟刪除，異動不再連帶刪除"`

---

### Task 6: 套餐、折扣軟刪除與套餐照片即時更新

**Files:**
- Modify: `Tilli/Model/Domain/BundleModel.swift`、`Tilli/Model/Domain/DiscountModel.swift`、`Tilli/Data/Repositories/EventRepository.swift`（`saveBundles`、`updateEvent` 的折扣寫入）、`Tilli/View/Components/BundleImageView.swift` 與呼叫端、`Tilli/ViewModel/InventoryPage/BundleFormViewModel.swift`（換照片時更新 `imageUpdatedAt`）、`TilliTests/TestHelpers.swift`
- Test: `TilliTests/BundleModelPersistenceTests.swift`、`TilliTests/AddEventDiscountTests.swift`、`TilliTests/BundleImageLifecycleTests.swift`

**Interfaces:**
- Produces:
  - `BundleModel`、`DiscountModel` 加 `updatedAt: Date`、`deletedAt: Date?`；`BundleModel` 加 `imageUpdatedAt: Date?`。解碼用 `decodeIfPresent`，缺欄位時 `updatedAt = .distantPast`。
  - `EventModel.bundles`、`EventModel.discounts` 只含未刪除的（`init(entity:)` 過濾）。
  - `EventRepository.saveBundles(_ active: [BundleModel], forEventId:, now: Date = Date())`、`updateEvent(_:now:)` 寫折扣時：**跟已存 JSON 比對**——新清單沒有的 id 標 `deletedAt = now`、`updatedAt = now` 並保留在 JSON；內容有變的 `updatedAt = now`；已刪除的原樣保留。呼叫端（`InventoryViewModel.deleteBundle`、`AddEventViewModel.deleteDiscount`）不用改。單獨刪套餐時 `BundleImageStore.delete` 照舊立刻刪檔。
  - `BundleImageView(bundleId:imageUpdatedAt:contentMode:)`，`imageUpdatedAt` 變了就重讀檔（修 V2 §2.1 的 bug）。

- [x] **Step 1: 寫失敗的測試**

```swift
func testRemovingBundleMarksItDeletedInJSON()        // saveBundles([b2]) 後 JSON 仍有 b1 且 deletedAt == now；EventModel.bundles == [b2]
func testEditingBundleBumpsUpdatedAtOnlyForChanged() // 改 b1 名稱 → b1.updatedAt == now、b2 不變
func testRemovingDiscountMarksItDeletedInJSON()      // updateEvent 少一個折扣 → JSON 有 deletedAt
func testDecodingOldBundleJSONWithoutNewFields()     // 沒有 updatedAt/deletedAt 的 JSON 解得出來，updatedAt == .distantPast
func testChangingBundlePhotoUpdatesImageUpdatedAt()  // BundleFormViewModel 存檔時有新照片 → imageUpdatedAt == now
func testDeletingBundleDeletesPhotoFileImmediately() // 既有行為保持
```

- [x] **Step 2: 跑測試確認失敗**
- [x] **Step 3: 實作**
- [x] **Step 4: 跑全部測試** Expected: PASS
- [x] **Step 5: 文件** — `ARCHITECTURE.md` §5 的 `BundleModel`、`DiscountModel` 加三個欄位；跑 `check_field_classification.py`。
- [x] **Step 6: Commit（先問使用者）** `"第 1 批：套餐與折扣軟刪除，套餐換照片立即顯示"`

---

### Task 7: 最近刪除、復原場次、30 天圖片清理

**Files:**
- Create: `Tilli/Service/RecentlyDeleted.swift`、`Tilli/ViewModel/MyPage/RecentlyDeletedViewModel.swift`、`Tilli/View/MyPage/RecentlyDeletedView.swift`
- Modify: `Tilli/Data/Repositories/EventRepository.swift`、`Tilli/TilliApp.swift`（啟動時清理）、`Tilli/View/MyPage/MyView.swift`
- Test: `TilliTests/RecentlyDeletedTests.swift`

**Interfaces:**
- Consumes: Task 5 的 `deletedWithEvent`、Task 4 的 `recomputeStock`、既有 `TransactionIndex.hasTransaction(productId:)`／`hasTransaction(categoryId:)`。
- Produces:
  - `enum RecentlyDeleted { static let days = 30; static func isListed(deletedAt: Date, now: Date) -> Bool; static func daysRemaining(deletedAt: Date, now: Date) -> Int; static func isImageExpired(deletedAt: Date, now: Date) -> Bool }`（`isListed` = 未滿 30 天；`isImageExpired` = 已滿 30 天）。
  - `EventRepository.fetchRecentlyDeletedEvents(now: Date = Date()) -> [EventModel]`（依 `deletedAt` 新到舊）。
  - `SoftDeleteOps.restoreEvent(_ eventId: UUID, now: Date, in context: NSManagedObjectContext) -> Bool`（不存檔，結尾呼叫 `StockRecalculator.recompute`）；`EventRepository.restoreEvent(_ eventId: UUID, now: Date = Date()) -> Bool` 包一層後存檔。規則：清掉場次 `deletedAt`；清掉 `deletedWithEvent == true` 的子項；**另外**清掉這個場次裡有交易（`TransactionIndex`）的已刪除商品、類別，以及這些商品所屬的已刪除類別；被救回的項目 `deletedWithEvent = false`、`touch(at: now)`；`isDisabled` 不動；最後重算這些商品的庫存。
  - `EventRepository.purgeExpiredDeletedImages(now: Date = Date())`：對 `isImageExpired` 的已刪除場次，清掉其商品 `imageData` 與套餐照片檔（`BundleImageStore.delete`）；可重複執行。

- [x] **Step 1: 寫失敗的測試**

```swift
func testListsOnlyEventsDeletedWithin30DaysNewestFirst()
func testEventDeleted31DaysAgoNotListedButTombstoneRemains()
func testRestoreBringsBackChildrenDeletedWithEvent()
func testRestoreKeepsPreviouslyDeletedProductWithoutTransactions()
func testRestoreBringsBackPreviouslyDeletedProductThatHasTransactions() // 與其已刪除的類別
func testRestoreKeepsDisabledState()                                    // 刪前已下架 → 復原後仍下架；刪前上架 → 復原後上架
func testRestoredEventTransactionsCountInReports()                      // TransactionRepository.effectiveSummary 與刪除前相同
func testPurgeClearsImagesAfter30Days()                                 // 31 天：imageData nil、套餐照片檔不存在
func testPurgeKeepsImagesWithin30Days()                                 // 29 天：都在
func testPurgeIgnoresNonDeletedEvents()
func testDaysRemaining()                                                // 刪除 10 天 → 20
```

- [x] **Step 2: 跑測試確認失敗**
- [x] **Step 3: 實作 Service 與 Repository**
- [x] **Step 4: UI** — `MyView` 加「最近刪除」列 → `RecentlyDeletedView`：清單列出場次名稱、日期、「N 天後永久移除」，每列「復原」按鈕；空狀態文字。`TilliApp` 在 `.task` 呼叫 `purgeExpiredDeletedImages()`。新 key：`recentlyDeletedTitle`、`recentlyDeletedDaysLeft %lld`、`recentlyDeletedRestore`、`recentlyDeletedEmpty`。程式碼註解註明「會員功能，權限檢查於第 4 批加入」。
- [x] **Step 5: 跑全部測試** Expected: PASS
- [x] **Step 6: 文件** — `pages.md` 新增 `RecentlyDeletedView`；`sequences/06-app-launch.md` 加上圖片清理。
- [x] **Step 7: Commit（先問使用者）** `"第 1 批：最近刪除與場次復原，刪除超過 30 天清除圖片"`

---

### Task 8: 多個收款碼

**Files:**
- Create: `Tilli/Utilities/PaymentQRCodePreference.swift`、`Tilli/View/MyPage/QRCodeListView.swift`、`Tilli/View/MyPage/QRCodeEditView.swift`（取代 `QRCodeView.swift`）、`Tilli/ViewModel/MyPage/QRCodeListViewModel.swift`（取代 `QRCodeViewModel.swift`）
- Modify: `Tilli/Model/Domain/QRCodeModel.swift`、`Tilli/Data/Repositories/QRCodeRepository.swift`、`Tilli/ViewModel/POSPage/EPaymentViewModel.swift`、`Tilli/View/POSPage/EPaymentView.swift`、`Tilli/Service/CheckoutRecorder.swift`、`Tilli/View/MyPage/MyView.swift`
- Delete: `Tilli/View/MyPage/QRCodeView.swift`、`Tilli/ViewModel/MyPage/QRCodeViewModel.swift`
- Test: `TilliTests/PaymentQRCodeTests.swift`、`TilliTests/CheckoutRecorderTests.swift`

**Interfaces:**
- Produces:
  - `QRCodeModel { id: UUID; name: String; imageData: Data?; sortOrder: Int; createdAt: Date; updatedAt: Date; deletedAt: Date? }`。
  - `QRCodeRepository`：`@Published private(set) var qrCodes: [QRCodeModel]`（未刪除、依 `sortOrder`）；`func load()`；`func add(name: String, imageData: Data?, now: Date = Date()) -> QRCodeModel`（排最後）；`func update(_ model: QRCodeModel, now: Date = Date())`；`func delete(_ id: UUID, now: Date = Date())`（軟刪除、`imageData = nil`）；`func reorder(_ orderedIds: [UUID])`。
  - `enum PaymentQRCodePreference { static func defaultId(defaults:) -> UUID?; static func setDefault(_ id: UUID?, defaults:); static func lastUsedId(eventId: UUID, defaults:) -> UUID?; static func setLastUsed(_ id: UUID, eventId: UUID, defaults:); static func resolve(codes: [QRCodeModel], eventId: UUID, defaults: UserDefaults = .standard) -> QRCodeModel? }` — 順序：這個場次上次用的 → 這台預設 → `codes.first`；指到不在 `codes` 裡的 id 時往下退。全部存 `UserDefaults`，不寫進 CoreData。
  - `CheckoutRecorder.makeRecord(..., paymentQRCode: QRCodeModel? = nil, now:)`：電子支付時 `transaction.paymentQRCodeId/Name` 為收款碼快照；現金為 nil。

- [x] **Step 1: 寫失敗的測試**

```swift
func testAddReorderAndListOrder()                       // 加 A、B、C → reorder([B, A, C]) → qrCodes 名稱 == ["B","A","C"]
func testDeleteSoftDeletesAndClearsImage()
func testDefaultStoredInUserDefaultsNotCoreData()
func testResolveOrder() {
    // codes [A,B,C]；無紀錄 → A；setDefault(B) → B；setLastUsed(C, event) → C；另一場次 → B
}
func testResolveFallsBackWhenLastUsedDeleted()          // lastUsed 指向已刪除 → 預設
func testResolveFallsBackWhenDefaultDeleted()           // Review Focus 3：預設已刪除 → codes.first
func testResolveReturnsNilWhenNoCodes()
func testEPaymentCheckoutSnapshotsQRCode()              // CheckoutRecorder：paymentQRCodeId == A.id、Name == "街口"
func testRenamingQRCodeKeepsOldTransactionName()
func testCheckoutDoesNotTouchEventUpdatedAt()           // 結帳前後 CDEventEntity.updatedAt 相同
```

- [x] **Step 2: 跑測試確認失敗**
- [x] **Step 3: 實作 model、Repository、Preference、CheckoutRecorder**
- [x] **Step 4: UI** — `QRCodeListView`：清單（★ 標預設）、新增、拖曳排序、滑動刪除、點進 `QRCodeEditView`（名稱、圖片、「設為預設」）。`EPaymentView`：收款碼 ≥ 2 個時上方顯示一排切換（名稱），初值 `PaymentQRCodePreference.resolve`；切換後結帳成功時 `setLastUsed`；沒有收款碼時維持現有「尚未設定」提示。交易明細顯示收款碼名稱。新 key：`qrCodeListTitle`、`qrCodeAdd`、`qrCodeNamePlaceholder`、`qrCodeSetDefault`、`qrCodeDefaultTag`、`transactionDetailPaymentQRCode`。
- [x] **Step 5: 跑全部測試** Expected: PASS
- [x] **Step 6: 文件** — `pages.md`：刪 `QRCodeView`，新增 `QRCodeListView`、`QRCodeEditView`，更新 `EPaymentView`；`sequences/01-checkout.md` 加收款碼快照。
- [x] **Step 7: Commit（先問使用者）** `"第 1 批：收款碼可新增多個，結帳可切換並記錄於交易"`

---

### Task 9: 收尾文件與手動測試

**Files:**
- Modify: `PRODUCT.md`（「雲端同步」「認證」改成本機＋備份）、`docs/CONVENTIONS.md`（資料同步規範標「暫緩」、加 `touch(at:)`、`SoftDelete`、`InventoryLedger`、`RecentlyDeleted`、`PaymentQRCodePreference`、`DeviceName`）、`CLAUDE.md`（共用計算元件舉例）、`docs/plans/FEATURE_PLAN_V2.md`（第 1 批表格：1.1–1.9 狀態、新增項目、「實作與計畫的差異」表；第 4 批功能權限表加「最近刪除」）

- [x] **Step 1:** 更新上列文件。Run: `python3 scripts/build_docs.py --check` 與 `python3 scripts/check_field_classification.py` Expected: 都通過。
- [x] **Step 2: 跑全部測試** Expected: PASS
- [x] **Step 3: 手動測試** — 依 spec §12.2 執行 **M1、M2、M3、M4、M5**，結果記進 `FEATURE_PLAN_V2.md` 第 1 批（格式比照 V1 的測試紀錄）。失敗項目回到對應 Task 修。
- [ ] **Step 4: Commit（先問使用者）** `"第 1 批：文件更新與手動測試紀錄"`
- [ ] **Step 5:** 告訴使用者第 1 批完成，接著從本分支開 `feature/LocalBackup` 執行第 2 批計畫；**不要併入 `develop`**（兩批都完成後才一起併）。

---

### Task 10: 商品績效顯示目前的名稱（使用者 2026-11-13 追加）

匯出場次後改了商品或類別名稱，商品績效的排行、類別排行、「折扣最多的商品」目前顯示「最先讀到的那筆交易」裡的快照名稱，可能是舊名。統計本身（依 `productId`／`categoryId` 合併）不受影響。

**Files:**
- Modify: `Tilli/ViewModel/ReportsPage/ProductPerformanceViewModel.swift`（`calculateTopProducts` 約第 188–189 行、類別統計約第 291 行、`findHighestDiscountProduct` 約第 396 行）
- Test: `TilliTests/ProductPerformanceViewModelTests.swift`（沒有就新增）

**規則：**
- 商品或類別在 `dataSource`（未刪除）裡找得到 → 顯示**目前**的名稱；找不到（已刪除）→ 用交易快照的名稱。
- 只改報表的「顯示名稱」；交易明細、交易紀錄 CSV 維持快照（那是當時的紀錄）。
- 查名稱集中在 ViewModel 的一個 private 函式，三處共用，不各寫一份。

- [x] **Step 1: 寫失敗的測試**

```swift
func testRankingShowsCurrentProductNameAfterRename()     // 交易快照「抹茶」、商品現在叫「抹茶大福」→ 排行顯示「抹茶大福」，銷量合在同一列
func testRankingShowsSnapshotNameForDeletedProduct()     // 商品已刪除 → 顯示交易裡的名稱
func testCategoryRankingShowsCurrentCategoryName()
func testHighestDiscountProductShowsCurrentName()
```

- [x] **Step 2: 跑測試確認失敗**
- [x] **Step 3: 實作**
- [x] **Step 4: 跑全部測試** Expected: PASS
- [x] **Step 5: 文件** — `FEATURE_PLAN_V2.md` 第 1 批 1.16 標完成、「實作與計畫的差異」加一列（計畫外追加）。
- [x] **Step 6: Commit（先問使用者）** `"第 1 批：商品績效顯示商品與類別目前的名稱"`

---

### Task 11: 刪除被套餐／組合使用的商品、類別（使用者 2026-11-13 選方案 B）＋確認後的結果提示被吞掉

規則見 `docs/superpowers/specs/2026-10-27-bundles-design.md` §4.3（2026-11-13 修訂）。

**現況問題（手動測試發現）：**
1. 被套餐用到的商品按「刪除 → 確認」後什麼都沒發生：Repository 回傳「被套餐使用」，但 `InventoryViewModel.removeProduct` 在確認視窗的按鈕動作裡設 `showAlert = true`，SwiftUI 關閉視窗時又把它設回 false，提示被吞掉；之後的 alert 狀態也可能錯亂（看起來「重新上架沒反應」）。
2. 規則改為方案 B：確認前列出影響、確認後一次完成。

**Files:**
- Create: `Tilli/Service/BundleDeletionImpact.swift`（純函式）
- Modify: `Tilli/Data/CoreData/SoftDelete.swift`（`SoftDeleteOps` 加套餐／組合連帶處理）、`Tilli/Data/Repositories/ProductRepository.swift`（`deleteProduct`）、`Tilli/Data/Repositories/EventRepository.swift`（`updateCategoriesForEvent` 移除類別）、`Tilli/ViewModel/InventoryPage/InventoryViewModel.swift`、`Tilli/ViewModel/EventsPage/AddEventViewModel.swift`、對應 View、`Localizable.xcstrings`、`docs/CONVENTIONS.md`（共用計算元件）
- Test: `TilliTests/BundleDeletionImpactTests.swift`、更新 `ProductDeletionGuardTests.swift`、`CategoryDeletionBundleGuardTests.swift`、`SoftDeleteTests.swift`

**Interfaces:**
- `struct BundleDeletionImpact: Equatable { let deletedBundles: [BundleModel]; let trimmedCombos: [BundleModel]; let deletedCombos: [BundleModel] }`；`static func impact(ofDeleting productIds: Set<UUID>, bundles: [BundleModel] /* 只傳未刪除的 */, activeProductIds: Set<UUID>) -> BundleDeletionImpact`
  - 套餐（`.fixed`）只要含任何一個要刪的商品 → `deletedBundles`。
  - 組合（`.chooseAny(N)`）：拿掉要刪的商品後，剩下仍在 `activeProductIds` 的候選數 ≥ N → `trimmedCombos`（`productIds` 已拿掉）；< N → `deletedCombos`。
- `SoftDeleteOps.applyBundleImpact(_:to event: CDEventEntity, now:)`（不存檔）：照 `EventJSONRecords` 的方式寫回 JSON——刪除的套餐／組合 `deletedAt = now`、`updatedAt = now`；修剪的組合寫新 `productIds`、`updatedAt = now`。回傳要刪的套餐照片 id，Repository 存檔成功後才 `BundleImageStore.delete`。
- `ProductRepository.deleteProduct(_:now:)`：守衛只剩「有交易」；被引用時連帶套用影響，與商品軟刪除同一次存檔。
- 移除類別：同上，`productIds` = 類別內未刪除的商品；類別內有交易的商品照舊擋住。
- ViewModel：點「刪除」時先算 `impact`，確認視窗文字依影響組出來；結果提示（失敗訊息）改成**確認視窗關閉之後**才顯示（例如設 `pendingResultMessage`，在 alert 的 `onDismiss`／下一個 run loop 再 `showAlert = true`），不在按鈕動作裡直接設 `showAlert`。

**確認視窗文字（新 key，中文原文寫在註解）：**
- 標題「刪除「%@」？」
- 套餐列「套餐「%@」也會一起刪除。」；組合列「組合「%@」會移除這個商品。」；組合不足列「組合「%@」候選不足 %lld 件，也會一起刪除。」（多個名稱用頓號）
- 類別版：「刪除類別「%@」和裡面的商品？」＋同樣三種列
- 按鈕「刪除」「取消」

- [x] **Step 1: 寫失敗的測試**

```swift
// BundleDeletionImpactTests（純函式）
func testFixedBundleContainingProductIsDeleted()
func testComboKeepsWhenEnoughCandidatesRemain()      // 任選 2、候選 A B C，刪 A → trimmed，productIds [B, C]
func testComboDeletedWhenCandidatesFallBelowN()      // 任選 2、候選 A B，刪 A → deletedCombos
func testDeletedProductsDoNotCountAsCandidates()     // 候選 A B C，C 已刪除，刪 A → 剩 B < 2 → deletedCombos
func testDisabledProductsStillCountAsCandidates()
func testUnrelatedBundlesUntouched()
// Repository
func testDeleteProductCascadesToBundlesInOneSave()    // 商品 deletedAt、套餐 deletedAt、組合 productIds 修剪，三者 updatedAt == now
func testDeleteProductDeletesBundlePhotoAfterSave()
func testProductWithTransactionStillCannotBeDeleted()  // 有交易 → .failed，套餐不動
func testRemoveCategoryCascadesToBundles()
func testCategoryWithSoldProductStillBlocked()
// ViewModel
func testDeleteConfirmationListsImpact()              // 文字含套餐名、組合名
func testFailureMessageShownAfterConfirmationCloses() // 失敗時 pendingResultMessage 有值，showAlert 不在按鈕動作中被設為 true
```

- [x] **Step 2: 跑測試確認失敗**
- [x] **Step 3: 實作**
- [x] **Step 4: 跑全部測試** Expected: PASS
- [x] **Step 5: 文件** — `FEATURE_PLAN_V2.md` 第 1 批 1.17 標完成、差異表加一列；`CONVENTIONS.md` 共用計算元件加 `BundleDeletionImpact`；`docs/architecture/sequences/03-save-product.md` 若涉及刪除一併更新。
- [x] **Step 6: Commit（先問使用者）** `"第 1 批：刪除被套餐／組合使用的商品與類別改為確認後連帶處理，修正確認後提示被吞掉"`


### Task 12: 場次頁改用「onAppear → ViewModel 讀取 → @Published」（使用者 2026-11-16 追加）

**現況問題（手動測試發現）：**
1. 先刪商品（連帶刪掉組合），再到「編輯場次」刪類別，確認視窗仍列出已刪的組合。原因：`AddEventViewModel.deletionImpact` 用場次列表傳進來的 `EventModel.bundles`；場次列表直接讀 `EventRepository.events`，只有 `EventRepository` 自己寫入時才更新，`ProductRepository.deleteProduct` 寫套餐不會讓它更新。存檔本身用資料庫現值，資料沒有寫錯。
2. 一打開 App，有交易的場次卡片筆數／金額顯示 0。原因：`EventsViewModel`／`EventsCalendarViewModel.transactionSummary` 在畫面裡現算，Repository 在 `onAppear` 才傳入且不觸發重畫；以前靠登入管理（`AuthenticationManager`）的狀態變動順便重畫，第 1 批移除後露出。另外每次重畫（含搜尋每打一個字）每張卡片都查兩次資料庫。
3. 場次頁是全 App 唯一「畫面直接讀 Repository 清單、在畫面裡現算」的頁面，其他頁（收銀、交易紀錄、最近刪除）都是 `onAppear` → ViewModel 讀取 → `@Published`。

**Files:**
- Modify: `Tilli/ViewModel/EventsPage/EventsViewModel.swift`、`Tilli/View/EventsPage/EventsView.swift`、`Tilli/ViewModel/EventsPage/EventsCalendarViewModel.swift`、`Tilli/View/EventsPage/EventsCalendarView.swift`、`Tilli/ViewModel/EventsPage/AddEventViewModel.swift`、`Tilli/Data/Repositories/ProductRepository.swift`、`docs/CONVENTIONS.md`
- Test: `TilliTests/EventsViewModelLoadTests.swift`、`TilliTests/CategoryDeletionImpactFreshnessTests.swift`

**Interfaces:**
- `EventsViewModel`：`@Published private(set) var events: [EventModel]`、`@Published private(set) var summaries: [UUID: EventSummary]`；`func load()` 從 Repository 重新讀場次並算好每個場次的有效交易筆數／金額（`TransactionRepository.effectiveSummary`）；`func summary(for:) -> EventSummary`（只讀已算好的結果）。新增、編輯、刪除、批次刪除、複製場次後呼叫 `load()`。`EventsView.onAppear` 呼叫 `updateDataManagers(...)` 後 `load()`。
- 月曆是場次頁的一個模式：`EventsCalendarView` 改讀 `EventsViewModel` 的 `events` 與 `summary(for:)`；`EventsCalendarViewModel` 移除 `transactionDataManager`、`updateDataManagers`、`transactionSummary`。
- `ProductRepository.fetchBundles(forEventId:) -> [BundleModel]`（未刪除的套餐／組合，取代原本 private 的 `bundles(forEventId:)`）；`AddEventViewModel.deletionImpact` 改用它，跟同頁 `hasProducts` 一樣從 Repository 讀最新資料。
- `CONVENTIONS.md` 規則 2 補：畫面只讀 ViewModel 的 `@Published` 結果，不在畫面裡讀 Repository 的清單、也不呼叫 Repository 現算。

- [x] **Step 1: 寫失敗的測試**

```swift
func testLoadComputesSummariesExcludingVoids()
func testLoadPicksUpChangesWrittenByOtherRepositories()   // 別的 Repository 寫入後 load() 拿到新資料
func testCategoryImpactIgnoresBundleAlreadyDeletedWithProduct()
```

- [x] **Step 2: 跑測試確認失敗**
- [x] **Step 3: 實作**
- [x] **Step 4: 跑全部測試** Expected: PASS
- [x] **Step 5: 文件** — `FEATURE_PLAN_V2.md` 第 1 批加 1.18 與差異表；`CONVENTIONS.md` 規則 2。
- [x] **Step 6: Commit（使用者 2026-11-16 已同意）** `"第 1 批：場次頁改為 onAppear 由 ViewModel 讀取，修正交易數字與刪類別確認視窗用到舊資料"`

### Task 13: 手測修正：最近刪除、交易明細、拿掉預設收款碼（使用者 2026-11-17 追加）

**使用者要求：**
1. 最近刪除按「復原」先跳確認視窗；頁面照 DESIGN.md（白色卡片＋陰影、「復原」改灰底黑字次要按鈕、空狀態用 `EmptyStateView`）。
2. 交易明細資訊區順序：交易編號、時間、場次、收銀裝置、付款方式、收款碼。
3. 交易明細的套餐列顯示單價（同商品列：「× 數量　單價」）。
4. 場次已記住上次用的收款碼 → 拿掉「設為預設」與 ★ 標示；電子支付改為「場次上次用的 → 排序第一個」。
5. 交易明細一律顯示收銀裝置（只有一台收銀也顯示）。

**Files:**
- Modify: `RecentlyDeletedView/ViewModel`、`TransactionDetailView/ViewModel`、`TransactionBreakdown`（`Row.unitPrice`）、`PaymentQRCodePreference`、`EPaymentViewModel`、`QRCodeListView/ViewModel`、`QRCodeEditView/ViewModel`、`Localizable.xcstrings`
- Docs: spec §4、§6、§12.1 F、§12.2 M2–M4；`ARCHITECTURE.md`、`CONVENTIONS.md`、`docs/architecture/pages.md`、`sequences/01-checkout.md`、`FEATURE_PLAN_V2.md`
- Test: `RecentlyDeletedTests`、`TransactionDetailViewModelTests`、`TransactionBreakdownTests`、`PaymentQRCodeTests`

- [x] **Step 1: 實作與測試**
- [x] **Step 2: 跑全部測試** Expected: PASS
- [x] **Step 3: 文件與手動測試腳本**
- [x] **Step 4: Commit（使用者 2026-11-17 同意）** `"第 1 批：手測修正：最近刪除確認與版面、交易明細順序與套餐單價、拿掉預設收款碼"`

### Task 14: 最近刪除：編輯選取、全部／選取的復原與永久刪除（使用者 2026-11-18 追加）

規則見 spec §5.3「批次操作」「刪除（永久刪除）」。做法比照場次頁的選取模式（`EventsView.selectionActionBar`）。

**Files:**
- Modify: CoreData model（`CDEventEntity.purgedAt: Date?`）、`CDEventEntity+CoreDataProperties.swift`、`docs/ARCHITECTURE.md` §4、`EventRepository`（`fetchRecentlyDeletedEvents` 排除 `purgedAt`、`restoreEvents(_:now:)`、`permanentlyDeleteEvents(_:now:)`、清圖片與 30 天到期共用）、`SoftDeleteOps.restoreEvent`（`purgedAt` 有值時拒絕）、`RecentlyDeletedViewModel`、`RecentlyDeletedView`、`Localizable.xcstrings`
- Test: `RecentlyDeletedTests`

- [x] **Step 1: 實作與測試**
- [x] **Step 2: 跑全部測試** Expected: PASS
- [x] **Step 3: 文件**（spec §5.3、§9.3b、§12.1 29b–29c、M4 10b–10d；pages.md；FEATURE_PLAN_V2 1.20 與差異表）
- [x] **Step 4: Commit（使用者 2026-11-18 同意）** `"第 1 批：最近刪除加編輯選取、全部／選取的復原與永久刪除"`
