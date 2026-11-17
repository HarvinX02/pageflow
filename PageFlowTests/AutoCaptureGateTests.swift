import CoreGraphics
import PDFKit
import UIKit
import XCTest
@testable import PageFlow

final class AutoCaptureGateTests: XCTestCase {
    private let page = [
        CGPoint(x: 0.1, y: 0.9), CGPoint(x: 0.9, y: 0.9),
        CGPoint(x: 0.9, y: 0.1), CGPoint(x: 0.1, y: 0.1)
    ]

    private func fingerprint(divisor: Int) -> [UInt8] {
        (0..<256).map { $0 % divisor == 0 ? 25 : 220 }
    }

    private func frame(_ time: TimeInterval, fingerprint: [UInt8], corners: [CGPoint]? = nil)
        -> AutoCaptureGate.Observation {
        .init(timestamp: time, corners: corners ?? page, fingerprint: fingerprint)
    }

    func testCapturesStablePageOnceAndWaitsForDifferentPage() {
        var gate = AutoCaptureGate()
        let first = fingerprint(divisor: 7)
        let second = fingerprint(divisor: 11)

        XCTAssertEqual(gate.observe(frame(0, fingerprint: first), autoEnabled: true), .holdStill)
        XCTAssertEqual(gate.observe(frame(0.10, fingerprint: first), autoEnabled: true), .holdStill)
        XCTAssertEqual(gate.observe(frame(0.20, fingerprint: first), autoEnabled: true), .holdStill)
        XCTAssertEqual(gate.observe(frame(0.30, fingerprint: first), autoEnabled: true), .captureNow)
        gate.finishCapture(success: true, at: 0.30)

        XCTAssertEqual(gate.observe(frame(0.65, fingerprint: first), autoEnabled: true), .waitingForTurn)
        XCTAssertEqual(gate.observe(nil, autoEnabled: true), .searching)
        XCTAssertEqual(gate.observe(nil, autoEnabled: true), .searching)
        XCTAssertEqual(gate.observe(frame(1.0, fingerprint: first), autoEnabled: true), .waitingForTurn)

        XCTAssertEqual(gate.observe(frame(1.2, fingerprint: second), autoEnabled: true), .coolingDown)
        XCTAssertEqual(gate.observe(frame(1.6, fingerprint: second), autoEnabled: true), .coolingDown)
        XCTAssertEqual(gate.observe(frame(1.79, fingerprint: second), autoEnabled: true), .coolingDown)
        XCTAssertEqual(gate.observe(frame(1.85, fingerprint: second), autoEnabled: true), .captureNow)
    }

    func testCaptureIntervalStartsAtCompletedPhotoAndResumesWithoutToggling() {
        var gate = AutoCaptureGate()
        let first = fingerprint(divisor: 7)
        let second = fingerprint(divisor: 11)
        _ = gate.observe(frame(10, fingerprint: first), autoEnabled: true)
        _ = gate.observe(frame(10.1, fingerprint: first), autoEnabled: true)
        XCTAssertEqual(gate.observe(frame(10.4, fingerprint: first), autoEnabled: true), .captureNow)
        gate.finishCapture(success: true, at: 12)
        XCTAssertEqual(gate.observe(frame(12.1, fingerprint: second), autoEnabled: true), .coolingDown)
        XCTAssertEqual(gate.observe(frame(12.5, fingerprint: second), autoEnabled: true), .coolingDown)
        XCTAssertEqual(gate.observe(frame(13.499, fingerprint: second), autoEnabled: true), .coolingDown)
        XCTAssertFalse(gate.beginManualCapture(at: 13.499))
        XCTAssertEqual(gate.observe(frame(13.5, fingerprint: second), autoEnabled: true), .captureNow)
    }

    func testPauseAndModeResetCannotBypassCaptureInterval() {
        var gate = AutoCaptureGate()
        XCTAssertTrue(gate.beginManualCapture(at: 5))
        gate.finishCapture(success: true, at: 5.2)
        gate.pause()
        XCTAssertFalse(gate.beginManualCapture(at: 5.8))
        gate.reset()
        XCTAssertFalse(gate.beginManualCapture(at: 6.69))
        XCTAssertTrue(gate.beginManualCapture(at: 6.71))
    }

