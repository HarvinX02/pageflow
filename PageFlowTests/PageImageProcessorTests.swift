import XCTest
import UIKit
@testable import PageFlow

final class PageImageProcessorTests: XCTestCase {
    func testGravityFindsLandscapeWithoutInterfaceOrientationAndRetainsItWhenFlat() {
        var resolver = ScannerGravityOrientation()
        XCTAssertNil(resolver.observe(x: -0.95, y: 0, z: -0.1, timestamp: 0))
        XCTAssertNil(resolver.observe(x: -0.95, y: 0, z: -0.1, timestamp: 0.1))
        XCTAssertEqual(resolver.observe(x: -0.95, y: 0, z: -0.1, timestamp: 0.3), .landscapeLeft)
        XCTAssertNil(resolver.observe(x: 0.05, y: -0.1, z: -0.99, timestamp: 0.4))
        XCTAssertEqual(resolver.orientation, .landscapeLeft)
        XCTAssertNil(resolver.observe(x: 0.7, y: -0.7, z: 0, timestamp: 0.5))
        XCTAssertEqual(resolver.orientation, .landscapeLeft)
        XCTAssertNil(resolver.observe(x: 0.95, y: 0, z: -0.1, timestamp: 0.6))
        XCTAssertEqual(resolver.observe(x: 0.95, y: 0, z: -0.1, timestamp: 0.9), .landscapeRight)
    }

    func testManualScanDirectionOverridesGravityAndAutomaticCanResume() {
        XCTAssertEqual(ScannerOrientationMode.portrait.resolved(automatic: .landscapeLeft), .portrait)
        XCTAssertEqual(ScannerOrientationMode.landscapeLeft.resolved(automatic: .portrait), .landscapeLeft)
        XCTAssertEqual(ScannerOrientationMode.landscapeRight.resolved(automatic: .portrait), .landscapeRight)
        XCTAssertEqual(ScannerOrientationMode.automatic.resolved(automatic: .landscapeRight), .landscapeRight)
    }

    func testVisualPageDetectorAcceptsAContentOnlySymbolPage() {
        let width = 24
        let height = 32
        var samples = [UInt8](repeating: 230, count: width * height)
        for row in 8..<24 {
            for column in 7..<17 where row == 8 || row == 23 || column == 7 || column == 16 {
                samples[row * width + column] = 28
            }
        }
        XCTAssertTrue(ScannerVisualPageDetector.hasStructuredContent(samples, width: width, height: height))
    }

    func testVisualPageDetectorRejectsFlatBackground() {
        let samples = [UInt8](repeating: 230, count: 24 * 32)
        XCTAssertFalse(ScannerVisualPageDetector.hasStructuredContent(samples))
    }

    func testVisualPageDetectorRejectsSmoothLightingGradient() {
        let width = 24
        let height = 32
        let samples = (0..<height).flatMap { row in
            (0..<width).map { _ in UInt8(90 + row * 4) }
        }
        XCTAssertFalse(ScannerVisualPageDetector.hasStructuredContent(samples, width: width, height: height))
    }

    func testOddWidthSpreadKeepsEveryColumnInOrder() {
        let regions = PageImageProcessor.splitRegions(width: 101, height: 200, gutter: 49)
        XCTAssertEqual(regions.count, 2)
        XCTAssertEqual(regions[0].maxX, regions[1].minX)
        XCTAssertEqual(regions[0].width + regions[1].width, 101)
        XCTAssertEqual(regions[1].maxX, 101)
        XCTAssertEqual(regions[0].height, 200)
        XCTAssertEqual(regions[1].height, 200)
    }

    func testOutOfRangeGutterStillProducesTwoNonemptyLeaves() {
        for gutter in [-10, 200] {
            let regions = PageImageProcessor.splitRegions(width: 100, height: 150, gutter: gutter)
            XCTAssertEqual(regions.count, 2)
            XCTAssertGreaterThan(regions[0].width, 0)
            XCTAssertGreaterThan(regions[1].width, 0)
            XCTAssertEqual(regions[1].maxX, 100)
        }
    }

    func testPhotoMappingRetainsGreenRegionForMatchingCameraAspect() {
        let corners = [CGPoint(x: 0.1, y: 0.9), CGPoint(x: 0.8, y: 0.85),
                       CGPoint(x: 0.9, y: 0.2), CGPoint(x: 0.15, y: 0.1)]
        XCTAssertEqual(ScannerCropGeometry.photoCorners(corners, videoAspect: 0.75, photoAspect: 0.75), corners)
    }

