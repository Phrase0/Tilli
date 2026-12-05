import XCTest
@testable import Tilli

final class TilliSmokeTests: XCTestCase {
    /// 從這個測試檔往上找，第一個含 `Tilli.xcodeproj` 的資料夾就是專案根目錄（測試檔放哪一層都適用）
    private static func projectRoot(from file: String = #filePath) -> URL? {
        var dir = URL(fileURLWithPath: file).deletingLastPathComponent()
        while dir.path != "/" {
            if FileManager.default.fileExists(atPath: dir.appendingPathComponent("Tilli.xcodeproj").path) {
                return dir
            }
            dir = dir.deletingLastPathComponent()
        }
        return nil
    }

    func testEventMock() {
        let event = EventModel.mock()
        XCTAssertFalse(event.title.isEmpty)
        XCTAssertEqual(event.currency, "TWD")
        XCTAssertEqual(event.dateType, .single)
    }

    func testProductMock() {
        let product = ProductModel.mock()
        XCTAssertFalse(product.name.isEmpty)
        XCTAssertEqual(product.price, 100)
        XCTAssertEqual(product.stock, 10)
        XCTAssertFalse(product.isDisabled)
    }

    func testWorkspaceViewInitWithEvent() {
        let event = EventModel.mock()
        let _ = EventWorkspaceView(event: event, initialTab: .pos)
    }

    func testUserRepositorySavesAndLoadsProfileLocally() {
        let repo = UserRepository(container: TestStore.makeInMemoryContainer())
        XCTAssertNil(repo.loadProfile())
        let profile = UserProfileModel(id: UUID(), name: "小美", imageData: nil)
        XCTAssertTrue(repo.saveProfile(profile))
        XCTAssertEqual(repo.loadProfile()?.name, "小美")
    }

    func testSourceHasNoFirebaseSyncImports() throws {
        // 掃描 Tilli/ 下所有 .swift，不可出現這些 import
        let banned = ["import FirebaseAuth", "import FirebaseFirestore", "import FirebaseFunctions",
                      "import FirebaseStorage", "import GoogleSignIn", "import Alamofire", "import Kingfisher"]
        let root = try XCTUnwrap(Self.projectRoot()).appendingPathComponent("Tilli")
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)!
            .compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" && !$0.path.contains("_Deprecated") }
        XCTAssertFalse(files.isEmpty, "找不到 Tilli/ 底下的原始碼")
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for b in banned { XCTAssertFalse(text.contains(b), "\(file.lastPathComponent) 還有 \(b)") }
        }
    }
}
