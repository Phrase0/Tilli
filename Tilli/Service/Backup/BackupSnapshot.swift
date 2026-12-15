//
//  BackupSnapshot.swift
//  Tilli
//
//  .tilli 備份檔的內容：manifest ＋ 各 entity 的 Record。
//  只有 id 必填，其他欄位缺少時用預設值，讀檔容忍多出或缺少的欄位（舊檔的 updatedAt 等欄位直接略過）。
//  Record ↔ Domain Model 只在這裡轉（`init(_ model:…)`／`toModel()`）；model 沒有的欄位（刪除狀態等）由 init 參數帶入。
//  Entity ↔ Model 走各 entity 的 `+Mapping`。
//

import Foundation

/// 備份範圍：整個 App，或單一場次
enum BackupScope: Codable, Equatable {
    case full
    case event(UUID)
}

struct BackupManifest: Codable, Equatable {
    var formatVersion: Int
    var appVersion: String
    var createdAt: Date
    var deviceName: String
    var scope: BackupScope
    /// 匯出那台的裝置 ID（判斷檔案是不是擁有者匯出的；整個 App 還原時這台換成它）
    var deviceId: UUID?
    /// 整個 App 的備份：匯出那台的帳號代碼，同一個 Apple ID 才能還原；單一場次檔沒有
    var accountCode: UUID?

    init(formatVersion: Int = BackupCodec.currentFormatVersion, appVersion: String = "",
         createdAt: Date = Date(), deviceName: String = "", scope: BackupScope = .full,
         deviceId: UUID? = nil, accountCode: UUID? = nil) {
        self.formatVersion = formatVersion
        self.appVersion = appVersion
        self.createdAt = createdAt
        self.deviceName = deviceName
        self.scope = scope
        self.deviceId = deviceId
        self.accountCode = accountCode
    }

    private enum CodingKeys: String, CodingKey {
        case formatVersion, appVersion, createdAt, deviceName, scope, deviceId, accountCode
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        formatVersion = try c.decode(Int.self, forKey: .formatVersion)
        appVersion = try c.decodeIfPresent(String.self, forKey: .appVersion) ?? ""
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date(timeIntervalSince1970: 0)
        deviceName = try c.decodeIfPresent(String.self, forKey: .deviceName) ?? ""
        scope = try c.decodeIfPresent(BackupScope.self, forKey: .scope) ?? .full
        deviceId = try c.decodeIfPresent(UUID.self, forKey: .deviceId)
        accountCode = try c.decodeIfPresent(UUID.self, forKey: .accountCode)
    }
}

/// 缺少 UUID 欄位時的佔位值（全 0）
private let missingUUID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))

// MARK: - 場次
struct EventRecord: Codable, Equatable {
    var id: UUID
    var title: String = ""
    var currency: String = ""
    var dateType: String = ""
    var startDate: Date
    var endDate: Date? = nil
    var createdAt: Date? = nil
    var deletedAt: Date? = nil
    var discounts: [DiscountModel] = []
    /// 擁有者；檔案裡沒有時為空（視為沒有擁有者資料）
    var owner = Ownership()

    init(id: UUID, title: String = "", currency: String = "", dateType: String = "",
         startDate: Date = Date(timeIntervalSince1970: 0), endDate: Date? = nil, createdAt: Date? = nil,
         deletedAt: Date? = nil,
         discounts: [DiscountModel] = [], owner: Ownership = Ownership()) {
        self.id = id
        self.title = title
        self.currency = currency
        self.dateType = dateType
        self.startDate = startDate
        self.endDate = endDate
        self.createdAt = createdAt
        self.deletedAt = deletedAt
        self.discounts = discounts
        self.owner = owner
    }

    init(_ model: EventModel) {
        self.init(id: model.id, title: model.title, currency: model.currency, dateType: model.dateType.rawValue,
                  startDate: model.startDate, endDate: model.endDate, createdAt: model.createdAt,
                  deletedAt: model.deletedAt,
                  discounts: model.discounts, owner: model.ownership)
    }

