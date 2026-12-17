# 資料夾結構說明

一個動作的走向：**View**（畫面）→ **ViewModel**（畫面狀態與流程）→ **Service**（計算）與 **Data**（讀寫）。**Model** 是各層之間傳遞的資料，**Utilities**、**Extensions** 是每層都能用的工具。

## Tilli｜App 根目錄

App 的進入點與設定檔。`TilliApp` 負責啟動：設定 Firebase（Analytics、Crashlytics）、建立各 Repository 與寫入元件、進背景時自動備份、處理從外部點開的備份檔；Debug 建置可匯入假資料（`seedSampleData`）。

## Data｜資料層

負責**讀和寫**：CoreData、本機檔案、UserDefaults、備份檔。其他層要拿資料或存資料都經過這裡。根目錄的 `EventDataSource` 是場次工作區的共用資料源，讓收銀、管理商品、報表三個分頁看到同一份資料。

## Data/CoreData｜資料庫本體

CoreData 的容器設定（`Persistence`）、軟刪除寫入（`SoftDelete`）、永久刪除（硬刪除）場次（`EventPurge`）、依異動紀錄重算庫存（`StockRecalculator`）、JSON 欄位的唯一編解碼（`JSONFieldCodec`）與場次折扣 JSON 的讀取（`EventJSONRecords`）、依 `eventId`／`categoryId` 查場次底下的類別與商品（`EventScopedFetch`，CoreData 沒有關聯）。

## Data/CoreData/Entities｜資料庫表格定義

每個 CoreData entity 三個檔案：`+CoreDataClass`（空類別）、`+CoreDataProperties`（只放 `@NSManaged` 屬性）、`+Mapping`（`toModel()`／`update(from:)`／`make(from:in:)`，Model 與資料庫之間唯一一份欄位對應；場次與收款碼的 `ownership` 讀寫也在這裡）。

## Data/Repositories｜單一資料的增刪查改

一個 Repository 管一種資料，負責把資料庫的資料轉成 Model，以及寫回去。存檔前的守衛（例如有交易的商品不能刪）放在這裡。跨多種資料、一次存檔的寫入流程也放這裡，各有一個擁有者：結帳、作廢、庫存重算只經 `LedgerWriter`，複製場次經 `EventDuplicator`。寫入方法一律回傳結果；依 id 取一筆、存檔失敗撤回這些共用操作在 `RepositorySupport.swift`。

## Data/Local｜CoreData 以外的本機紀錄

只屬於這台手機的東西：場次上次用的收款碼、哪些場次共用中、收銀頁網格／列表、自動備份開關與上次備份紀錄（`AutoBackupSettings`）；以及交給分享面板的 Excel 暫存檔（`ExportFileStore`）。不進資料庫。業務紀錄的 UserDefaults key 只在這裡出現（裝置 ID、名稱、帳號代碼、擁有權本機紀錄在 `Utilities/Identity`；語言、深色模式、計算機是 View 的 `@AppStorage`；會員有效到哪天與 Debug 會員狀態在 `Data/Membership/MembershipStore`）；ViewModel 只把 `defaults` 參數轉交給這些 helper。

## Data/Membership｜會員訂閱

會員狀態的唯一持有者 `MembershipStore`（由 `TilliApp` 建立，放進 environment），以及記住「會員有效到哪天、是哪一種狀態」（到期後讀不到續訂多放行一天）。碰 StoreKit 的只有 `StoreKitSubscriptionSource`，它實作 `SubscriptionSource`，測試換成假來源。判斷規則在 `Service/Membership`。在 Xcode 手動測購買流程用的設定檔是專案根目錄的 `StoreKit/Tilli.storekit`，不會打包進 App。

## Data/Ads｜看廣告

非會員看廣告換通行。`AdPassStore` 是「看過廣告」的唯一持有者（只在記憶體，關掉 App 就沒了）；`RewardedAdPlayer` 是 App 唯一一份廣告播放器，包住三件事：廣告來源（`RewardedAdSource`，正式版 `GoogleRewardedAdSource` 是唯一碰 GoogleMobileAds 的檔案，測試換成假來源）、追蹤詢問（`TrackingPermission`，唯一碰 AppTrackingTransparency）、有沒有網路（`NetworkStatus`）。廣告編號在 `AdUnitID`，載好的廣告一小時過期（`AdCache`）。能不能用仍由 `Service/Membership` 的 `FeatureGate` 判斷。

## Data/Backup｜備份的讀寫

匯出、匯入、還原前備份（`PreRestoreBackup`）、自動備份排程、備份檔存放位置。實際碰資料庫和檔案的部分在這裡，規則在 `Service/Backup`。ViewModel 注入 `BackupExporter`／`BackupImporter` 的實例（帶 context），自己不持有 context。

## Model｜資料的形狀

各層之間傳遞的結構，只描述「資料長什麼樣」。

## Model/Domain｜業務模型

場次、商品、類別、套餐、購物車、交易、折扣、收款碼等，只 import Foundation（圖片存 `Data`，不持有 `UIImage`）。交易裡存的是成交當下的快照，之後不回頭改；交易清單的筆數與總金額在 `TransactionModel+Summary`。

## Model/Analytics｜報表結果

報表計算的輸入（`ReportInput`）與算完的輸出結構，畫面和 Excel 讀同一份。

