//
//  BackupSnapshot.swift
//  Tilli
//
//  .tilli 備份檔的內容：manifest ＋ 各 entity 的 Record。
//  只有 id、updatedAt 必填，其他欄位缺少時用預設值，讀檔容忍多出或缺少的欄位。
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

    init(formatVersion: Int = BackupCodec.currentFormatVersion, appVersion: String = "",
         createdAt: Date = Date(), deviceName: String = "", scope: BackupScope = .full) {
        self.formatVersion = formatVersion
        self.appVersion = appVersion
        self.createdAt = createdAt
        self.deviceName = deviceName
        self.scope = scope
    }

    private enum CodingKeys: String, CodingKey {
        case formatVersion, appVersion, createdAt, deviceName, scope
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        formatVersion = try c.decode(Int.self, forKey: .formatVersion)
        appVersion = try c.decodeIfPresent(String.self, forKey: .appVersion) ?? ""
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date(timeIntervalSince1970: 0)
        deviceName = try c.decodeIfPresent(String.self, forKey: .deviceName) ?? ""
        scope = try c.decodeIfPresent(BackupScope.self, forKey: .scope) ?? .full
    }
}

/// 缺少 UUID 欄位時的佔位值（全 0）
private let missingUUID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))

// MARK: - 場次
struct EventRecord: Codable, Equatable {
    var id: UUID
    var updatedAt: Date
    var title: String = ""
    var currency: String = ""
    var dateType: String = ""
    var startDate: Date
    var endDate: Date? = nil
    var createdAt: Date? = nil
    var deletedAt: Date? = nil
    var purgedAt: Date? = nil
    var bundles: [BundleModel] = []      // 含已刪除的
    var discounts: [DiscountModel] = []  // 含已刪除的

    init(id: UUID, updatedAt: Date, title: String = "", currency: String = "", dateType: String = "",
         startDate: Date? = nil, endDate: Date? = nil, createdAt: Date? = nil,
         deletedAt: Date? = nil, purgedAt: Date? = nil,
         bundles: [BundleModel] = [], discounts: [DiscountModel] = []) {
        self.id = id
        self.updatedAt = updatedAt
        self.title = title
        self.currency = currency
        self.dateType = dateType
        self.startDate = startDate ?? updatedAt
        self.endDate = endDate
        self.createdAt = createdAt
        self.deletedAt = deletedAt
        self.purgedAt = purgedAt
        self.bundles = bundles
        self.discounts = discounts
    }

    private enum CodingKeys: String, CodingKey {
        case id, updatedAt, title, currency, dateType, startDate, endDate, createdAt
        case deletedAt, purgedAt, bundles, discounts
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        self.init(
            id: try c.decode(UUID.self, forKey: .id),
            updatedAt: updatedAt,
            title: try c.decodeIfPresent(String.self, forKey: .title) ?? "",
            currency: try c.decodeIfPresent(String.self, forKey: .currency) ?? "",
            dateType: try c.decodeIfPresent(String.self, forKey: .dateType) ?? "",
            startDate: try c.decodeIfPresent(Date.self, forKey: .startDate),
            endDate: try c.decodeIfPresent(Date.self, forKey: .endDate),
            createdAt: try c.decodeIfPresent(Date.self, forKey: .createdAt),
            deletedAt: try c.decodeIfPresent(Date.self, forKey: .deletedAt),
            purgedAt: try c.decodeIfPresent(Date.self, forKey: .purgedAt),
            bundles: try c.decodeIfPresent([BundleModel].self, forKey: .bundles) ?? [],
            discounts: try c.decodeIfPresent([DiscountModel].self, forKey: .discounts) ?? []
        )
    }
}

// MARK: - 類別
struct CategoryRecord: Codable, Equatable {
    var id: UUID
    var updatedAt: Date
    var name: String = ""
    var eventId: UUID? = nil
    var isDisabled: Bool = false
    var sortOrder: Int = 0
    var createdAt: Date
    var deletedAt: Date? = nil
    var deletedWithEvent: Bool = false

    init(id: UUID, updatedAt: Date, name: String = "", eventId: UUID? = nil,
         isDisabled: Bool = false, sortOrder: Int = 0, createdAt: Date? = nil,
         deletedAt: Date? = nil, deletedWithEvent: Bool = false) {
        self.id = id
        self.updatedAt = updatedAt
        self.name = name
        self.eventId = eventId
        self.isDisabled = isDisabled
        self.sortOrder = sortOrder
        self.createdAt = createdAt ?? updatedAt
        self.deletedAt = deletedAt
        self.deletedWithEvent = deletedWithEvent
    }