    /// 沒有建立時間的用開始日期；無法辨識的 `dateType` 當單日
    func toModel() -> EventModel {
        EventModel(id: id, title: title, startDate: startDate, endDate: endDate,
                   dateType: EventDateType(rawValue: dateType) ?? .single,
                   createdAt: createdAt ?? startDate, currency: currency, discounts: discounts,
                   deletedAt: deletedAt, ownership: owner)
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, currency, dateType, startDate, endDate, createdAt
        case deletedAt, discounts, owner
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt)
        self.init(
            id: try c.decode(UUID.self, forKey: .id),
            title: try c.decodeIfPresent(String.self, forKey: .title) ?? "",
            currency: try c.decodeIfPresent(String.self, forKey: .currency) ?? "",
            dateType: try c.decodeIfPresent(String.self, forKey: .dateType) ?? "",
            startDate: try c.decodeIfPresent(Date.self, forKey: .startDate) ?? createdAt ?? Date(timeIntervalSince1970: 0),
            endDate: try c.decodeIfPresent(Date.self, forKey: .endDate),
            createdAt: createdAt,
            deletedAt: try c.decodeIfPresent(Date.self, forKey: .deletedAt),
            discounts: try c.decodeIfPresent([DiscountModel].self, forKey: .discounts) ?? [],
            owner: try c.decodeIfPresent(Ownership.self, forKey: .owner) ?? Ownership()
        )
    }
}

// MARK: - 類別
struct CategoryRecord: Codable, Equatable {
    var id: UUID
    var name: String = ""
    var eventId: UUID? = nil
    var isDisabled: Bool = false
    var sortOrder: Int = 0
    var deletedAt: Date? = nil
    var deletedWithEvent: Bool = false

    init(id: UUID, name: String = "", eventId: UUID? = nil, isDisabled: Bool = false, sortOrder: Int = 0,
         deletedAt: Date? = nil, deletedWithEvent: Bool = false) {
        self.id = id
        self.name = name
        self.eventId = eventId
        self.isDisabled = isDisabled
        self.sortOrder = sortOrder
        self.deletedAt = deletedAt
        self.deletedWithEvent = deletedWithEvent
    }

    init(_ model: CategoryModel, deletedAt: Date?, deletedWithEvent: Bool) {
        self.init(id: model.id, name: model.name, eventId: model.eventId, isDisabled: model.isDisabled,
                  sortOrder: model.sortOrder, deletedAt: deletedAt, deletedWithEvent: deletedWithEvent)
    }

    func toModel() -> CategoryModel {
        CategoryModel(id: id, name: name, isDisabled: isDisabled, sortOrder: sortOrder, eventId: eventId)
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, eventId, isDisabled, sortOrder, deletedAt, deletedWithEvent
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(UUID.self, forKey: .id),
            name: try c.decodeIfPresent(String.self, forKey: .name) ?? "",
            eventId: try c.decodeIfPresent(UUID.self, forKey: .eventId),
            isDisabled: try c.decodeIfPresent(Bool.self, forKey: .isDisabled) ?? false,
            sortOrder: try c.decodeIfPresent(Int.self, forKey: .sortOrder) ?? 0,
            deletedAt: try c.decodeIfPresent(Date.self, forKey: .deletedAt),
            deletedWithEvent: try c.decodeIfPresent(Bool.self, forKey: .deletedWithEvent) ?? false
        )
    }
}

// MARK: - 商品
struct ProductRecord: Codable, Equatable {
    var id: UUID
    var name: String = ""
    var categoryId: UUID = missingUUID
    var eventId: UUID = missingUUID
    var price: Decimal = 0
    var stock: Int = 0
    var sortOrder: Int = 0
    var isDisabled: Bool = false
    var createdAt: Date? = nil
    var imageData: Data? = nil
    var deletedAt: Date? = nil
    var deletedWithEvent: Bool = false

    init(id: UUID, name: String = "", categoryId: UUID = missingUUID,
         eventId: UUID = missingUUID, price: Decimal = 0, stock: Int = 0, sortOrder: Int = 0,
         isDisabled: Bool = false, createdAt: Date? = nil, imageData: Data? = nil,
         deletedAt: Date? = nil, deletedWithEvent: Bool = false) {
        self.id = id
        self.name = name
        self.categoryId = categoryId
        self.eventId = eventId
        self.price = price
        self.stock = stock
        self.sortOrder = sortOrder
        self.isDisabled = isDisabled
        self.createdAt = createdAt
        self.imageData = imageData
        self.deletedAt = deletedAt
        self.deletedWithEvent = deletedWithEvent
    }

    init(_ model: ProductModel, deletedAt: Date?, deletedWithEvent: Bool) {
        self.init(id: model.id, name: model.name, categoryId: model.categoryId, eventId: model.eventId,
                  price: model.price, stock: model.stock, sortOrder: model.sortOrder, isDisabled: model.isDisabled,
                  createdAt: model.createdAt, imageData: model.imageData,
                  deletedAt: deletedAt, deletedWithEvent: deletedWithEvent)
    }