## Service｜共用計算

**不存狀態、不碰資料庫**的計算規則。同一件事只在這裡實作一次，畫面和 ViewModel 不各自再算。依領域分資料夾；不屬於任何領域的放根目錄。

## Service/Event｜場次日期規則

場次日期的唯一規則（`EventDateRules`）：場次設定頁的檢查、Repository 寫入守衛、收銀時交易日期是否落在場次期間、切換場次類型時的預設結束日期。

## Service/Bundle｜套餐與組合

能不能賣、剩幾份、價格與欄位驗證、組合自動套用、刪除商品時會影響哪些套餐，以及共用中場次的改價提醒規則（`RepriceReminder`）。

## Service/Checkout｜結帳

購物車定價、折扣金額、把折扣攤到每個品項、組出要寫進流水帳的交易。

## Service/Membership｜會員狀態與功能權限

會員狀態的推導（`MembershipStatus.derive`）與「哪個功能要會員、現在能不能用」的唯一判斷（`FeatureGate`，傳給 ViewModel 用 `FeatureAccess`），以及每個功能看完廣告得到什麼（`AdReward`）。只算，不碰 StoreKit 與廣告；讀 StoreKit 的是 `Data/Membership`，看廣告的是 `Data/Ads`。

## Service/SoftDelete｜軟刪除時間規則

「最近刪除」的 30 天規則（`RecentlyDeleted`：是否可復原、剩幾天、何時永久刪除）。

## Service/Transaction｜交易與作廢

哪些商品賣過（`TransactionIndex`）、哪些交易已作廢（`TransactionVoidIndex`）、組出作廢紀錄與庫存回流（`VoidRecorder`）、交易明細要顯示的資料（`TransactionBreakdown`）。

## Service/Inventory｜庫存

從異動紀錄推導庫存數量、判斷商品能不能販售、低庫存門檻（`InventoryRules`）。

## Service/Analytics｜報表計算

報表上所有數字的唯一計算，以及占比的百分比分配。

## Service/Backup｜備份規則

備份檔的內容（`BackupSnapshot`）與編解碼（`BackupCodec`）、合併時採用哪一邊（`BackupMerger`）、匯入後「價格跟目前不同」（`PriceMismatchFinder`）、自動備份的時機（`AutoBackupPolicy`，開關與上次紀錄由 `Data/Local/AutoBackupSettings` 讀好傳入）。

## Service/Export｜匯出 Excel

產生 `.xlsx` 檔，以及四個報表檔的分頁和欄位排版。

## Utilities｜共用工具

跟特定業務流程無關、各層都能用的東西。根目錄的 `DesignSystem` 是顏色、間距等設計常數。

## Utilities/Identity｜身分與擁有權

這台裝置的 ID 與名稱、Apple ID 帳號代碼、場次和收款碼的擁有者是誰。

## Utilities/Helpers｜小工具

金額運算、文字處理、圖片裁切與壓縮。金額一律走 `MoneyHelper`；圖片轉正、裁正方形、壓縮一律走 `ImageProcessor`（選圖器與 ViewModel 共用）。

## Extensions｜系統型別擴充

幫 Swift 與系統內建型別加方法（日期格式、多語言、列表分隔符、App 版本、等下一個畫面週期等）。

## Debug｜開發用

實機測試用的假資料（`SampleDataSeeder`），只在 Debug 建置、`TilliApp.seedSampleData` 打開時匯入，跑測試時不匯入。

## View｜畫面

SwiftUI 畫面，只負責顯示和接收操作，依分頁分資料夾。每個畫面的說明在「頁面說明」分頁。

## View/Root｜根畫面

App 最外層的分頁列。

## View/Components｜共用元件

兩個以上頁面會用到的畫面元件。

## View/EventsPage｜場次

場次列表、行事曆、新增場次、匯出場次、場次工作區。

## View/POSPage｜收銀

收銀頁、結帳摘要、現金與電子支付。

## View/InventoryPage｜管理商品

商品與套餐的列表、表單、排序。

## View/ReportsPage｜報表

交易紀錄、交易明細、作廢、銷售分析、商品績效。

## View/SettingPage｜設定

設定頁、付費牆與會員頁、看廣告提示頁、收銀裝置名稱、收款碼、備份與匯入、最近刪除。

## ViewModel｜畫面狀態與流程

一個畫面一個 ViewModel：保存畫面狀態、呼叫 Service 計算、透過 Data 讀寫。資料夾跟 `View` 同名對應。只有一個 ViewModel 用的值型別（表單子編輯器、區塊摘要）放在該 ViewModel 旁邊。

## ViewModel/Root｜根層

處理從外部 App 點開的備份檔。

## ViewModel/EventsPage｜場次

對應 `View/EventsPage`。

## ViewModel/POSPage｜收銀

對應 `View/POSPage`。另有現金與電子支付共用的結帳送出 `CheckoutSubmitter`：它持有 `LedgerWriter`、`ProductRepository` 實例，所以放這裡、不放 Service。

## ViewModel/InventoryPage｜管理商品

對應 `View/InventoryPage`。

## ViewModel/ReportsPage｜報表

對應 `View/ReportsPage`。

## ViewModel/SettingPage｜設定

對應 `View/SettingPage`。
