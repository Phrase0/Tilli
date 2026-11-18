//
//  ProfileEditViewModel.swift
//  Tilli
//
//  Created by Peiyun on 2026/9/3.
//

import SwiftUI
import Combine

/// 「我的」頁與個人資料編輯頁共用的個人資料 ViewModel（純本機讀寫）
class ProfileEditViewModel: ObservableObject {

    @Published var profile: UserProfileModel?
    @Published var name: String = ""
    @Published var selectedImage: UIImage?
    @Published var isSaving = false
    @Published var errorMessage: String?

    private let repository: UserRepository

    /// 匯入寫入後（`localDataDidChange`）重新載入個人資料
    private var localDataObserver: AnyCancellable?

    init(repository: UserRepository = UserRepository()) {
        self.repository = repository
        localDataObserver = NotificationCenter.default.publisher(for: .localDataDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.load() }
    }

    var isNameValid: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var canSave: Bool {
        isNameValid && !isSaving
    }

    /// 目前顯示用的頭貼（編輯中選的圖優先，其次是已儲存的）
    var displayImage: UIImage? {
        selectedImage ?? profile?.image
    }

    /// 從本機重新載入個人資料，並把名稱填進編輯欄位
    func load() {
        profile = repository.loadProfile()
        name = profile?.name ?? ""
    }

    /// 儲存個人資料（沒有就建立，有就更新同一筆）
    @discardableResult
    @MainActor
    func saveProfile() -> Bool {
        guard isNameValid else { return false }

        isSaving = true
        errorMessage = nil

        let now = Date()
        var updated = profile ?? UserProfileModel(id: UUID(), name: "", imageData: nil, createdAt: now, updatedAt: now)
        updated.name = name.trimmingCharacters(in: .whitespaces)
        // 直接把選好的圖傳下去，只在 UserProfileModel.image 的 setter 裡處理一次，
        // 處理兩次會放大裁切誤差。
        if let selectedImage {
            updated.image = selectedImage
        }
        updated.updatedAt = now
        repository.saveProfile(updated)
        profile = updated

        isSaving = false
        return true
    }
}
