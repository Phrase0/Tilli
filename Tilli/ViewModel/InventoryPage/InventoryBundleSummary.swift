//
//  InventoryBundleSummary.swift
//  Tilli
//
//  管理商品頁的套餐／組合區（值型別，`InventoryViewModel` 依資料源目前的快照與搜尋字建立）：
//  兩區的列表、每列的副標與警告。
//

import Foundation

struct InventoryBundleSummary {
    private let bundles: [BundleModel]
    private let products: [ProductModel]
    private let productsById: [UUID: ProductModel]
    private let categories: [CategoryModel]
    private let searchText: String

    init(bundles: [BundleModel], products: [ProductModel], categories: [CategoryModel], searchText: String) {
        self.bundles = bundles
        self.products = products
        self.productsById = Dictionary(products.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.categories = categories
        self.searchText = searchText
    }

    /// 套餐區（含已下架者），依顯示順序；套用搜尋
    var fixedBundles: [BundleModel] { listed(.fixed) }

    /// 組合區（含已下架者），依顯示順序；套用搜尋
    var comboBundles: [BundleModel] { listed(.chooseAny) }

    private func listed(_ kind: BundleKind) -> [BundleModel] {
        bundles
            .filter { $0.kind == kind }
            .filter { searchText.isEmpty || $0.name.localizedCaseInsensitiveContains(searchText) }
            .sortedForDisplay()
    }

    /// 列的副標：套餐 = 成員名稱；組合 = 「任選 N 個：候選名稱」
    func summary(_ bundle: BundleModel) -> String {
        let names = bundle.memberNames(in: products)
        switch bundle.mode {
        case .fixed:
            return names
        case .chooseAny(let count):
            // 任選 %lld 個：%@
            return String.localized("bundleComboSummary \(count) \(names)")
        }
    }

    /// 警告（⚠️）；已下架的列以灰色與「已下架」標示，不重複顯示原因。
    /// 套餐：任一成員不可賣或缺貨；組合：可賣候選的庫存湊不滿 N 個（下架候選只是不計入）
    func warning(_ bundle: BundleModel) -> String? {
        guard !bundle.isDisabled else { return nil }
        switch bundle.kind {
        case .fixed:
            if case .failure(let reason) = BundleAvailability.check(
                bundle, products: productsById, categories: categories, cart: Cart()
            ) {
                return reason.displayText
            }
            return nil
        case .chooseAny:
            return BundleAvailability.comboWarning(
                bundle, products: productsById, categories: categories
            )?.displayText
        }
    }
}
