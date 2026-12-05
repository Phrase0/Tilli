//
//  ImageProcessorTests.swift
//  TilliTests
//
//  圖片處理：選圖後的正方形裁切（含非 .up 方向的照片）與存檔壓縮規格。
//

import XCTest
import UIKit
@testable import Tilli

final class ImageProcessorTests: XCTestCase {

    /// 8×4 的橫圖：左右各 2px 藍邊，中間 4×4 紅色
    private func landscapeImage(orientation: UIImage.Orientation = .up) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let base = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 4), format: format).image { ctx in
            UIColor.blue.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 4))
            UIColor.red.setFill(); ctx.fill(CGRect(x: 2, y: 0, width: 4, height: 4))
        }
        return UIImage(cgImage: base.cgImage!, scale: 1, orientation: orientation)
    }

    /// 讀某個像素的 RGBA
    private func pixel(_ image: UIImage, x: Int, y: Int) -> (r: UInt8, g: UInt8, b: UInt8) {
        let cg = image.cgImage!
        var data = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &data, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(cg, in: CGRect(x: -x, y: -(cg.height - 1 - y), width: cg.width, height: cg.height))
        return (data[0], data[1], data[2])
    }

    func testCropToSquareKeepsCenterOfLandscapeImage() {
        let cropped = ImageProcessor.cropToSquare(landscapeImage())
        XCTAssertEqual(cropped.size, CGSize(width: 4, height: 4))
        XCTAssertEqual(cropped.imageOrientation, .up)
        for (x, y) in [(0, 0), (3, 0), (0, 3), (3, 3)] {
            let p = pixel(cropped, x: x, y: y)
            XCTAssertEqual(p.r, 255, "(\(x),\(y)) 應是中間的紅色")
            XCTAssertEqual(p.b, 0, "(\(x),\(y)) 不應裁到藍邊")
        }
    }

    /// 直式拍攝的照片（imageOrientation 不是 .up）：先轉正，結果是方向 .up 的正方形
    func testCropToSquareNormalizesRotatedPhoto() {
        let rotated = landscapeImage(orientation: .right)
        XCTAssertEqual(rotated.size, CGSize(width: 4, height: 8))
        let cropped = ImageProcessor.cropToSquare(rotated)
        XCTAssertEqual(cropped.imageOrientation, .up)
        XCTAssertEqual(cropped.size.width, cropped.size.height)
        let cg = cropped.cgImage!
        XCTAssertEqual(cg.width, cg.height)
    }

    func testThumbnailIsSquareJPEGAtTargetSize() throws {
        let data = try XCTUnwrap(ImageProcessor.processForLocal(landscapeImage(), type: .thumbnail))
        XCTAssertEqual(Array(data.prefix(2)), [0xFF, 0xD8], "JPEG")
        let decoded = try XCTUnwrap(UIImage(data: data))
        XCTAssertEqual(decoded.size.width, decoded.size.height)
        XCTAssertEqual(decoded.size.width * decoded.scale, ImageType.thumbnail.targetSize * UIScreen.main.scale)
    }

    func testQRCodeIsPNG() throws {
        let data = try XCTUnwrap(ImageProcessor.processForLocal(landscapeImage(), type: .qrCode))
        XCTAssertEqual(Array(data.prefix(4)), [0x89, 0x50, 0x4E, 0x47], "PNG")
    }

    // MARK: - VM 存檔前壓縮（Model 只存 Data）

    func testQRCodeEditSaveStoresProcessedPNG() {
        let container = TestStore.makeInMemoryContainer()
        let repository = QRCodeRepository(container: container)
        let vm = QRCodeEditViewModel(code: nil)
        vm.updateDataManagers(qrCodeRepository: repository)
        vm.name = "街口"
        vm.selectedImage = landscapeImage()
        XCTAssertTrue(vm.save())
        let stored = repository.fetchAllIncludingDeleted().first?.imageData
        XCTAssertEqual(stored, ImageProcessor.processForLocal(landscapeImage(), type: .qrCode))
    }
}