    func testFailedCaptureDoesNotCreateSuccessfulPhotoInterval() {
        var gate = AutoCaptureGate()
        XCTAssertTrue(gate.beginManualCapture(at: 2))
        gate.finishCapture(success: false, at: 2.2)
        XCTAssertTrue(gate.beginManualCapture(at: 2.3))
    }

    func testMovementRestartsStabilityTimer() {
        var gate = AutoCaptureGate()
        let image = fingerprint(divisor: 7)
        let moved = page.map { CGPoint(x: $0.x + 0.04, y: $0.y) }

        XCTAssertEqual(gate.observe(frame(0, fingerprint: image), autoEnabled: true), .holdStill)
        XCTAssertEqual(gate.observe(frame(0.2, fingerprint: image), autoEnabled: true), .holdStill)
        XCTAssertEqual(gate.observe(frame(0.4, fingerprint: image, corners: moved), autoEnabled: true), .holdStill)
        XCTAssertEqual(gate.observe(frame(0.6, fingerprint: image, corners: moved), autoEnabled: true), .holdStill)
        XCTAssertEqual(gate.observe(frame(0.9, fingerprint: image, corners: moved), autoEnabled: true), .captureNow)
    }

    func testManualCaptureBlocksAutomaticDuplicate() {
        var gate = AutoCaptureGate()
        let image = fingerprint(divisor: 7)
        _ = gate.observe(frame(0, fingerprint: image), autoEnabled: false)
        XCTAssertTrue(gate.beginManualCapture(at: 0))
        XCTAssertFalse(gate.beginManualCapture(at: 0))
        gate.finishCapture(success: true, at: 0)

        XCTAssertEqual(gate.observe(frame(0.6, fingerprint: image), autoEnabled: true), .waitingForTurn)
    }

    func testMatchingOpeningAndFingerprintBlocksTheNextDuplicateCapture() {
        var gate = AutoCaptureGate()
        let first = fingerprint(divisor: 7)
        let opening = "这是同一页的起始文字"

        _ = gate.observe(.init(timestamp: 0, corners: page, fingerprint: first, textOpening: opening),
                         autoEnabled: true)
        _ = gate.observe(.init(timestamp: 0.1, corners: page, fingerprint: first, textOpening: opening),
                         autoEnabled: true)
        XCTAssertEqual(gate.observe(.init(timestamp: 0.3, corners: page, fingerprint: first,
                                         textOpening: opening), autoEnabled: true), .captureNow)
        gate.finishCapture(success: true, at: 0.3)

        XCTAssertEqual(gate.observe(.init(timestamp: 1.85, corners: page, fingerprint: first,
                                         textOpening: opening), autoEnabled: true), .waitingForTurn)
    }

    func testBriefDetectionLossAndSmallJitterDoNotDelayFirstPage() {
        var gate = AutoCaptureGate()
        let image = fingerprint(divisor: 7)
        var brighter = image
        for index in 0..<100 { brighter[index] += 32 }
        let shifted = page.map { CGPoint(x: $0.x + 0.012, y: $0.y) }

        XCTAssertEqual(gate.observe(frame(0, fingerprint: image), autoEnabled: true), .holdStill)
        XCTAssertEqual(gate.observe(frame(0.10, fingerprint: brighter, corners: shifted),
                                    autoEnabled: true), .holdStill)
        XCTAssertEqual(gate.observe(nil, autoEnabled: true), .searching)
        XCTAssertEqual(gate.observe(frame(0.20, fingerprint: image), autoEnabled: true), .holdStill)
        XCTAssertEqual(gate.observe(frame(0.30, fingerprint: brighter, corners: shifted),
                                    autoEnabled: true), .captureNow)
    }

    func testExposureChangeDuringPhotoProcessingDoesNotScanPageAgain() {
        var gate = AutoCaptureGate()
        let image = fingerprint(divisor: 7)
        var brighter = image
        for index in 0..<100 { brighter[index] += 32 }

        _ = gate.observe(frame(0, fingerprint: image), autoEnabled: true)
        _ = gate.observe(frame(0.10, fingerprint: image), autoEnabled: true)
        _ = gate.observe(frame(0.20, fingerprint: image), autoEnabled: true)
        XCTAssertEqual(gate.observe(frame(0.30, fingerprint: image), autoEnabled: true), .captureNow)
        XCTAssertEqual(gate.observe(frame(0.40, fingerprint: brighter), autoEnabled: true), .capturing)
        gate.finishCapture(success: true, at: 0.40)

        XCTAssertEqual(gate.observe(frame(0.50, fingerprint: brighter), autoEnabled: true), .waitingForTurn)
        XCTAssertEqual(gate.observe(frame(0.60, fingerprint: brighter), autoEnabled: true), .waitingForTurn)
        XCTAssertEqual(gate.observe(frame(0.80, fingerprint: brighter), autoEnabled: true), .waitingForTurn)
    }

