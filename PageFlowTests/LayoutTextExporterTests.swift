import PDFKit
import XCTest
@testable import PageFlow

final class LayoutTextExporterTests: XCTestCase {
    func testLineCorrectionPreservesCoordinatesInsteadOfFreeFormFallback() {
        let corrected = OCRPageAnalysis(lines: [line("Corrected amount", x: 0.25, y: 0.7, width: 0.5)],
                                        text: "Corrected amount", rawText: "Corrected amount")
        let page = ScanPage(id: UUID(), capturedAt: Date(), imageFileName: "corrected.jpg",
                            recognizedText: "Corrected amount", analysis: corrected,
                            isTextManuallyEdited: true, layoutTextEdited: true)
        let document = ScanDocument(id: UUID(), title: "Correction", createdAt: Date(), pages: [page], watermarkText: nil)
        let layout = LayoutTextExporter.snapshot(document, pagesURL: FileManager.default.temporaryDirectory)
        XCTAssertNil(layout.first?.editedOrLegacyText)
        XCTAssertEqual(layout.first?.lines.first?.box.minX, 0.25)
        XCTAssertEqual(layout.first?.lines.first?.text, "Corrected amount")
    }

    func testLayoutUsesRecognizedOrientationDimensionsInsteadOfLegacyPhotoAspect() {
        let analysis = OCRPageAnalysis(lines: [line("Upright", x: 0.1, y: 0.7, width: 0.5)],
                                       text: "Upright", rawText: "Upright",
                                       imageSize: CGSize(width: 1600, height: 1200))
        let page = ScanPage(id: UUID(), capturedAt: Date(), imageFileName: "legacy.jpg",
                            recognizedText: "Upright", analysis: analysis)
        let document = ScanDocument(id: UUID(), title: "Rotated", createdAt: Date(), pages: [page], watermarkText: nil)
        let snapshot = LayoutTextExporter.snapshot(document, pagesURL: FileManager.default.temporaryDirectory)
        XCTAssertEqual(snapshot.first?.sourceSize, CGSize(width: 1600, height: 1200))
    }

    func testTextKeepsScannedRowsIndentationBlankLinesAndPageBreaks() {
        let first = PageTextLayout(sourceSize: pageSize, lines: [
            line("NEXTBLOCK!", x: 0.10, y: 0.68, width: 0.60),
            line("abcdefgh", x: 0.22, y: 0.80, width: 0.48),
            line("1234567890", x: 0.10, y: 0.84, width: 0.60),
            line("short", x: 0.10, y: 0.76, width: 0.30)
        ], editedOrLegacyText: nil)
        let second = PageTextLayout(sourceSize: pageSize, lines: [], editedOrLegacyText: "Second page")

        XCTAssertEqual(LayoutTextExporter.plainText([first, second]),
                       "1234567890\n  abcdefgh\nshort\n\nNEXTBLOCK!\n\u{000C}\nSecond page")
    }

    func testSideBySideFragmentsKeepVisibleColumnGap() {
        let page = PageTextLayout(sourceSize: pageSize, lines: [
            line("LEFT", x: 0.1, y: 0.8, width: 0.16),
            line("RIGHT", x: 0.6, y: 0.8, width: 0.2)
        ], editedOrLegacyText: nil)
        let text = LayoutTextExporter.plainText([page])
        XCTAssertTrue(text.hasPrefix("LEFT"))
        XCTAssertTrue(text.hasSuffix("RIGHT"))
        XCTAssertTrue(text.contains("     "))
        XCTAssertFalse(text.contains("\n"))
    }

    func testTouchingChineseFragmentsDoNotGainAnInventedSpace() {
        let page = PageTextLayout(sourceSize: pageSize, lines: [
            line("中文", x: 0.10, y: 0.8, width: 0.08),
            line("正文", x: 0.18, y: 0.8, width: 0.08)
        ], editedOrLegacyText: nil)
        XCTAssertEqual(LayoutTextExporter.plainText([page]), "中文正文")
    }

