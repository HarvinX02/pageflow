import UIKit
import XCTest
@testable import PageFlow

final class CropGeometryTests: XCTestCase {
    func testConvexPageAndFullImageAreValid() {
        XCTAssertTrue(CropGeometry.isValid(CropGeometry.fullImage))
        XCTAssertTrue(CropGeometry.isValid([
            PagePoint(x: 0.1, y: 0.1), PagePoint(x: 0.9, y: 0.15),
            PagePoint(x: 0.8, y: 0.9), PagePoint(x: 0.12, y: 0.8)
        ]))
    }

    func testCrossedConcaveAndTinyRegionsAreRejected() {
        XCTAssertFalse(CropGeometry.isValid([
            PagePoint(x: 0, y: 0), PagePoint(x: 1, y: 1),
            PagePoint(x: 1, y: 0), PagePoint(x: 0, y: 1)
        ]))
        XCTAssertFalse(CropGeometry.isValid([
            PagePoint(x: 0, y: 0), PagePoint(x: 1, y: 0),
            PagePoint(x: 0.1, y: 0.1), PagePoint(x: 0, y: 1)
        ]))
        XCTAssertFalse(CropGeometry.isValid([
            PagePoint(x: 0.4, y: 0.4), PagePoint(x: 0.41, y: 0.4),
            PagePoint(x: 0.41, y: 0.41), PagePoint(x: 0.4, y: 0.41)
        ]))
    }

    func testFitRectAndClampedDragUseImageCoordinates() {
        let rect = CropGeometry.imageRect(imageSize: CGSize(width: 600, height: 1200),
                                         canvasSize: CGSize(width: 400, height: 600))
        XCTAssertEqual(rect.width / rect.height, 0.5, accuracy: 0.0001)
        let center = CropGeometry.normalized(CGPoint(x: rect.midX, y: rect.midY), in: rect)
        XCTAssertEqual(center.x, 0.5, accuracy: 0.0001)
        XCTAssertEqual(center.y, 0.5, accuracy: 0.0001)
        let outside = CropGeometry.normalized(CGPoint(x: rect.minX - 100, y: rect.maxY + 100), in: rect)
        XCTAssertEqual(outside, PagePoint(x: 0, y: 1))
    }

    func testMetadataRotationProducesUprightPixelsAndSwappedSize() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let original = UIGraphicsImageRenderer(size: CGSize(width: 120, height: 60), format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 120, height: 60))
        }
        let bitmap = try XCTUnwrap(original.cgImage)
        let normalized = CropGeometry.metadataUpright(UIImage(cgImage: bitmap, scale: 1, orientation: .right))
        XCTAssertEqual(normalized.imageOrientation, .up)
        XCTAssertEqual(normalized.cgImage?.width, 60)
        XCTAssertEqual(normalized.cgImage?.height, 120)
    }
}

final class PageQualityReadingTests: XCTestCase {
    private func solid(_ color: UIColor) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: 128, height: 128), format: format).image { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 128, height: 128))
        }
    }

    func testDarkImageReportsDarknessWithLowDetail() throws {
        let quality = try XCTUnwrap(PageQualityReading.measure(solid(.black)))
        XCTAssertEqual(quality.meanBrightness, 0, accuracy: 0.01)
        XCTAssertEqual(quality.darkFraction, 1, accuracy: 0.01)
        XCTAssertEqual(quality.highlightFraction, 0, accuracy: 0.01)
        XCTAssertEqual(quality.detailScore, 0, accuracy: 0.01)
    }

    func testBlankWhitePageHasHighBrightnessAndNoDetail() throws {
        let quality = try XCTUnwrap(PageQualityReading.measure(solid(.white)))
        XCTAssertEqual(quality.meanBrightness, 1, accuracy: 0.01)
        XCTAssertEqual(quality.darkFraction, 0, accuracy: 0.01)
        XCTAssertEqual(quality.highlightFraction, 1, accuracy: 0.01)
        XCTAssertEqual(quality.detailScore, 0, accuracy: 0.01)
    }

    func testPrintedEdgesHaveMoreDetailThanBlankPaper() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let striped = UIGraphicsImageRenderer(size: CGSize(width: 128, height: 128), format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 128, height: 128))
            UIColor.black.setFill()
            for y in stride(from: 12, to: 116, by: 12) {
                context.fill(CGRect(x: 10, y: y, width: 108, height: 3))
            }
        }
        let quality = try XCTUnwrap(PageQualityReading.measure(striped))
        XCTAssertGreaterThan(quality.detailScore, 60)
        XCTAssertGreaterThan(quality.darkFraction, 0.05)
        XCTAssertLessThan(quality.darkFraction, 0.5)
    }
}
