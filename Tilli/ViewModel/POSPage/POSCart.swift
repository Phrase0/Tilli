//
//  POSCart.swift
//  Tilli
//
//  收銀頁的購物車操作（值型別，由 `POSViewModel` 以 `@Published` 持有）：單點商品與套餐行的增減、
//  取消組合、移除失效行。能不能賣（下架、類別停用、套餐可用性）由 VM 先判斷，這裡只管數量與庫存佔用。
//

import Foundation

struct POSCart: Equatable {
    /// 單點商品、套餐行、本筆交易已取消的組合
    private(set) var cart = Cart() {
        didSet {
            // 購物車空了＝這位客人結束；取消組合只對這一筆有效，不可帶到下一位客人
            if cart.isEmpty && !cart.cancelledComboIds.isEmpty {
                cart.cancelledComboIds = []
            }
        }
    }

    var isEmpty: Bool { cart.isEmpty }

    func quantity(ofProduct productId: UUID) -> Int {
        cart.productQuantities[productId, default: 0]
    }

    func bundleQuantity(_ bundleId: UUID) -> Int {
        cart.bundleLines[bundleId]?.quantity ?? 0
    }

    // MARK: - 單點商品

    /// 加一個單點商品：剩餘庫存（扣掉單點與套餐行佔用）大於 0 才加。回傳是否加入
    @discardableResult
    mutating func addProduct(_ product: ProductModel) -> Bool {
        guard BundleAvailability.remainingStock(of: product, cart: cart) > 0 else { return false }
        cart.productQuantities[product.id, default: 0] += 1
        return true
    }

    /// 減一個單點商品，到 0 移除
    mutating func removeProduct(_ productId: UUID) {
        let current = cart.productQuantities[productId, default: 0]
        if current > 1 {
            cart.productQuantities[productId] = current - 1
        } else {
            cart.productQuantities[productId] = nil
        }
    }

    // MARK: - 套餐行

    /// 加一份套餐。第一份快照當下的名稱／價格／成員，回到收銀頁時用來偵測套餐被改過
    mutating func addBundle(_ bundle: BundleModel) {
        if var line = cart.bundleLines[bundle.id] {
            line.quantity += 1
            cart.bundleLines[bundle.id] = line
        } else {
            cart.bundleLines[bundle.id] = BundleCartLine(
                quantity: 1,
                nameAtAdd: bundle.name,
                priceAtAdd: bundle.price,
                productIdsAtAdd: bundle.productIds
            )
        }
    }

    /// 減一份，到 0 移除該行
    mutating func removeBundle(_ bundleId: UUID) {
        guard var line = cart.bundleLines[bundleId] else { return }
        if line.quantity > 1 {
            line.quantity -= 1
            cart.bundleLines[bundleId] = line
        } else {
            cart.bundleLines[bundleId] = nil
        }
    }

    // MARK: - 組合

    /// 取消／恢復某個組合，只對這一筆交易有效
    mutating func toggleComboCancelled(_ bundleId: UUID) {
        if cart.cancelledComboIds.contains(bundleId) {
            cart.cancelledComboIds.remove(bundleId)
        } else {
            cart.cancelledComboIds.insert(bundleId)
        }
    }

    /// 假設恢復這個組合後的購物車（算「恢復後可省多少」用，不改目前的購物車）
    func restoringCombo(_ bundleId: UUID) -> Cart {
        var restored = cart
        restored.cancelledComboIds.remove(bundleId)
        return restored
    }

    // MARK: - 失效行

    /// 移除失效套餐行；單點商品下架／刪除就移除，超過庫存就降到剩餘數量（0 即移除）
    mutating func remove(invalidBundleLines: [InvalidBundleLine], invalidProductLines: [InvalidProductLine]) {
        for line in invalidBundleLines {
            cart.bundleLines[line.bundleId] = nil
        }
        for line in invalidProductLines {
            switch line.reason {
            case .deleted, .unavailable:
                cart.productQuantities[line.productId] = nil
            case .insufficientStock(let remaining):
                cart.productQuantities[line.productId] = remaining > 0 ? remaining : nil
            }
        }
    }

    /// 清空（結帳完成或清除訂單）
    mutating func clear() {
        cart = Cart()
    }
}
