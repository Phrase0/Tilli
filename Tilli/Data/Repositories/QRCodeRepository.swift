//
//  QRCodeRepository.swift
//  Tilli
//
//  收款碼的新增、改名換圖、排序、軟刪除。讀取只取未刪除的、依 `sortOrder` 排序。
//

import CoreData
import Combine

class QRCodeRepository: ObservableObject {

    private let context: NSManagedObjectContext
    @Published private(set) var qrCodes: [QRCodeModel] = []

    /// 匯入寫入後（`localDataDidChange`）重新載入
    private var localDataObserver: AnyCancellable?

    init(container: NSPersistentContainer = PersistenceController.shared.container) {
        self.context = container.viewContext
        load()
        localDataObserver = NotificationCenter.default.publisher(for: .localDataDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.load() }
    }

    func load() {
        qrCodes = fetchEntities().map { $0.toModel() }
    }

    /// 新增收款碼，排在最後；擁有者是這台。存檔失敗回傳 nil（不留）
    func add(name: String, imageData: Data?, now: Date = Date()) -> QRCodeModel? {
        let nextOrder = (fetchEntities().map { Int($0.sortOrder) }.max() ?? -1) + 1
        let model = QRCodeModel(
            name: name,
            imageData: imageData,
            sortOrder: nextOrder,
            createdAt: now,
            ownership: .thisDevice(since: now, deviceName: DeviceName.current())
        )
        let entity = CDQRCodeEntity.make(from: model, in: context)
        entity.ownership = model.ownership
        let saved = context.saveOrRollback("QRCodeRepository.add")
        load()
        return saved ? model : nil
    }

    /// 改名、換圖（不改排序與刪除狀態）。找不到、別台的收款碼（不能改）或存檔失敗回傳 false
    func update(_ model: QRCodeModel) -> Bool {
        guard let entity = fetchEntities().first(where: { $0.id == model.id }),
              entity.ownership.isOwnedByThisDevice else { return false }
        entity.name = model.name
        entity.imageData = model.imageData
        let saved = context.saveOrRollback("QRCodeRepository.update")
        load()
        return saved
    }

    /// 軟刪除，圖片立刻清掉。找不到或存檔失敗回傳 false
    func delete(_ id: UUID, now: Date = Date()) -> Bool {
        guard let entity = fetchEntities().first(where: { $0.id == id }) else { return false }
        entity.deletedAt = now
        entity.imageData = nil
        let saved = context.saveOrRollback("QRCodeRepository.delete")
        load()
        return saved
    }

    /// 依傳入順序重排；沒列在 `orderedIds` 的維持原相對順序排在後面。存檔失敗回傳 false
    func reorder(_ orderedIds: [UUID]) -> Bool {
        let entities = fetchEntities()
        let rank = Dictionary(uniqueKeysWithValues: orderedIds.enumerated().map { ($1, $0) })
        let sorted = entities.sorted {
            (rank[$0.id] ?? Int.max, $0.sortOrder) < (rank[$1.id] ?? Int.max, $1.sortOrder)
        }
        for (index, entity) in sorted.enumerated() where Int(entity.sortOrder) != index {
            entity.sortOrder = Int16(clamping: index)
        }
        let saved = context.saveOrRollback("QRCodeRepository.reorder")
        load()
        return saved
    }

    /// 全部收款碼（含已軟刪除的），依排序。只給報表查名稱用；清單與收款流程用 `qrCodes`（未刪除）。
    func fetchAllIncludingDeleted() -> [QRCodeModel] {
        let request: NSFetchRequest<CDQRCodeEntity> = CDQRCodeEntity.fetchRequest()
        request.sortDescriptors = [
            NSSortDescriptor(key: "sortOrder", ascending: true),
            NSSortDescriptor(key: "createdAt", ascending: true)
        ]
        return ((try? context.fetch(request)) ?? []).map { $0.toModel() }
    }

    // MARK: - Private

    private func fetchEntities() -> [CDQRCodeEntity] {
        let request: NSFetchRequest<CDQRCodeEntity> = CDQRCodeEntity.fetchRequest()
        request.predicate = SoftDelete.notDeleted
        request.sortDescriptors = [
            NSSortDescriptor(key: "sortOrder", ascending: true),
            NSSortDescriptor(key: "createdAt", ascending: true)
        ]
        return (try? context.fetch(request)) ?? []
    }
}