    func testResumeRequiresFreshStableWindowAndKeepsLastPageFingerprint() {
        var gate = AutoCaptureGate()
        let first = fingerprint(divisor: 7)
        let second = fingerprint(divisor: 11)

        _ = gate.observe(frame(0, fingerprint: first), autoEnabled: true)
        _ = gate.observe(frame(0.10, fingerprint: first), autoEnabled: true)
        gate.pause()
        XCTAssertEqual(gate.observe(frame(10, fingerprint: first), autoEnabled: true), .holdStill)
        XCTAssertEqual(gate.observe(frame(10.10, fingerprint: first), autoEnabled: true), .holdStill)
        XCTAssertEqual(gate.observe(frame(10.30, fingerprint: first), autoEnabled: true), .captureNow)
        gate.finishCapture(success: true, at: 10.30)

        gate.pause()
        XCTAssertEqual(gate.observe(frame(20, fingerprint: first), autoEnabled: true), .waitingForTurn)
        XCTAssertEqual(gate.observe(frame(20.10, fingerprint: second), autoEnabled: true), .holdStill)
        XCTAssertEqual(gate.observe(frame(20.50, fingerprint: second), autoEnabled: true), .holdStill)
        XCTAssertEqual(gate.observe(frame(20.60, fingerprint: second), autoEnabled: true), .captureNow)
    }
    func testSimilarBookPageContinuesAfterObservedTurnAndOneSecondInterval() {
        var gate = AutoCaptureGate()
        let first = [UInt8](repeating: 200, count: 256)
        var similar = first
        for index in 0..<16 { similar[index] = 160 }
        _ = gate.observe(frame(0, fingerprint: first), autoEnabled: true)
        _ = gate.observe(frame(0.1, fingerprint: first), autoEnabled: true)
        XCTAssertEqual(gate.observe(frame(0.3, fingerprint: first), autoEnabled: true), .captureNow)
        gate.finishCapture(success: true, at: 0.3)
        _ = gate.observe(nil, autoEnabled: true)
        _ = gate.observe(nil, autoEnabled: true)
        XCTAssertEqual(gate.observe(frame(0.8, fingerprint: similar), autoEnabled: true), .coolingDown)
        XCTAssertEqual(gate.observe(frame(1.0, fingerprint: similar), autoEnabled: true), .coolingDown)
        XCTAssertEqual(gate.observe(frame(1.29, fingerprint: similar), autoEnabled: true), .coolingDown)
        XCTAssertEqual(gate.observe(frame(1.8, fingerprint: similar), autoEnabled: true), .captureNow)
    }

    func testWeakChangeWithoutTurnDoesNotCaptureAndUniformExposureAfterLossDoesNotCapture() {
        var gate = AutoCaptureGate()
        let first = [UInt8](repeating: 200, count: 256)
        var similar = first
        for index in 0..<16 { similar[index] = 160 }
        _ = gate.observe(frame(0, fingerprint: first), autoEnabled: true)
        _ = gate.observe(frame(0.1, fingerprint: first), autoEnabled: true)
        _ = gate.observe(frame(0.3, fingerprint: first), autoEnabled: true)
        gate.finishCapture(success: true, at: 0.3)
        for time in [1.4, 1.6, 1.9] {
            XCTAssertEqual(gate.observe(frame(time, fingerprint: similar), autoEnabled: true), .waitingForTurn)
        }
        _ = gate.observe(nil, autoEnabled: true)
        _ = gate.observe(nil, autoEnabled: true)
        let brighter = [UInt8](repeating: 225, count: 256)
        for time in [2.1, 2.3, 2.6] {
            XCTAssertEqual(gate.observe(frame(time, fingerprint: brighter), autoEnabled: true), .waitingForTurn)
        }
    }