    private enum CodingKeys: String, CodingKey {
        case id, updatedAt, name, eventId, isDisabled, sortOrder, createdAt, deletedAt, deletedWithEvent
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(UUID.self, forKey: .id),
            updatedAt: try c.decode(Date.self, forKey: .updatedAt),
            name: try c.decodeIfPresent(String.self, forKey: .name) ?? "",
            eventId: try c.decodeIfPresent(UUID.self, forKey: .eventId),
            isDisabled: try c.decodeIfPresent(Bool.self, forKey: .isDisabled) ?? false,
            sortOrder: try c.decodeIfPresent(Int.self, forKey: .sortOrder) ?? 0,
            createdAt: try c.decodeIfPresent(Date.self, forKey: .createdAt),
            deletedAt: try c.decodeIfPresent(Date.self, forKey: .deletedAt),
            deletedWithEvent: try c.decodeIfPresent(Bool.self, forKey: .deletedWithEvent) ?? false
        )
    }
}

// MARK: - 商品
struct ProductRecord: Codable, Equatable {
    var id: UUID
    var updatedAt: Date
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

    init(id: UUID, updatedAt: Date, name: String = "", categoryId: UUID = missingUUID,
         eventId: UUID = missingUUID, price: Decimal = 0, stock: Int = 0, sortOrder: Int = 0,
         isDisabled: Bool = false, createdAt: Date? = nil, imageData: Data? = nil,
         deletedAt: Date? = nil, deletedWithEvent: Bool = false) {
        self.id = id
        self.updatedAt = updatedAt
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

    private enum CodingKeys: String, CodingKey {
        case id, updatedAt, name, categoryId, eventId, price, stock, sortOrder, isDisabled
        case createdAt, imageData, deletedAt, deletedWithEvent
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(UUID.self, forKey: .id),
            updatedAt: try c.decode(Date.self, forKey: .updatedAt),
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

// MARK: - 快照
struct BackupSnapshot: Codable, Equatable {
    var manifest: BackupManifest
    var events: [EventRecord] = []
    var categories: [CategoryRecord] = []
    var products: [ProductRecord] = []
    var transactions: [TransactionModel] = []
    var voids: [TransactionVoidModel] = []
    var inventoryChanges: [InventoryChangeModel] = []
    var qrCodes: [QRCodeModel] = []
    var profile: UserProfileModel? = nil
    /// 套餐照片，key 是套餐 id；檔案裡以 uuidString 當 key
    var bundleImages: [UUID: Data] = [:]

    init(manifest: BackupManifest, events: [EventRecord] = [], categories: [CategoryRecord] = [],
         products: [ProductRecord] = [], transactions: [TransactionModel] = [],
         voids: [TransactionVoidModel] = [], inventoryChanges: [InventoryChangeModel] = [],
         qrCodes: [QRCodeModel] = [], profile: UserProfileModel? = nil,
         bundleImages: [UUID: Data] = [:]) {
        self.manifest = manifest
        self.events = events
        self.categories = categories
        self.products = products
        self.transactions = transactions
        self.voids = voids
        self.inventoryChanges = inventoryChanges
        self.qrCodes = qrCodes
        self.profile = profile
        self.bundleImages = bundleImages
    }

    private enum CodingKeys: String, CodingKey {
        case manifest, events, categories, products, transactions, voids
        case inventoryChanges, qrCodes, profile, bundleImages
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        manifest = try c.decode(BackupManifest.self, forKey: .manifest)
        events = try c.decodeIfPresent([EventRecord].self, forKey: .events) ?? []
        categories = try c.decodeIfPresent([CategoryRecord].self, forKey: .categories) ?? []
        products = try c.decodeIfPresent([ProductRecord].self, forKey: .products) ?? []
        transactions = try c.decodeIfPresent([TransactionModel].self, forKey: .transactions) ?? []
        voids = try c.decodeIfPresent([TransactionVoidModel].self, forKey: .voids) ?? []
        inventoryChanges = try c.decodeIfPresent([InventoryChangeModel].self, forKey: .inventoryChanges) ?? []
        qrCodes = try c.decodeIfPresent([QRCodeModel].self, forKey: .qrCodes) ?? []
        profile = try c.decodeIfPresent(UserProfileModel.self, forKey: .profile)
        let raw = try c.decodeIfPresent([String: Data].self, forKey: .bundleImages) ?? [:]
        var images: [UUID: Data] = [:]
        for (key, data) in raw {
            guard let id = UUID(uuidString: key) else { continue }
            images[id] = data
        }
        bundleImages = images
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(manifest, forKey: .manifest)
        try c.encode(events, forKey: .events)
        try c.encode(categories, forKey: .categories)
        try c.encode(products, forKey: .products)
        try c.encode(transactions, forKey: .transactions)
        try c.encode(voids, forKey: .voids)
        try c.encode(inventoryChanges, forKey: .inventoryChanges)
        try c.encode(qrCodes, forKey: .qrCodes)
        try c.encodeIfPresent(profile, forKey: .profile)
        let raw = Dictionary(uniqueKeysWithValues: bundleImages.map { ($0.key.uuidString, $0.value) })
        try c.encode(raw, forKey: .bundleImages)
    }
}
