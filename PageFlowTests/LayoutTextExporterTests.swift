import CoreText
import PDFKit
import UIKit
import XCTest
@testable import PageFlow

final class LayoutTextExporterTests: XCTestCase {
    func testBodyTypeIsStableDespiteOCRHeightNoiseAndTitleHasLimitedHierarchy() throws {
        let heights: [CGFloat] = [0.020, 0.023, 0.021, 0.019, 0.022, 0.021]
        var lines = heights.enumerated().map { index, height in
            line("Stable body text with readable spacing.", x: 0.1,
                 y: 0.75 - CGFloat(index) * 0.055, width: 0.8, height: height)
        }
        lines.append(line("A centered title", x: 0.2, y: 0.86, width: 0.6, height: 0.040))
        let page = PageTextLayout(sourceSize: pageSize, lines: lines, editedOrLegacyText: nil)
        let plan = LayoutTextExporter.typographyPlan(for: page, in: CGRect(origin: .zero, size: pageSize))
        let body = plan.filter { $0.role == .body }
        XCTAssertEqual(body.count, 6)
        let sizes = body.map(\.font.pointSize)
        XCTAssertEqual(try XCTUnwrap(sizes.max()) - XCTUnwrap(sizes.min()), 0, accuracy: 0.01)
        let title = try XCTUnwrap(plan.first(where: { $0.text == "A centered title" }))
        XCTAssertGreaterThan(title.font.pointSize, (sizes.first ?? 0) * 1.2)
        XCTAssertLessThanOrEqual(title.font.pointSize, (sizes.first ?? 0) * 1.7)
        XCTAssertEqual(Set(plan.map(\.font.familyName)).count, 1)
    }

    func testPDFGlyphsKeepNaturalAspectInsteadOfStretchingAcrossTheOCRBox() throws {
        let layout = PageTextLayout(sourceSize: pageSize, lines: [
            line("MMMM", x: 0.1, y: 0.7, width: 0.75, height: 0.025)
        ], editedOrLegacyText: nil)
        let planned = try XCTUnwrap(LayoutTextExporter.typographyPlan(
            for: layout, in: CGRect(origin: .zero, size: pageSize)
        ).first)
        let destination = temporaryPDF()
        defer { try? FileManager.default.removeItem(at: destination) }
        try LayoutTextExporter.renderPDF([layout], paper: .a4, to: destination)
        let pdf = try XCTUnwrap(PDFDocument(url: destination))
        let page = try XCTUnwrap(pdf.page(at: 0))
        let selection = try XCTUnwrap(pdf.findString("MMMM", withOptions: []).first)
        let selected = selection.bounds(for: page)
        var ascent: CGFloat = 0, descent: CGFloat = 0
        let natural = CTLineCreateWithAttributedString(planned.attributedText as CFAttributedString)
        let width = CGFloat(CTLineGetTypographicBounds(natural, &ascent, &descent, nil))
        XCTAssertEqual(selected.width, width, accuracy: 1.5)
        XCTAssertEqual(selected.width / selected.height, width / (ascent + descent), accuracy: 0.25)
        XCTAssertLessThan(selected.width, 0.4 * pageSize.width)
    }

    func testFragmentsOnOneSlopedOCRRowShareAHorizontalBaseline() throws {
        let layout = PageTextLayout(sourceSize: pageSize, lines: [
            line("左侧文字", x: 0.12, y: 0.70, width: 0.28),
            line("右侧文字", x: 0.43, y: 0.715, width: 0.28)
        ], editedOrLegacyText: nil)
        let plan = LayoutTextExporter.typographyPlan(for: layout,
                                                       in: CGRect(origin: .zero, size: pageSize))
        XCTAssertEqual(plan.count, 2)
        XCTAssertEqual(plan[0].baseline.y, plan[1].baseline.y, accuracy: 0.001)
    }