    func testStableImageDoesNotWaitForeverForAutofocusFlagToClear() {
        var gate = AutoCaptureGate()
        let image = fingerprint(divisor: 7)
        func focusingFrame(_ time: TimeInterval) -> AutoCaptureGate.Observation {
            .init(timestamp: time, corners: page, fingerprint: image, cameraIsFocusing: true)
        }
        _ = gate.observe(focusingFrame(0), autoEnabled: true)
        _ = gate.observe(focusingFrame(0.1), autoEnabled: true)
        XCTAssertEqual(gate.observe(focusingFrame(0.3), autoEnabled: true), .captureNow)
    }

    func testSmallSkewedPageExplainsWhyVisibleRectangleCannotCapture() {
        var gate = AutoCaptureGate()
        let skewed = [CGPoint(x: 0.3, y: 0.7), CGPoint(x: 0.7, y: 0.7),
                      CGPoint(x: 0.52, y: 0.3), CGPoint(x: 0.48, y: 0.3)]
        XCTAssertEqual(gate.observe(frame(1, fingerprint: fingerprint(divisor: 7), corners: skewed),
                                    autoEnabled: true), .searching)
        XCTAssertEqual(gate.waitingReason, .pageTooSmall)
        XCTAssertEqual(gate.observe(nil, autoEnabled: true), .searching)
        XCTAssertEqual(gate.waitingReason, .noPage)
    }

    func testPrintedTextWithSmallCornerJitterReachesStableCapture() {
        var gate = AutoCaptureGate()
        for (index, shift) in [0.0, 0.002, -0.0015, 0.001].enumerated() {
            let corners = page.map { CGPoint(x: $0.x + CGFloat(shift), y: $0.y) }
            let fingerprint = ScannerPageFingerprint.sample(corners: corners) { point in
                let x = Int(point.x * 768), y = Int(point.y * 1024)
                var total = 0
                for dy in -1...1 {
                    for dx in -1...1 {
                        total += (x + dx) % 17 < 5 && (y + dy) % 23 < 12 ? 35 : 235
                    }
                }
                return UInt8(total / 9)
            }
            let outcome = gate.observe(frame(Double(index) * 0.1, fingerprint: fingerprint, corners: corners),
                                       autoEnabled: true)
            XCTAssertEqual(outcome, index == 3 ? .captureNow : .holdStill)
        }
    }

    func testDifferentPrintedPageCapturesWhenTheEntireTurnFallsBetweenFrames() throws {
        var gate = AutoCaptureGate()
        let first = try sampledTextPage(variant: 0)
        let second = try sampledTextPage(variant: 1, shift: 0.001)
        let difference = ScannerPageFingerprint.distance(first, second)
        XCTAssertGreaterThan(difference, 0.018)
        XCTAssertLessThan(difference, 0.075, "Fixture must not rely on a large motion event")
        _ = gate.observe(frame(0, fingerprint: first), autoEnabled: true)
        _ = gate.observe(frame(0.1, fingerprint: first), autoEnabled: true)
        XCTAssertEqual(gate.observe(frame(0.3, fingerprint: first), autoEnabled: true), .captureNow)
        gate.finishCapture(success: true, at: 0.3)
        let shifted = page.map { CGPoint(x: $0.x + 0.001, y: $0.y) }
        for time in [1.4, 1.55, 1.7] {
            XCTAssertEqual(gate.observe(frame(time, fingerprint: second, corners: shifted),
                                        autoEnabled: true), .waitingForTurn)
        }
        XCTAssertEqual(gate.observe(frame(1.85, fingerprint: second, corners: shifted),
                                    autoEnabled: true), .waitingForTurn)
        XCTAssertEqual(gate.observe(frame(2.35, fingerprint: second, corners: shifted),
                                    autoEnabled: true), .captureNow)
    }

