//
//  BundleDeletionImpact.swift
//  Tilli
//
//  刪除商品（或類別內所有商品）對套餐／組合的影響（唯一實作）。
//  確認視窗的文字、Repository 的連帶處理都從這裡算，兩邊答案一致。
//

import Foundation

struct BundleDeletionImpact: Equatable {
    /// 含要刪的商品的套餐（成員全拿，少一個就不成立）→ 一併刪除
    let deletedBundles: [BundleModel]
    /// 拿掉要刪的商品後候選仍足夠的組合；`productIds` 已拿掉要刪的商品
    let trimmedCombos: [BundleModel]
    /// 拿掉要刪的商品後候選不足 N 的組合 → 一併刪除
    let deletedCombos: [BundleModel]

    static let none = BundleDeletionImpact(deletedBundles: [], trimmedCombos: [], deletedCombos: [])

    var isEmpty: Bool {
        deletedBundles.isEmpty && trimmedCombos.isEmpty && deletedCombos.isEmpty
    }

    /// 一併刪除的套餐與組合 id（刪照片用）
    var deletedRecordIds: [UUID] {
        (deletedBundles + deletedCombos).map(\.id)
    }

    /// - Parameters:
    ///   - productIds: 要刪的商品
    ///   - bundles: 場次的套餐與組合（已刪除的會略過）
    ///   - activeProductIds: 場次內未刪除的商品（含已下架）；組合只把這些算成剩下的候選
    static func impact(
        ofDeleting productIds: Set<UUID>,
        bundles: [BundleModel],
        activeProductIds: Set<UUID>
    ) -> BundleDeletionImpact {
        var deletedBundles: [BundleModel] = []
        var trimmedCombos: [BundleModel] = []
        var deletedCombos: [BundleModel] = []

        for bundle in bundles.activeRecords.sortedForDisplay()
        where bundle.productIds.contains(where: productIds.contains) {
            switch bundle.mode {
            case .fixed:
                deletedBundles.append(bundle)
            case .chooseAny(let count):
                var trimmed = bundle
                trimmed.productIds.removeAll(where: productIds.contains)
                let remaining = trimmed.productIds.filter(activeProductIds.contains).count
                if remaining >= count {
                    trimmedCombos.append(trimmed)
                } else {
                    deletedCombos.append(bundle)
                }
            }
        }
        return BundleDeletionImpact(
            deletedBundles: deletedBundles, trimmedCombos: trimmedCombos, deletedCombos: deletedCombos
        )
    }

    /// 套用影響後的未刪除清單：拿掉一併刪除的、換上修剪後的組合，其餘原樣、順序不變
    func applied(to bundles: [BundleModel]) -> [BundleModel] {
        let removed = Set(deletedRecordIds)
        let trimmedById = Dictionary(trimmedCombos.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return bundles
            .filter { !removed.contains($0.id) }
            .map { trimmedById[$0.id] ?? $0 }
    }

    // MARK: - 確認視窗文字

    enum Subject {
        case product
        case category
    }

    /// 確認視窗的內文：每一種影響一行，多個名稱用頓號
    func confirmationMessage(for subject: Subject) -> String {
        var lines: [String] = []
        if !deletedBundles.isEmpty {
            let names = deletedBundles.map(\.name).joinedAsList()
            // 套餐「%@」也會一起刪除。
            lines.append(String.localized("bundleDeletionImpactFixed \(names)"))
        }
        if !trimmedCombos.isEmpty {
            let names = trimmedCombos.map(\.name).joinedAsList()
            switch subject {
            case .product:
                // 組合「%@」會移除這個商品。
                lines.append(String.localized("bundleDeletionImpactComboTrimmed \(names)"))
            case .category:
                // 組合「%@」會移除這個類別的商品。
                lines.append(String.localized("bundleDeletionImpactComboTrimmedCategory \(names)"))
            }
        }
        let byCount = Dictionary(grouping: deletedCombos) { $0.requiredCount }
        for count in byCount.keys.sorted() {
            let names = (byCount[count] ?? []).map(\.name).joinedAsList()
            // 組合「%@」候選不足 %lld 件，也會一起刪除。
            lines.append(String.localized("bundleDeletionImpactComboDeleted \(names) \(count)"))
        }
        return lines.joined(separator: "\n")
    }
}
