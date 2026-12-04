//
//  CategoryModel.swift
//  Tilli
//
//  Created by Peiyun on 2025/8/3.
//
import SwiftUI

struct CategoryModel: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var products: [ProductModel] = []
    var isDisabled: Bool = false
    var sortOrder: Int = 0
    var eventId: UUID?             // 所屬場次
}