    func testPrintedPageJitterAndContrastChangesCannotUnlockByWaiting() throws {
        let first = try sampledTextPage(variant: 0)
        let candidates = [
            try sampledTextPage(variant: 0, shift: 0.002),
            try sampledTextPage(variant: 0, gain: 0.7, offset: 25),
            try sampledTextPage(variant: 0, illuminationStep: 18)
        ]
        for candidate in candidates {
            var gate = AutoCaptureGate()
            _ = gate.observe(frame(0, fingerprint: first), autoEnabled: true)
            _ = gate.observe(frame(0.1, fingerprint: first), autoEnabled: true)
            XCTAssertEqual(gate.observe(frame(0.3, fingerprint: first), autoEnabled: true), .captureNow)
            gate.finishCapture(success: true, at: 0.3)
            for time in stride(from: 1.4, through: 4.0, by: 0.15) {
                XCTAssertEqual(gate.observe(frame(time, fingerprint: candidate), autoEnabled: true),
                               .waitingForTurn)
            }
        }
    }

    func testPrintedPageContinuesAfterObservedTurnAtEndOfCooldown() throws {
        var gate = AutoCaptureGate()
        let first = try sampledTextPage(variant: 0)
        let second = try sampledTextPage(variant: 1)
        _ = gate.observe(frame(0, fingerprint: first), autoEnabled: true)
        _ = gate.observe(frame(0.1, fingerprint: first), autoEnabled: true)
        XCTAssertEqual(gate.observe(frame(0.3, fingerprint: first), autoEnabled: true), .captureNow)
        gate.finishCapture(success: true, at: 0.3)
        _ = gate.observe(nil, autoEnabled: true)
        _ = gate.observe(nil, autoEnabled: true)
        for time in [0.8, 1.2, 1.79] {
            XCTAssertEqual(gate.observe(frame(time, fingerprint: second), autoEnabled: true), .coolingDown)
        }
        XCTAssertEqual(gate.observe(frame(1.8, fingerprint: second), autoEnabled: true), .captureNow)
    }

    func testLargeGlobalContrastChangeDoesNotMasqueradeAsPhysicalPageTurn() {
        var gate = AutoCaptureGate()
        let first: [UInt8] = (0..<768).map { $0 % 2 == 0 ? 40 : 220 }
        let lowerContrast: [UInt8] = (0..<768).map { $0 % 2 == 0 ? 85 : 175 }
        _ = gate.observe(frame(0, fingerprint: first), autoEnabled: true)
        _ = gate.observe(frame(0.1, fingerprint: first), autoEnabled: true)
        XCTAssertEqual(gate.observe(frame(0.3, fingerprint: first), autoEnabled: true), .captureNow)
        gate.finishCapture(success: true, at: 0.3)
        for time in [1.4, 1.6, 1.8, 2.0, 2.3, 3.0] {
            XCTAssertEqual(gate.observe(frame(time, fingerprint: lowerContrast), autoEnabled: true),
                           .waitingForTurn)
        }
    }

    /// Draw actual glyphs into a camera-sized grayscale image, then use the production
    /// area sampler. The two pages share typography and margins but contain different text.
    private func sampledTextPage(variant: Int, shift: CGFloat = 0, gain: Double = 1,
                                 offset: Double = 0, illuminationStep: Double = 0) throws -> [UInt8] {
        let width = 768, height = 1024
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: CGFloat(width), height: CGFloat(height)), format: format).image { context in
            UIColor(white: 235.0 / 255, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
            let text = [
                "Reading a book reveals new ideas and different views.",
                "A turning page brings another chapter into clear focus.",
                "The camera records words while the reader turns pages.",
                "The next section explores patterns, shapes and details."
            ]
            for row in 0..<32 {
                let indented = row % 7 == variant % 7
                let sentence = text[(row + variant) % text.count]
                let line = indented ? String(sentence.prefix(24)) : sentence
                (line as NSString).draw(at: CGPoint(x: indented ? 119 : 95, y: CGFloat(100 + row * 25)),
                                       withAttributes: [.font: UIFont.systemFont(ofSize: 22),
                                                        .foregroundColor: UIColor(white: 55.0 / 255, alpha: 1)])
            }
        }
        var pixels = [UInt8](repeating: 0, count: width * height)
        let cgImage = try XCTUnwrap(image.cgImage)
        try pixels.withUnsafeMutableBytes { buffer in
            let context = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: width, height: height,
                                                  bitsPerComponent: 8, bytesPerRow: width,
                                                  space: CGColorSpaceCreateDeviceGray(),
                                                  bitmapInfo: CGImageAlphaInfo.none.rawValue))
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        }
        let corners = page.map { CGPoint(x: $0.x + shift, y: $0.y) }
        return ScannerPageFingerprint.sample(corners: corners) { point in
            let x = Int(point.x * CGFloat(width)), y = Int(point.y * CGFloat(height))
            var total = 0
            for dy in -1...1 {
                for dx in -1...1 {
                    let value = Double(pixels[(y + dy) * width + x + dx]) * gain + offset
                        + (y < height / 2 ? illuminationStep : 0)
                    total += Int(min(255, max(0, value)))
                }
            }
            return UInt8(total / 9)
        }
    }
}

