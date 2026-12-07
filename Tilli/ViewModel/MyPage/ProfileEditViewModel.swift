//
//  ProfileEditViewModel.swift
//  Tilli
//
//  Created by Peiyun on 2026/9/3.
//

import SwiftUI
import Combine

/// 「我的」頁與個人資料編輯頁共用的 ViewModel（純本機讀寫）：
/// 「我的」頁建立一份，推入個人資料編輯頁時傳過去
class ProfileEditViewModel: ObservableObject {

    @Published var profile: UserProfileModel?
    @Published var name: String = ""
    @Published var selectedImage: UIImage?
    @Published var isSaving = false
    @Published var errorMessage: String?
    /// 存檔失敗：顯示「無法儲存」，留在編輯頁、填的內容不動
    @Published var showingSaveFailed = false

    private var repository: UserRepository?
    private let defaults: UserDefaults

    /// 匯入寫入後（`localDataDidChange`）重新載入個人資料
    private var localDataObserver: AnyCancellable?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        localDataObserver = NotificationCenter.default.publisher(for: .localDataDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.load() }
    }

    /// 由「我的」頁的 onAppear 注入
    func updateDataManagers(userRepository: UserRepository) {
        repository = userRepository
    }

    /// 「我的」頁顯示的收銀裝置名稱（沒設定時是裝置型號）
    var deviceName: String {
        DeviceName.current(defaults: defaults)
    }

    /// 頭像沒有照片時顯示的名稱縮寫；沒有名稱時為空字串
    var nameInitials: String {
        profile?.nameInitials ?? ""
    }

    var isNameValid: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var canSave: Bool {
        isNameValid && !isSaving
    }

    /// 目前顯示用的頭貼（編輯中選的圖優先，其次是已儲存的）
    var displayImage: UIImage? {
        selectedImage ?? profile?.imageData.flatMap(UIImage.init(data:))
    }

    /// 從本機重新載入個人資料，並把名稱填進編輯欄位
    func load() {
        guard let repository else { return }
        profile = repository.loadProfile()
        name = profile?.name ?? ""
    }

    /// 回到「我的」頁：丟掉編輯頁沒儲存的頭貼與錯誤訊息，顯示已儲存的資料
    func reloadSaved() {
        selectedImage = nil
        errorMessage = nil
        load()
    }

    /// 儲存個人資料（沒有就建立，有就更新同一筆）。存檔失敗回傳 false 並顯示「無法儲存」，`profile` 維持已儲存的內容，編輯頁留著
    @discardableResult
    @MainActor
    func saveProfile() -> Bool {
        guard isNameValid, let repository else { return false }

        isSaving = true
        errorMessage = nil

        var updated = profile ?? UserProfileModel(id: UUID(), name: "", imageData: nil)
        updated.name = name.trimmingCharacters(in: .whitespaces)
        // 選好的原圖只在這裡處理一次（裁切、壓縮），處理兩次會放大裁切誤差
        if let selectedImage {
            updated.imageData = ImageProcessor.processForLocal(selectedImage, type: .thumbnail)
        }
        let saved = repository.saveProfile(updated)
        if saved { profile = updated } else { showingSaveFailed = true }

        isSaving = false
        return saved
    }
}