    /// 沒有建立時間的用 1970-01-01
    func toModel() -> ProductModel {
        ProductModel(id: id, eventId: eventId, name: name, price: price, stock: stock, categoryId: categoryId,
                     imageData: imageData, isDisabled: isDisabled,
                     createdAt: createdAt ?? Date(timeIntervalSince1970: 0), sortOrder: sortOrder)
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, categoryId, eventId, price, stock, sortOrder, isDisabled
        case createdAt, imageData, deletedAt, deletedWithEvent
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(UUID.self, forKey: .id),
            name: try c.decodeIfPresent(String.self, forKey: .name) ?? "",
            categoryId: try c.decodeIfPresent(UUID.self, forKey: .categoryId) ?? missingUUID,
            eventId: try c.decodeIfPresent(UUID.self, forKey: .eventId) ?? missingUUID,
            price: try c.decodeIfPresent(Decimal.self, forKey: .price) ?? 0,
            stock: try c.decodeIfPresent(Int.self, forKey: .stock) ?? 0,
            sortOrder: try c.decodeIfPresent(Int.self, forKey: .sortOrder) ?? 0,
            isDisabled: try c.decodeIfPresent(Bool.self, forKey: .isDisabled) ?? false,
            createdAt: try c.decodeIfPresent(Date.self, forKey: .createdAt),
            imageData: try c.decodeIfPresent(Data.self, forKey: .imageData),
            deletedAt: try c.decodeIfPresent(Date.self, forKey: .deletedAt),
            deletedWithEvent: try c.decodeIfPresent(Bool.self, forKey: .deletedWithEvent) ?? false
        )
    }
}

// MARK: - 套餐與組合
/// 欄位同 `CDBundleEntity`；`imageData` 是套餐照片（JSON 裡為 base64）
struct BundleRecord: Codable, Equatable {
    var id: UUID
    var eventId: UUID = missingUUID
    var name: String = ""
    var price: Decimal = 0
    var kind: BundleKind = .fixed
    /// chooseAny 的 N；fixed 為 0
    var requiredCount: Int = 0
    var productIds: [UUID] = []
    var isDisabled: Bool = false
    var sortOrder: Int = 0
    var imageData: Data? = nil
    var imageUpdatedAt: Date? = nil
    var createdAt: Date = Date(timeIntervalSince1970: 0)
    var deletedAt: Date? = nil
    var deletedWithEvent: Bool = false

    init(id: UUID, eventId: UUID = missingUUID, name: String = "", price: Decimal = 0,
         kind: BundleKind = .fixed, requiredCount: Int = 0, productIds: [UUID] = [],
         isDisabled: Bool = false, sortOrder: Int = 0, imageData: Data? = nil, imageUpdatedAt: Date? = nil,
         createdAt: Date = Date(timeIntervalSince1970: 0), deletedAt: Date? = nil, deletedWithEvent: Bool = false) {
        self.id = id
        self.eventId = eventId
        self.name = name
        self.price = price
        self.kind = kind
        self.requiredCount = requiredCount
        self.productIds = productIds
        self.isDisabled = isDisabled
        self.sortOrder = sortOrder
        self.imageData = imageData
        self.imageUpdatedAt = imageUpdatedAt
        self.createdAt = createdAt
        self.deletedAt = deletedAt
        self.deletedWithEvent = deletedWithEvent
    }

    init(_ model: BundleModel, eventId: UUID, deletedWithEvent: Bool = false) {
        self.init(id: model.id, eventId: eventId, name: model.name, price: model.price, kind: model.kind,
                  requiredCount: model.mode.storedRequiredCount, productIds: model.productIds,
                  isDisabled: model.isDisabled, sortOrder: model.sortOrder, imageData: model.imageData,
                  imageUpdatedAt: model.imageUpdatedAt, createdAt: model.createdAt,
                  deletedAt: model.deletedAt, deletedWithEvent: deletedWithEvent)
    }

    func toModel() -> BundleModel {
        BundleModel(id: id, name: name, price: price,
                    mode: BundleMode(kind: kind, requiredCount: requiredCount), productIds: productIds,
                    isDisabled: isDisabled, createdAt: createdAt, sortOrder: sortOrder,
                    imageUpdatedAt: imageUpdatedAt, imageData: imageData, deletedAt: deletedAt)
    }