final class OCRParagraphFormatterTests: XCTestCase {
    private func line(_ text: String, x: CGFloat = 0.1, y: CGFloat,
                      width: CGFloat = 0.8) -> OCRTextLine {
        OCRTextLine(text: text, box: CGRect(x: x, y: y, width: width, height: 0.03))
    }

    func testChineseLinesJoinAndIndentedLineStartsParagraph() {
        let lines = [
            line("这是第一段的", y: 0.80),
            line("第二行。", y: 0.76, width: 0.75),
            line("这是第二段的", x: 0.14, y: 0.72, width: 0.76),
            line("内容。", y: 0.68)
        ]

        XCTAssertEqual(
            OCRParagraphFormatter.format(lines),
            "这是第一段的第二行。\n\n这是第二段的内容。"
        )
    }

    func testShortLineAndWideGapStartParagraphs() {
        let lines = [
            line("第一行", y: 0.80),
            line("第一段末尾。", y: 0.76, width: 0.50),
            line("第二段开头", y: 0.72),
            line("第三段", y: 0.55)
        ]

        XCTAssertEqual(
            OCRParagraphFormatter.format(lines),
            "第一行第一段末尾。\n\n第二段开头\n\n第三段"
        )
    }

    func testEnglishLinesAreSortedAndSeparatedBySpaces() {
        let lines = [
            line("a sample.", y: 0.76),
            line("This is", y: 0.80),
            line("  ", y: 0.72)
        ]

        XCTAssertEqual(OCRParagraphFormatter.format(lines), "This is a sample.")
    }
}

final class TextPDFExporterTests: XCTestCase {
    func testTextPDFContainsSelectableParagraphsAcrossPages() throws {
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("PageFlow-text-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: destination) }
        let paragraph = "这是一段用于验证纯文字导出的正文。"
        let text = Array(repeating: paragraph, count: 180).joined(separator: "\n\n")

        try PDFExporter.renderText(text, paper: .a5, to: destination)

        let document = try XCTUnwrap(PDFDocument(url: destination))
        XCTAssertGreaterThan(document.pageCount, 1)
        XCTAssertTrue(document.string?.contains(paragraph) == true)
    }
}

final class ScanDocumentCompatibilityTests: XCTestCase {
    func testExistingDocumentWithoutWatermarkSettingStillDecodes() throws {
        let oldIndex = #"{"id":"00000000-0000-0000-0000-000000000001","title":"旧扫描","createdAt":0,"pages":[]}"#
        let document = try JSONDecoder().decode(ScanDocument.self, from: Data(oldIndex.utf8))

        XCTAssertEqual(document.title, "旧扫描")
        XCTAssertNil(document.watermarkText)
    }
}

final class ScanLibraryBatchDeleteTests: XCTestCase {
    private struct TestIndex: Codable {
        let documents: [ScanDocument]
        let activeDocumentID: UUID?
    }