    func testWidescreenVideoMapsIntoFullPhotoWithoutStretching() {
        let full = [CGPoint(x: 0, y: 1), CGPoint(x: 1, y: 1),
                    CGPoint(x: 1, y: 0), CGPoint(x: 0, y: 0)]
        let mapped = ScannerCropGeometry.photoCorners(full, videoAspect: 16.0 / 9, photoAspect: 4.0 / 3)
        XCTAssertEqual(mapped[0].x, 0, accuracy: 0.0001)
        XCTAssertEqual(mapped[0].y, 0.875, accuracy: 0.0001)
        XCTAssertEqual(mapped[2].y, 0.125, accuracy: 0.0001)
        let portrait = ScannerCropGeometry.photoCorners(full, videoAspect: 9.0 / 16, photoAspect: 3.0 / 4)
        XCTAssertEqual(portrait[0].x, 0.125, accuracy: 0.0001)
        XCTAssertEqual(portrait[1].x, 0.875, accuracy: 0.0001)
        XCTAssertEqual(portrait[0].y, 1, accuracy: 0.0001)
    }

    func testBookSpineMustNotArbitrarilyChooseLeftOrRightPage() throws {
        let book = [CGPoint(x: 0.1, y: 0.9), CGPoint(x: 0.9, y: 0.9),
                    CGPoint(x: 0.9, y: 0.1), CGPoint(x: 0.1, y: 0.1)]
        XCTAssertNil(ScannerCropGeometry.singleLeaf(book, gutter: 0.5))
        let left = try XCTUnwrap(ScannerCropGeometry.singleLeaf(book, gutter: 0.5, aim: CGPoint(x: 0.3, y: 0.5)))
        let right = try XCTUnwrap(ScannerCropGeometry.singleLeaf(book, gutter: 0.5, aim: CGPoint(x: 0.7, y: 0.5)))
        XCTAssertLessThan(left[1].x, 0.5)
        XCTAssertGreaterThan(right[0].x, 0.5)
        XCTAssertEqual(left[0], book[0])
        XCTAssertEqual(right[1], book[1])
    }

    func testWideSheetWithoutBindingIsNotForcedIntoHalfPages() {
        let landscapeSheet = [CGPoint(x: 0.05, y: 0.8), CGPoint(x: 0.95, y: 0.8),
                              CGPoint(x: 0.95, y: 0.2), CGPoint(x: 0.05, y: 0.2)]
        XCTAssertEqual(ScannerCropGeometry.singlePageRegion(landscapeSheet, gutter: nil), landscapeSheet)
        XCTAssertNil(ScannerCropGeometry.singlePageRegion(landscapeSheet, gutter: 0.5))
    }

    func testBindingRequiresContinuousShadowNotScatteredText() throws {
        var pixels = [UInt8](repeating: 230, count: 24 * 32)
        for row in 4..<28 { pixels[row * 24 + 12] = 70 }
        let binding = try XCTUnwrap(ScannerCropGeometry.bindingFraction(pixels))
        XCTAssertEqual(binding, (12.5 / 24 * 0.90) + 0.05, accuracy: 0.0001)
        for row in 4..<18 { pixels[row * 24 + 12] = 230 }
        XCTAssertNil(ScannerCropGeometry.bindingFraction(pixels))
    }

    func testSpreadGutterRequiresAContinuousDarkBand() {
        let width = 256
        let height = 128
        var pixels = [UInt8](repeating: 228, count: width * height)
        for y in 16..<112 {
            for x in 126...130 { pixels[y * width + x] = 82 }
        }
        for y in stride(from: 16, to: 112, by: 7) {
            pixels[y * width + 58] = 30
            pixels[y * width + 196] = 30
        }
        let fraction = PageImageProcessor.gutterFraction(pixels, width: width, height: height)
        XCTAssertEqual(fraction ?? -1, 128.5 / 256, accuracy: 0.02)
    }

    func testSpreadGutterIgnoresScatteredText() {
        let width = 256
        let height = 128
        var pixels = [UInt8](repeating: 228, count: width * height)
        for y in stride(from: 16, to: 112, by: 5) {
            for x in 116...120 { pixels[y * width + x] = 30 }
        }
        XCTAssertNil(PageImageProcessor.gutterFraction(pixels, width: width, height: height))
    }