    private enum CodingKeys: String, CodingKey {
        case id, eventId, name, price, kind, requiredCount, productIds, isDisabled, sortOrder
        case imageData, imageUpdatedAt, createdAt, deletedAt, deletedWithEvent
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(UUID.self, forKey: .id),
            eventId: try c.decodeIfPresent(UUID.self, forKey: .eventId) ?? missingUUID,
            name: try c.decodeIfPresent(String.self, forKey: .name) ?? "",
            price: try c.decodeIfPresent(Decimal.self, forKey: .price) ?? 0,
            kind: try c.decodeIfPresent(BundleKind.self, forKey: .kind) ?? .fixed,
            requiredCount: try c.decodeIfPresent(Int.self, forKey: .requiredCount) ?? 0,
            productIds: try c.decodeIfPresent([UUID].self, forKey: .productIds) ?? [],
            isDisabled: try c.decodeIfPresent(Bool.self, forKey: .isDisabled) ?? false,
            sortOrder: try c.decodeIfPresent(Int.self, forKey: .sortOrder) ?? 0,
            imageData: try c.decodeIfPresent(Data.self, forKey: .imageData),
            imageUpdatedAt: try c.decodeIfPresent(Date.self, forKey: .imageUpdatedAt),
            createdAt: try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date(timeIntervalSince1970: 0),
            deletedAt: try c.decodeIfPresent(Date.self, forKey: .deletedAt),
            deletedWithEvent: try c.decodeIfPresent(Bool.self, forKey: .deletedWithEvent) ?? false
        )
    }
}

// MARK: - 永久刪除的場次

/// 永久刪除的場次紀錄（`CDPurgedEventEntity`）：只有整個 App 的備份帶
struct PurgedEventRecord: Codable, Equatable {
    var id: UUID
    var purgedAt: Date
}

// MARK: - 快照

struct BackupSnapshot: Codable, Equatable {
    var manifest: BackupManifest
    var events: [EventRecord] = []
    var categories: [CategoryRecord] = []
    var products: [ProductRecord] = []
    var bundles: [BundleRecord] = []
    var transactions: [TransactionModel] = []
    var voids: [TransactionVoidModel] = []
    var inventoryChanges: [InventoryChangeModel] = []
    var qrCodes: [QRCodeModel] = []
    var profile: UserProfileModel? = nil
    var purgedEvents: [PurgedEventRecord] = []

    init(manifest: BackupManifest, events: [EventRecord] = [], categories: [CategoryRecord] = [],
         products: [ProductRecord] = [], bundles: [BundleRecord] = [], transactions: [TransactionModel] = [],
         voids: [TransactionVoidModel] = [], inventoryChanges: [InventoryChangeModel] = [],
         qrCodes: [QRCodeModel] = [], profile: UserProfileModel? = nil, purgedEvents: [PurgedEventRecord] = []) {
        self.manifest = manifest
        self.events = events
        self.categories = categories
        self.products = products
        self.bundles = bundles
        self.transactions = transactions
        self.voids = voids
        self.inventoryChanges = inventoryChanges
        self.qrCodes = qrCodes
        self.profile = profile
        self.purgedEvents = purgedEvents
    }

    private enum CodingKeys: String, CodingKey {
        case manifest, events, categories, products, bundles, transactions, voids
        case inventoryChanges, qrCodes, profile, purgedEvents
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        manifest = try c.decode(BackupManifest.self, forKey: .manifest)
        events = try c.decodeIfPresent([EventRecord].self, forKey: .events) ?? []
        categories = try c.decodeIfPresent([CategoryRecord].self, forKey: .categories) ?? []
        products = try c.decodeIfPresent([ProductRecord].self, forKey: .products) ?? []
        bundles = try c.decodeIfPresent([BundleRecord].self, forKey: .bundles) ?? []
        transactions = try c.decodeIfPresent([TransactionModel].self, forKey: .transactions) ?? []
        voids = try c.decodeIfPresent([TransactionVoidModel].self, forKey: .voids) ?? []
        inventoryChanges = try c.decodeIfPresent([InventoryChangeModel].self, forKey: .inventoryChanges) ?? []
        qrCodes = try c.decodeIfPresent([QRCodeModel].self, forKey: .qrCodes) ?? []
        profile = try c.decodeIfPresent(UserProfileModel.self, forKey: .profile)
        purgedEvents = try c.decodeIfPresent([PurgedEventRecord].self, forKey: .purgedEvents) ?? []
    }
}