    func testBatchDeletionRetainsRecoverableImages() async throws {
        let baseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("PageFlow-delete-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: baseURL) }
        let rootURL = baseURL.appendingPathComponent("PageFlow", isDirectory: true)
        let pagesURL = rootURL.appendingPathComponent("Pages", isDirectory: true)
        let indexURL = rootURL.appendingPathComponent("library.json")
        try FileManager.default.createDirectory(at: pagesURL, withIntermediateDirectories: true)

        let pages = (1...3).map { number in
            ScanPage(id: UUID(), capturedAt: Date(),
                     imageFileName: "page-\(number).jpg", recognizedText: "Page \(number)")
        }
        let document = ScanDocument(id: UUID(), title: "Batch delete", createdAt: Date(),
                                    pages: pages, watermarkText: nil)
        try JSONEncoder().encode(TestIndex(documents: [document], activeDocumentID: document.id))
            .write(to: indexURL, options: .atomic)
        for page in pages {
            try Data([1]).write(to: pagesURL.appendingPathComponent(page.imageFileName))
            let thumbnail = (page.imageFileName as NSString).deletingPathExtension + "-thumb.jpg"
            try Data([1]).write(to: pagesURL.appendingPathComponent(thumbnail))
        }

        let library = await MainActor.run { ScanLibrary(baseURL: baseURL) }
        let selected = Set([pages[0].id, pages[2].id])
        try await MainActor.run { try library.removePages(selected) }
        let remaining = await MainActor.run { library.activePages.map(\.id) }
        XCTAssertEqual(remaining, [pages[1].id])

        do {
            try await MainActor.run { try library.removePages([pages[1].id, UUID()]) }
            XCTFail("A stale selection must not partially delete valid pages")
        } catch ScanLibraryError.invalidPageSelection {
            // Expected: all selected IDs must still belong to the active document.
        }

        let deadline = Date().addingTimeInterval(5)
        var persisted: TestIndex?
        repeat {
            persisted = try? JSONDecoder().decode(TestIndex.self, from: Data(contentsOf: indexURL))
            let selectedFilesRetained = selected.allSatisfy { id in
                guard let page = pages.first(where: { $0.id == id }) else { return false }
                let thumbnail = (page.imageFileName as NSString).deletingPathExtension + "-thumb.jpg"
                return FileManager.default.fileExists(
                    atPath: pagesURL.appendingPathComponent(page.imageFileName).path
                ) && FileManager.default.fileExists(
                    atPath: pagesURL.appendingPathComponent(thumbnail).path
                )
            }
            if persisted?.documents.first?.pages.map(\.id) == [pages[1].id]
                && selectedFilesRetained { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        } while Date() < deadline

        XCTAssertEqual(persisted?.documents.first?.pages.map(\.id), [pages[1].id])
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: pagesURL.appendingPathComponent(pages[1].imageFileName).path
        ))
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: pagesURL.appendingPathComponent("page-2-thumb.jpg").path
        ))
        for page in [pages[0], pages[2]] {
            let thumbnail = (page.imageFileName as NSString).deletingPathExtension + "-thumb.jpg"
            XCTAssertTrue(FileManager.default.fileExists(
                atPath: pagesURL.appendingPathComponent(page.imageFileName).path
            ))
            XCTAssertTrue(FileManager.default.fileExists(
                atPath: pagesURL.appendingPathComponent(thumbnail).path
            ))
        }
    }

    func testDocumentDeletionRetainsFilesAndKeepsAnActiveTask() async throws {
        let baseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("PageFlow-document-delete-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: baseURL) }
        let rootURL = baseURL.appendingPathComponent("PageFlow", isDirectory: true)
        let pagesURL = rootURL.appendingPathComponent("Pages", isDirectory: true)
        let indexURL = rootURL.appendingPathComponent("library.json")
        try FileManager.default.createDirectory(at: pagesURL, withIntermediateDirectories: true)

        let removedPage = ScanPage(id: UUID(), capturedAt: Date(),
                                   imageFileName: "removed.jpg", recognizedText: "Remove")
        let keptPage = ScanPage(id: UUID(), capturedAt: Date(),
                                imageFileName: "kept.jpg", recognizedText: "Keep")
        let removedDocument = ScanDocument(id: UUID(), title: "Remove", createdAt: Date(),
                                           pages: [removedPage], watermarkText: nil)
        let keptDocument = ScanDocument(id: UUID(), title: "Keep", createdAt: Date(),
                                        pages: [keptPage], watermarkText: nil)
        try JSONEncoder().encode(TestIndex(documents: [removedDocument, keptDocument],
                                            activeDocumentID: removedDocument.id))
            .write(to: indexURL, options: .atomic)
        for fileName in ["removed.jpg", "removed-thumb.jpg", "kept.jpg", "kept-thumb.jpg"] {
            try Data([1]).write(to: pagesURL.appendingPathComponent(fileName))
        }

        let library = await MainActor.run { ScanLibrary(baseURL: baseURL) }
        try await MainActor.run { try library.removeDocument(removedDocument.id) }
        let remaining = await MainActor.run { (library.documents, library.activeDocumentID) }
        XCTAssertEqual(remaining.0.map(\.id), [keptDocument.id])
        XCTAssertEqual(remaining.1, keptDocument.id)

        let deadline = Date().addingTimeInterval(5)
        repeat {
            let persisted = try? JSONDecoder().decode(TestIndex.self, from: Data(contentsOf: indexURL))
            let removedFilesRetained = FileManager.default.fileExists(
                atPath: pagesURL.appendingPathComponent("removed.jpg").path
            ) && FileManager.default.fileExists(
                atPath: pagesURL.appendingPathComponent("removed-thumb.jpg").path
            )
            if persisted?.documents.map(\.id) == [keptDocument.id] && removedFilesRetained { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        } while Date() < deadline

        XCTAssertTrue(FileManager.default.fileExists(atPath: pagesURL.appendingPathComponent("removed.jpg").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: pagesURL.appendingPathComponent("removed-thumb.jpg").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: pagesURL.appendingPathComponent("kept.jpg").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: pagesURL.appendingPathComponent("kept-thumb.jpg").path))

        try await MainActor.run { try library.removeDocument(keptDocument.id) }
        let replacement = await MainActor.run { (library.documents, library.activeDocumentID) }
        XCTAssertEqual(replacement.0.count, 1)
        XCTAssertTrue(replacement.0[0].pages.isEmpty)
        XCTAssertEqual(replacement.1, replacement.0[0].id)
    }
}

final class ScannerFrameOrientationTests: XCTestCase {
    func testDeviceOrientationUsesMatchingVisionAndPhotoRotation() {
        XCTAssertEqual(ScannerFrameOrientation(deviceOrientation: .portrait), .portrait)
        XCTAssertEqual(ScannerFrameOrientation(deviceOrientation: .portraitUpsideDown), .portraitUpsideDown)
        XCTAssertEqual(ScannerFrameOrientation(deviceOrientation: .landscapeLeft), .landscapeLeft)
        XCTAssertEqual(ScannerFrameOrientation(deviceOrientation: .landscapeRight), .landscapeRight)
        XCTAssertNil(ScannerFrameOrientation(deviceOrientation: .faceUp))

        XCTAssertEqual(ScannerFrameOrientation.portrait.photoRotationAngle, 90)
        XCTAssertEqual(ScannerFrameOrientation.portraitUpsideDown.photoRotationAngle, 270)
        XCTAssertEqual(ScannerFrameOrientation.landscapeLeft.photoRotationAngle, 0)
        XCTAssertEqual(ScannerFrameOrientation.landscapeRight.photoRotationAngle, 180)
    }

    func testLandscapeControlsFollowPhysicalRotationDirection() {
        XCTAssertFalse(ScannerFrameOrientation.portrait.isLandscape)
        XCTAssertFalse(ScannerFrameOrientation.portraitUpsideDown.isLandscape)
        XCTAssertTrue(ScannerFrameOrientation.landscapeRight.isLandscape)
        XCTAssertTrue(ScannerFrameOrientation.landscapeLeft.isLandscape)
        XCTAssertEqual(ScannerFrameOrientation.landscapeLeft.controlRotationDegrees, 90)
        XCTAssertEqual(ScannerFrameOrientation.landscapeRight.controlRotationDegrees, -90)
    }

    func testVisionPointsMapToRawCaptureCoordinatesForEveryOrientation() {
        let point = CGPoint(x: 0.20, y: 0.70)

        assertPoint(ScannerFrameOrientation.portrait.captureDevicePoint(fromVisionPoint: point),
                    equals: CGPoint(x: 0.30, y: 0.80))
        assertPoint(ScannerFrameOrientation.portraitUpsideDown.captureDevicePoint(fromVisionPoint: point),
                    equals: CGPoint(x: 0.70, y: 0.20))
        assertPoint(ScannerFrameOrientation.landscapeLeft.captureDevicePoint(fromVisionPoint: point),
                    equals: CGPoint(x: 0.20, y: 0.30))
        assertPoint(ScannerFrameOrientation.landscapeRight.captureDevicePoint(fromVisionPoint: point),
                    equals: CGPoint(x: 0.80, y: 0.70))
    }

    private func assertPoint(_ actual: CGPoint, equals expected: CGPoint) {
        XCTAssertEqual(actual.x, expected.x, accuracy: 0.000_001)
        XCTAssertEqual(actual.y, expected.y, accuracy: 0.000_001)
    }
}