    func testPDFKeepsSourcePageCountAndRelativeTextPositionsIncludingBlankPage() throws {
        let destination = temporaryPDF()
        defer { try? FileManager.default.removeItem(at: destination) }
        let pages = [
            PageTextLayout(sourceSize: pageSize, lines: [
                line("Body text", x: 0.1, y: 0.60, width: 0.6),
                line("Title", x: 0.3, y: 0.85, width: 0.4, height: 0.04)
            ], editedOrLegacyText: nil),
            PageTextLayout(sourceSize: pageSize, lines: [], editedOrLegacyText: nil),
            PageTextLayout(sourceSize: pageSize, lines: [
                line("Last page", x: 0.1, y: 0.7, width: 0.5)
            ], editedOrLegacyText: nil)
        ]
        try LayoutTextExporter.renderPDF(pages, paper: .a4, to: destination)
        let pdf = try XCTUnwrap(PDFDocument(url: destination))
        XCTAssertEqual(pdf.pageCount, 3)
        let first = try XCTUnwrap(pdf.page(at: 0))
        let title = try XCTUnwrap(pdf.findString("Title", withOptions: []).first)
        let body = try XCTUnwrap(pdf.findString("Body text", withOptions: []).first)
        XCTAssertGreaterThan(title.bounds(for: first).minY, body.bounds(for: first).maxY)
        XCTAssertEqual(title.bounds(for: first).midX / pageSize.width, 0.5, accuracy: 0.04)
        XCTAssertLessThan(body.bounds(for: first).minX / pageSize.width, 0.15)
        XCTAssertTrue((pdf.page(at: 1)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        XCTAssertTrue(pdf.page(at: 2)?.string?.contains("Last page") == true)
    }

    func testSnapshotFiltersMarginsAndWatermarkWithoutReflowingBody() {
        let documentsPages = (1...2).map { number -> ScanPage in
            var lines = (0..<8).map { index in
                line("Body content line \(index)", x: 0.1, y: 0.80 - CGFloat(index) * 0.06, width: 0.7)
            }
            lines += [
                line("RUNNING HEADER", x: 0.1, y: 0.96, width: 0.35, height: 0.01),
                line("\(number)", x: 0.48, y: 0.04, width: 0.025, height: 0.01),
                line("CONFIDENTIAL", x: 0.2, y: 0.28, width: 0.5)
            ]
            return page(lines: lines, text: "body", name: "page-\(number).jpg")
        }
        let document = ScanDocument(id: UUID(), title: "Margins", createdAt: Date(),
                                    pages: documentsPages, watermarkText: "CONFIDENTIAL")
        let snapshot = LayoutTextExporter.snapshot(document, pagesURL: FileManager.default.temporaryDirectory)
        let text = LayoutTextExporter.plainText(snapshot)
        XCTAssertFalse(text.contains("RUNNING HEADER"))
        XCTAssertFalse(text.contains("CONFIDENTIAL"))
        XCTAssertEqual(snapshot.count, 2)
        XCTAssertEqual(snapshot[0].lines.count, 8)
        XCTAssertEqual(snapshot[0].lines.first(where: { $0.text == "Body content line 0" })?.box.minY, 0.8)
    }

    func testManualEditsAndLegacyPagesDoNotExportStaleOCR() throws {
        let old = [line("STALE OCR", x: 0.1, y: 0.8, width: 0.7)]
        var edited = page(lines: old, text: "  Edited first row\n\nSecond row", name: "edited.jpg")
        edited.isTextManuallyEdited = true
        let legacy = ScanPage(id: UUID(), capturedAt: Date(), imageFileName: "legacy.jpg",
                              recognizedText: "Legacy text\n  Legacy indent")
        let document = ScanDocument(id: UUID(), title: "Edits", createdAt: Date(),
                                    pages: [edited, legacy], watermarkText: nil)
        let pages = LayoutTextExporter.snapshot(document, pagesURL: FileManager.default.temporaryDirectory)
        XCTAssertEqual(LayoutTextExporter.plainText(pages),
                       "  Edited first row\n\nSecond row\n\u{000C}\nLegacy text\n  Legacy indent")
        let destination = temporaryPDF()
        defer { try? FileManager.default.removeItem(at: destination) }
        try LayoutTextExporter.renderPDF(pages, paper: .a5, to: destination)
        let pdf = try XCTUnwrap(PDFDocument(url: destination))
        XCTAssertEqual(pdf.pageCount, 2)
        XCTAssertTrue(pdf.string?.contains("Edited first row") == true)
        XCTAssertTrue(pdf.string?.contains("Legacy text") == true)
        XCTAssertFalse(pdf.string?.contains("STALE OCR") == true)
    }

    func testLongManualTextStaysOnItsSourcePageWithoutDroppingLastLine() throws {
        let text = (1...160).map { "Edited row \($0) retains its explicit line break." }
            .joined(separator: "\n") + "\nFINAL SENTINEL"
        let page = PageTextLayout(sourceSize: pageSize, lines: [], editedOrLegacyText: text)
        let destination = temporaryPDF()
        defer { try? FileManager.default.removeItem(at: destination) }
        try LayoutTextExporter.renderPDF([page], paper: .a5, to: destination)
        let pdf = try XCTUnwrap(PDFDocument(url: destination))
        XCTAssertEqual(pdf.pageCount, 1)
        XCTAssertTrue(pdf.string?.contains("Edited row 1") == true)
        XCTAssertTrue(pdf.string?.contains("FINAL SENTINEL") == true)
    }

    func testSlightlyOutlyingDeskewedLinesRemainVisibleAtPageEdges() throws {
        let layout = PageTextLayout(sourceSize: pageSize, lines: [
            line("Top edge", x: 0.1, y: 0.99, width: 0.4),
            line("Bottom edge", x: 0.7, y: -0.01, width: 0.4)
        ], editedOrLegacyText: nil)
        let destination = temporaryPDF()
        defer { try? FileManager.default.removeItem(at: destination) }
        try LayoutTextExporter.renderPDF([layout], paper: .a4, to: destination)
        let pdf = try XCTUnwrap(PDFDocument(url: destination))
        let page = try XCTUnwrap(pdf.page(at: 0))
        for text in ["Top edge", "Bottom edge"] {
            let selection = try XCTUnwrap(pdf.findString(text, withOptions: []).first)
            let box = selection.bounds(for: page)
            XCTAssertGreaterThanOrEqual(box.minX, -1)
            XCTAssertGreaterThanOrEqual(box.minY, -1)
            XCTAssertLessThanOrEqual(box.maxX, pageSize.width + 1)
            XCTAssertLessThanOrEqual(box.maxY, pageSize.height + 1)
        }
    }

    func testFullyFilteredScanRemainsABlankPageBetweenItsNeighbours() throws {
        let pages = [
            page(lines: [line("First", x: 0.1, y: 0.8, width: 0.5)], text: "First", name: "first.jpg"),
            page(lines: [line("WATERMARK", x: 0.1, y: 0.8, width: 0.5)], text: "", name: "blank.jpg"),
            page(lines: [line("Third", x: 0.1, y: 0.8, width: 0.5)], text: "Third", name: "third.jpg")
        ]
        let document = ScanDocument(id: UUID(), title: "Blank", createdAt: Date(),
                                    pages: pages, watermarkText: "WATERMARK")
        let snapshot = LayoutTextExporter.snapshot(document, pagesURL: FileManager.default.temporaryDirectory)
        XCTAssertEqual(LayoutTextExporter.plainText(snapshot), "First\n\u{000C}\n\n\u{000C}\nThird")
        let destination = temporaryPDF()
        defer { try? FileManager.default.removeItem(at: destination) }
        try LayoutTextExporter.renderPDF(snapshot, paper: .a4, to: destination)
        let pdf = try XCTUnwrap(PDFDocument(url: destination))
        XCTAssertEqual(pdf.pageCount, 3)
        XCTAssertTrue((pdf.page(at: 1)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        XCTAssertFalse(pdf.string?.contains("WATERMARK") == true)
    }

    private var pageSize: CGSize { CGSize(width: 595.28, height: 841.89) }

    private func line(_ text: String, x: CGFloat, y: CGFloat, width: CGFloat,
                      height: CGFloat = 0.025) -> OCRTextLine {
        OCRTextLine(text: text, box: CGRect(x: x, y: y, width: width, height: height))
    }

    private func page(lines: [OCRTextLine], text: String, name: String) -> ScanPage {
        ScanPage(id: UUID(), capturedAt: Date(), imageFileName: name, recognizedText: text,
                 analysis: OCRPageAnalysis(lines: lines, text: text, rawText: text))
    }

    private func temporaryPDF() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("PageFlow-layout-\(UUID().uuidString).pdf")
    }
}
