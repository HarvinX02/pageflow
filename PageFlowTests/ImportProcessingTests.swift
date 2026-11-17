import ImageIO
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import PageFlow

final class ImportProcessingTests: XCTestCase {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("PageFlow-import-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func writeImage(to url: URL, orientation: Int = 1) throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: 80, height: 40), format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 80, height: 40))
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        }
        let bitmap = try XCTUnwrap(image.cgImage)
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL,
                                                                      UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, bitmap,
                                  [kCGImagePropertyOrientation: orientation] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }

    private func writePDF(to url: URL) throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 1200, height: 2400)).pdfData { context in
            context.beginPage()
            UIColor.black.setFill()
            context.cgContext.fill(CGRect(x: 100, y: 100, width: 300, height: 100))
            context.beginPage(withBounds: CGRect(x: 0, y: 0, width: 2400, height: 1200), pageInfo: [:])
            UIColor.blue.setFill()
            context.cgContext.fill(CGRect(x: 100, y: 100, width: 300, height: 100))
        }
        try data.write(to: url)
    }

    func testEXIFRotationIsAppliedToImportedBitmap() throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("sideways.jpg")
        try writeImage(to: url, orientation: 6)
        var size = CGSize.zero
        var orientation = UIImage.Orientation.right
        let summary = try ImportProcessing.process(urls: [url], onImage: { image, _ in
            size = image.size
            orientation = image.imageOrientation
        }, progress: { _, _ in })
        XCTAssertEqual(summary.importedPages, 1)
        XCTAssertTrue(summary.failedItems.isEmpty)
        XCTAssertEqual(size, CGSize(width: 40, height: 80))
        XCTAssertEqual(orientation, .up)
    }

    func testPDFIsRenderedPageByPageWithBoundedSizesAndProgress() throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("two-pages.pdf")
        try writePDF(to: url)
        var sizes: [CGSize] = []
        var names: [String] = []
        var fractions: [Double] = []
        let summary = try ImportProcessing.process(urls: [url], onImage: { image, name in
            sizes.append(image.size)
            names.append(name)
            XCTAssertLessThanOrEqual(max(image.size.width, image.size.height), 3000)
            XCTAssertLessThanOrEqual(image.size.width * image.size.height, 12_000_000)
        }, progress: { fraction, _ in fractions.append(fraction) })
        XCTAssertEqual(summary.importedPages, 2)
        XCTAssertTrue(summary.failedItems.isEmpty)
        XCTAssertEqual(sizes, [CGSize(width: 1500, height: 3000), CGSize(width: 3000, height: 1500)])
        XCTAssertTrue(names[0].contains("第 1 页"))
        XCTAssertTrue(names[1].contains("第 2 页"))
        XCTAssertEqual(fractions.last, 1)
        XCTAssertTrue(zip(fractions, fractions.dropFirst()).allSatisfy { pair in pair.0 <= pair.1 })
    }

    func testDamagedInputDoesNotPreventNextGoodPhoto() throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let bad = directory.appendingPathComponent("broken.jpg")
        let good = directory.appendingPathComponent("good.jpg")
        try Data("not an image".utf8).write(to: bad)
        try writeImage(to: good)
        var names: [String] = []
        let summary = try ImportProcessing.process(urls: [bad, good], onImage: { _, name in names.append(name) },
                                                    progress: { _, _ in })
        XCTAssertEqual(summary.importedPages, 1)
        XCTAssertEqual(summary.failedItems.count, 1)
        XCTAssertTrue(summary.failedItems[0].contains("broken.jpg"))
        XCTAssertEqual(names, ["good.jpg"])
    }

    func testCallbackFailureKeepsEarlierPDFPageAndContinuesNextFile() throws {
        enum SaveFailure: Error { case fullDisk }
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let pdf = directory.appendingPathComponent("book.pdf")
        let photo = directory.appendingPathComponent("photo.jpg")
        try writePDF(to: pdf)
        try writeImage(to: photo)
        var saved: [String] = []
        let summary = try ImportProcessing.process(urls: [pdf, photo], onImage: { _, name in
            if name.contains("第 2 页") { throw SaveFailure.fullDisk }
            saved.append(name)
        }, progress: { _, _ in })
        XCTAssertEqual(summary.importedPages, 2)
        XCTAssertEqual(summary.failedItems.count, 1)
        XCTAssertTrue(saved.first?.contains("第 1 页") == true)
        XCTAssertEqual(saved.last, "photo.jpg")
    }
}