    func testLongColumnCorrectionFitsWithoutCoveringTheNextColumn() throws {
        let layout = PageTextLayout(sourceSize: pageSize, lines: [
            line("A much longer corrected line still keeps its complete contents", x: 0.10, y: 0.75, width: 0.36),
            line("RIGHT COLUMN", x: 0.55, y: 0.75, width: 0.34),
            line("Normal left line", x: 0.10, y: 0.68, width: 0.36),
            line("Normal right line", x: 0.55, y: 0.68, width: 0.34)
        ], editedOrLegacyText: nil)
        let destination = temporaryPDF()
        defer { try? FileManager.default.removeItem(at: destination) }
        try LayoutTextExporter.renderPDF([layout], paper: .a4, to: destination)
        let pdf = try XCTUnwrap(PDFDocument(url: destination))
        let page = try XCTUnwrap(pdf.page(at: 0))
        let left = try XCTUnwrap(pdf.findString("A much longer corrected line still keeps its complete contents", withOptions: []).first)
        let right = try XCTUnwrap(pdf.findString("RIGHT COLUMN", withOptions: []).first)
        XCTAssertLessThan(left.bounds(for: page).maxX, right.bounds(for: page).minX)
        XCTAssertEqual(pdf.pageCount, 1)
    }

    func testRepresentativeBilingualPageProducesReviewArtifacts() throws {
        var lines = [
            line("阅读原页 · Reading in place", x: 0.1, y: 0.88, width: 0.8, height: 0.037),
            line("CHAPTER 03  /  排版与阅读", x: 0.12, y: 0.81, width: 0.68, height: 0.024)
        ]
        let paragraph = [
            "清晰的扫描结果，应当保留原稿的行序、缩进与段落间距。",
            "同一段正文使用统一字号，让眼睛沿着平稳的基线阅读。",
            "字形保持自然比例，不把短句强行拉满整个识别框。",
            "A clear page keeps the rhythm and structure of the original.",
            "Consistent type makes Chinese and English comfortable to read."
        ]
        for (index, text) in paragraph.enumerated() {
            let indent: CGFloat = index == 0 ? 0.03 : 0
            lines.append(line(text, x: 0.12 + indent, y: 0.735 - CGFloat(index) * 0.038,
                              width: 0.76 - indent, height: 0.0155 + CGFloat(index % 3) * 0.0007))
        }
        lines.append(line("分栏也要保持清楚", x: 0.12, y: 0.48, width: 0.55, height: 0.024))
        let leftColumn = ["先看左栏的正文。", "行距由原页位置确定。", "短行仍然保持短行。", "Clear lines, calm spacing."]
        let rightColumn = ["再看右栏的内容。", "文字不会跨入相邻栏。", "字体保持自然宽高比。", "Natural glyph proportions."]
        for index in 0..<leftColumn.count {
            lines.append(line(leftColumn[index], x: 0.12, y: 0.415 - CGFloat(index) * 0.043, width: 0.34, height: 0.016))
            lines.append(line(rightColumn[index], x: 0.55, y: 0.415 - CGFloat(index) * 0.043, width: 0.33, height: 0.016))
        }
        lines.append(line("可选择纯文字 / Selectable text", x: 0.12, y: 0.14, width: 0.6, height: 0.011))
        let page = PageTextLayout(sourceSize: pageSize, lines: lines, editedOrLegacyText: nil)
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent("PageFlow-Typography-Review.pdf")
        try LayoutTextExporter.renderPDF([page], paper: .a4, to: destination)
        let pdf = try XCTUnwrap(PDFDocument(url: destination))
        XCTAssertEqual(pdf.pageCount, 1)
        XCTAssertTrue(pdf.string?.contains("Natural glyph proportions.") == true)
        let attachment = XCTAttachment(data: try Data(contentsOf: destination), uniformTypeIdentifier: "com.adobe.pdf")
        attachment.name = "PageFlow-Typography-Review.pdf"
        attachment.lifetime = .keepAlways
        add(attachment)
        let preview = try XCTUnwrap(pdf.page(at: 0)).thumbnail(of: CGSize(width: 1190, height: 1684), for: .mediaBox)
        let imageAttachment = XCTAttachment(image: preview)
        imageAttachment.name = "PageFlow-Typography-Review.png"
        imageAttachment.lifetime = .keepAlways
        add(imageAttachment)
    }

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
