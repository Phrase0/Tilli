import XCTest
@testable import Tilli

final class TilliSmokeTests: XCTestCase {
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
        let profile = UserProfileModel(id: UUID(), name: "小美", imageData: nil, createdAt: Date(), updatedAt: Date())
        repo.saveProfile(profile)
        XCTAssertEqual(repo.loadProfile()?.name, "小美")
    }

    func testSourceHasNoFirebaseSyncImports() throws {
        // 掃描 Tilli/ 下所有 .swift，不可出現這些 import
        let banned = ["import FirebaseAuth", "import FirebaseFirestore", "import FirebaseFunctions",
                      "import FirebaseStorage", "import GoogleSignIn", "import Alamofire", "import Kingfisher"]
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Tilli")
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)!
            .compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" && !$0.path.contains("_Deprecated") }
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for b in banned { XCTAssertFalse(text.contains(b), "\(file.lastPathComponent) 還有 \(b)") }
        }
    }
}