    func testSinglePageStorageDoesNotChooseAnotherOuterCrop() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: 120, height: 180), format: format).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 120, height: 180))
            UIColor.white.setFill()
            context.fill(CGRect(x: 20, y: 20, width: 80, height: 140))
        }
        let pages = try PageImageProcessor.prepare(image, splitSpread: false)
        XCTAssertEqual(pages.count, 1)
        XCTAssertEqual(pages[0].cgImage?.width, 120)
        XCTAssertEqual(pages[0].cgImage?.height, 180)
    }

    func testRotatedLeafCornersMapBackToMetadataUprightOriginal() {
        let point = CGPoint(x: 0.2, y: 0.3)
        let clockwise = PageImageProcessor.unrotatedPoint(point, clockwiseQuarterTurns: 1)
        XCTAssertEqual(clockwise.x, 0.3, accuracy: 0.0001)
        XCTAssertEqual(clockwise.y, 0.8, accuracy: 0.0001)
        let upsideDown = PageImageProcessor.unrotatedPoint(point, clockwiseQuarterTurns: 2)
        XCTAssertEqual(upsideDown.x, 0.8, accuracy: 0.0001)
        XCTAssertEqual(upsideDown.y, 0.7, accuracy: 0.0001)
        let counterclockwise = PageImageProcessor.unrotatedPoint(point, clockwiseQuarterTurns: 3)
        XCTAssertEqual(counterclockwise.x, 0.7, accuracy: 0.0001)
        XCTAssertEqual(counterclockwise.y, 0.2, accuracy: 0.0001)
    }

    func testSkewedBookLeafUsesProjectiveSourceMapping() {
        let quad = [PagePoint(x: 0.1, y: 0.1), PagePoint(x: 0.9, y: 0.1),
                    PagePoint(x: 0.7, y: 0.9), PagePoint(x: 0.3, y: 0.9)]
        let unit = [PagePoint(x: 0, y: 0), PagePoint(x: 1, y: 0),
                    PagePoint(x: 1, y: 1), PagePoint(x: 0, y: 1)]
        let mapped = PageImageProcessor.sourceCorners(for: unit, in: quad)
        XCTAssertEqual(mapped.count, 4)
        for (actual, expected) in zip(mapped, quad) {
            XCTAssertEqual(actual.x, expected.x, accuracy: 0.0001)
            XCTAssertEqual(actual.y, expected.y, accuracy: 0.0001)
        }
        let center = PageImageProcessor.sourceCorners(for: [PagePoint(x: 0.5, y: 0.5)], in: quad)
        XCTAssertEqual(center.first?.x ?? -1, 0.5, accuracy: 0.0001)
        XCTAssertEqual(center.first?.y ?? -1, 0.633333333, accuracy: 0.0001)
    }

    func testEnhancedImageFilterRendersWithOrWithoutDocumentFilterSupport() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: 160, height: 240), format: format).image { context in
            UIColor(red: 0.92, green: 0.88, blue: 0.78, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 160, height: 240))
            UIColor.black.setFill()
            context.fill(CGRect(x: 24, y: 52, width: 112, height: 3))
            context.fill(CGRect(x: 24, y: 76, width: 92, height: 3))
        }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("pageflow-enhanced-\(UUID().uuidString)")
            .appendingPathExtension("jpg")
        defer { try? FileManager.default.removeItem(at: url) }
        try XCTUnwrap(image.jpegData(compressionQuality: 1)).write(to: url)

        let rendered = try ImageEditProcessing.render(sourceURL: url,
                                                      corners: PagePoint.fullPage,
                                                      quarterTurns: 0,
                                                      filter: .enhanced)
        XCTAssertNotNil(rendered.cgImage)
        XCTAssertGreaterThan(rendered.size.width, 100)
        XCTAssertGreaterThan(rendered.size.height, 100)
    }

    func testEnhancedImageFilterPreservesColoredSealAndDarkInk() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: 180, height: 240), format: format).image { context in
            UIColor(red: 0.86, green: 0.84, blue: 0.78, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 180, height: 240))
            UIColor.black.setFill()
            context.fill(CGRect(x: 25, y: 48, width: 110, height: 4))
            UIColor(red: 0.72, green: 0.05, blue: 0.04, alpha: 1).setFill()
            context.fill(CGRect(x: 124, y: 142, width: 34, height: 34))
        }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("pageflow-enhanced-color-\(UUID().uuidString)")
            .appendingPathExtension("jpg")
        defer { try? FileManager.default.removeItem(at: url) }
        try XCTUnwrap(image.jpegData(compressionQuality: 1)).write(to: url)

        let original = try ImageEditProcessing.render(sourceURL: url,
                                                      corners: PagePoint.fullPage,
                                                      quarterTurns: 0,
                                                      filter: .original)
        let originalSeal = try samplePixel(try XCTUnwrap(original.cgImage), x: 141.0 / 180, y: 159.0 / 240)
        XCTAssertGreaterThan(originalSeal[0], originalSeal[1])
        XCTAssertGreaterThan(originalSeal[0], originalSeal[2])

        let rendered = try ImageEditProcessing.render(sourceURL: url,
                                                      corners: PagePoint.fullPage,
                                                      quarterTurns: 0,
                                                      filter: .enhanced)
        let cgImage = try XCTUnwrap(rendered.cgImage)
        let pixel = try samplePixel(cgImage, x: 141.0 / 180, y: 159.0 / 240)
        XCTAssertGreaterThan(pixel[0], pixel[1])
        XCTAssertGreaterThan(pixel[0], pixel[2])
    }

    private func samplePixel(_ image: CGImage, x: CGFloat, y: CGFloat) throws -> [UInt8] {
        // CGImage crops use image coordinates from the top left. Crop the seal's
        // interior before drawing so the CGContext's bottom-left origin is irrelevant.
        let sample = try XCTUnwrap(image.cropping(to: CGRect(x: (CGFloat(image.width) * x).rounded(.down),
                                                           y: (CGFloat(image.height) * y).rounded(.down),
                                                           width: 1, height: 1)))
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        var pixel = [UInt8](repeating: 0, count: 4)
        try pixel.withUnsafeMutableBytes { buffer in
            let context = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: 1, height: 1,
                                                 bitsPerComponent: 8, bytesPerRow: 4, space: colorSpace,
                                                 bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue
                                                    | CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return pixel
    }
}
