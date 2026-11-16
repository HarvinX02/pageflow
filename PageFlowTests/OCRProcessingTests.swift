import CoreGraphics
import UIKit
import XCTest
@testable import PageFlow

final class OCRQualityTests: XCTestCase {
    func testDecimalSignAndPercentChangesRequireManualReview() {
        let box = CGRect(x: 0.1, y: 0.5, width: 0.8, height: 0.04)
        for pair in [("金额 12.00 元", "金额 120.0 元"),
                     ("金额 -1200 元", "金额 +1200 元"),
                     ("比例 10%", "比例 10")] {
            let original = OCRTextLine(text: pair.0, box: box, confidence: 0.5)
            let enhanced = OCRTextLine(text: pair.1, box: box, confidence: 0.99)
            XCTAssertEqual(TextRecognition.reconcile(primary: [original], enhanced: [enhanced]).first?.text, pair.0)
        }
    }

    func testLegacyAnalysisDecodesWithoutSourceDimensions() throws {
        let analysis = OCRPageAnalysis(lines: [], text: "旧内容", rawText: "旧内容")
        let data = try JSONEncoder().encode(analysis)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object.removeValue(forKey: "imageSize")
        let legacy = try JSONDecoder().decode(OCRPageAnalysis.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(legacy.imageSize)
        XCTAssertEqual(legacy.text, "旧内容")
    }

    private let box = CGRect(x: 0.1, y: 0.5, width: 0.8, height: 0.03)

    func testClearerSecondPassCanCorrectLowConfidenceLineButRetainsReviewEvidence() {
        let original = OCRTextLine(text: "原文识别结杲", box: box, confidence: 0.50)
        let improved = OCRTextLine(text: "原文识别结果", box: box, confidence: 0.93)
        let result = TextRecognition.reconcile(primary: [original], enhanced: [improved])[0]
        XCTAssertEqual(result.text, improved.text)
        XCTAssertLessThan(result.confidence, 0.75)
        XCTAssertTrue(result.alternatives.contains(original.text))
        XCTAssertEqual(result.box, original.box)
    }

    func testEnhancedPassCannotSilentlyChangeAmountOrDifferentRegion() {
        let original = OCRTextLine(text: "金额1200元", box: box, confidence: 0.45)
        let changed = OCRTextLine(text: "金额1280元", box: box, confidence: 0.99)
        XCTAssertEqual(TextRecognition.reconcile(primary: [original], enhanced: [changed])[0].text,
                       original.text)
        let otherRegion = OCRTextLine(text: "金额1200元", box: CGRect(x: 0.1, y: 0.2, width: 0.8, height: 0.03),
                                      confidence: 0.99)
        XCTAssertEqual(TextRecognition.reconcile(primary: [original], enhanced: [otherRegion]), [original])
    }

    func testConfidentPrimaryLineIsNeverReplacedByEnhancement() {
        let original = OCRTextLine(text: "已经清楚的正文", box: box, confidence: 0.90)
        let changed = OCRTextLine(text: "不应替换的正文", box: box, confidence: 0.99)
        XCTAssertEqual(TextRecognition.reconcile(primary: [original], enhanced: [changed]), [original])
    }

    func testLegacyOCRLineWithoutAlternativesRemainsReadable() throws {
        let encoded = try JSONEncoder().encode(OCRTextLine(text: "旧版识别", box: box))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "alternatives")
        let restored = try JSONDecoder().decode(OCRTextLine.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(restored.text, "旧版识别")
        XCTAssertTrue(restored.alternatives.isEmpty)
    }
}

final class OCRReadingOrderTests: XCTestCase {
    private func line(_ text: String, x: CGFloat = 0.1, y: CGFloat,
                      width: CGFloat = 0.8, height: CGFloat = 0.03) -> OCRTextLine {
        OCRTextLine(text: text, box: CGRect(x: x, y: y, width: width, height: height))
    }

    func testShuffledFragmentsWithSmallTiltFollowTheSameRow() {
        let lines = [line("第二行。", y: 0.74),
                     line("下半句", x: 0.46, y: 0.785, width: 0.42),
                     line("第一行的", y: 0.78, width: 0.35)]
        XCTAssertEqual(OCRParagraphFormatter.format(lines), "第一行的下半句第二行。")
        XCTAssertEqual(OCRParagraphFormatter.rawText(lines), "第一行的下半句\n第二行。")
    }

    func testSpreadReadsAllLeftPageThenAllRightPage() {
        let lines = [line("右二", x: 0.55, y: 0.75, width: 0.36),
                     line("左三", y: 0.70, width: 0.35),
                     line("右一", x: 0.55, y: 0.801, width: 0.36),
                     line("左一", y: 0.80, width: 0.35),
                     line("右三", x: 0.55, y: 0.70, width: 0.36),
                     line("左二", y: 0.75, width: 0.35)]
        XCTAssertEqual(OCRParagraphFormatter.format(lines), "左一左二左三\n\n右一右二右三")
    }

    func testFullWidthTitleStaysBeforeBothColumns() {
        var lines = (0..<3).flatMap { index in
            [line("左文", y: 0.75 - CGFloat(index) * 0.05, width: 0.35),
             line("右文", x: 0.55, y: 0.75 - CGFloat(index) * 0.05, width: 0.35)]
        }
        lines.append(line("章节标题", x: 0.2, y: 0.91, width: 0.6, height: 0.055))
        XCTAssertEqual(OCRParagraphFormatter.format(lines), "章节标题\n\n左文左文左文\n\n右文右文右文")
    }

    func testRepeatedMarginsAreRemovedButBodyAndLargeTitleRemain() {
        func page(_ number: String) -> [OCRTextLine] {
            [line("书名", x: 0.3, y: 0.94, width: 0.3, height: 0.018),
             line("大标题", x: 0.2, y: 0.88, width: 0.6, height: 0.06),
             line("正文第一行", y: 0.76), line("正文第二行", y: 0.71),
             line("正文第三行", y: 0.66),
             line("书名", x: 0.3, y: 0.1, width: 0.3, height: 0.018),
             line(number, x: 0.48, y: 0.05, width: 0.04, height: 0.018)]
        }
        let pages = [page("6"), page("7")]
        let analyses = pages.map { OCRPageAnalysis(lines: $0, text: "", rawText: "") }
        let repeated = MarginalTextDetector.repeatedTexts(in: analyses)
        XCTAssertTrue(repeated.contains("书名"))
        let text = OCRParagraphFormatter.format(pages[0], repeatedMarginalTexts: repeated)
        XCTAssertFalse(text.contains("书名"))
        XCTAssertFalse(text.contains("6"))
        XCTAssertTrue(text.contains("大标题"))
        XCTAssertTrue(text.contains("正文第一行正文第二行正文第三行"))
    }

    func testIdenticalTextInBodyIsNotRemovedWithFooter() {
        let lines = [line("书名", y: 0.8), line("其他正文", y: 0.75),
                     line("更多正文", y: 0.7),
                     line("书名", y: 0.06, width: 0.3, height: 0.016)]
        XCTAssertEqual(OCRParagraphFormatter.format(lines, repeatedMarginalTexts: ["书名"]),
                       "书名其他正文更多正文")
    }

    func testNormalParagraphNearBottomIsRetained() {
        let lines = [line("第一行", y: 0.25), line("第二行", y: 0.20),
                     line("第三行", y: 0.17), line("正常正文", y: 0.13)]
        XCTAssertTrue(OCRParagraphFormatter.format(lines, repeatedMarginalTexts: ["正常正文"])
            .contains("正常正文"))
    }

    func testUniqueSmallIsolatedFooterIsExcludedAndRawTextIsRetained() {
        var lines = (0..<7).map { line("充分的正文内容", y: 0.8 - CGFloat($0) * 0.06) }
        lines.append(line("本页独有的页脚", x: 0.3, y: 0.05, width: 0.3, height: 0.014))
        XCTAssertFalse(OCRParagraphFormatter.format(lines).contains("本页独有的页脚"))
        XCTAssertTrue(OCRParagraphFormatter.rawText(lines).contains("本页独有的页脚"))
    }

    func testSmallFootnoteBlockMarkedNoteAndTitleAreRetained() {
        var lines = (0..<7).map { line("充分的正文内容", y: 0.8 - CGFloat($0) * 0.06) }
        lines += [line("第一行脚注", y: 0.065, width: 0.4, height: 0.014),
                  line("第二行脚注", y: 0.04, width: 0.4, height: 0.014),
                  line("大标题", x: 0.3, y: 0.955, width: 0.3, height: 0.05)]
        let text = OCRParagraphFormatter.format(lines)
        XCTAssertTrue(text.contains("第一行脚注"))
        XCTAssertTrue(text.contains("第二行脚注"))
        XCTAssertTrue(text.contains("大标题"))
        var note = Array(lines.prefix(7))
        note.append(line("注：这是作者的说明", y: 0.05, width: 0.4, height: 0.014))
        XCTAssertTrue(OCRParagraphFormatter.format(note).contains("注：这是作者的说明"))
    }
}

final class PageDuplicateDetectorTests: XCTestCase {
    private let opening = "这是两页都可能具有的章节开头文字，但是不能只凭这些字就删除后续页面。"

    private func analysis(_ text: String, end: CGPoint? = CGPoint(x: 0.7, y: 0.65),
                          fingerprint: [UInt8] = []) -> OCRPageAnalysis {
        let lines = (0..<8).map { index in
            OCRTextLine(text: "正文第\(index)行", box: CGRect(x: 0.1, y: 0.8 - Double(index) * 0.05,
                                                         width: 0.8, height: 0.03))
        }
        return OCRPageAnalysis(lines: lines, text: text, rawText: text,
                               visualFingerprint: fingerprint, firstParagraphEnd: end)
    }

    func testSparseSimilarPagesAreNeverAutomaticallyDiscarded() {
        XCTAssertFalse(PageDuplicateDetector.isDuplicate(analysis("第一章：引言"),
                                                         of: analysis("第一章：引言")))
    }

    func testSameOpeningAndLayoutWithDifferentBodyIsNotDuplicate() {
        let first = opening + String(repeating: "第一本书介绍历史地理与民族文化。", count: 8)
        let next = opening + String(repeating: "第二页说明科学研究和实验数据处理。", count: 8)
        XCTAssertFalse(PageDuplicateDetector.isDuplicate(analysis(next), of: analysis(first)))
    }

    func testNearIdenticalOCRAndMatchingParagraphEndIsDuplicate() {
        let text = opening + String(repeating: "书页中的正文应当按照阅读顺序排列，并且保留完整的段落内容。", count: 8)
        var typo = text
        if let range = typo.range(of: "正文应当") {
            typo.replaceSubrange(range, with: "正交应当")
        }
        XCTAssertTrue(PageDuplicateDetector.isDuplicate(analysis(typo), of: analysis(text)))
    }

    func testRecentDuplicateRequiresTheSameOpeningAndSupportingEvidence() {
        let text = "第一章开始阅读这里的内容，后面还有足够长的正文用于确认。" +
            String(repeating: "扫描页面应保留完整的阅读顺序和文字内容。", count: 3)
        XCTAssertEqual(PageDuplicateDetector.openingPrefix(in: text), "第一章开始阅读这")
        XCTAssertTrue(PageDuplicateDetector.isRecentDuplicate(analysis(text), of: analysis(text)))

        let differentBody = "第一章开始阅读这里的内容，后面是另一页完全不同的正文。" +
            String(repeating: "下一页继续介绍不同的章节和新的段落。", count: 3)
        XCTAssertFalse(PageDuplicateDetector.isRecentDuplicate(analysis(differentBody), of: analysis(text)))
    }

    func testMissingLayoutAndMissingFingerprintRemainAmbiguous() {
        let text = opening + String(repeating: "这是用于确认完整正文相似程度的句子。", count: 8)
        XCTAssertFalse(PageDuplicateDetector.isDuplicate(analysis(text, end: nil),
                                                         of: analysis(text, end: nil)))
    }

    func testTextAndVisualEvidenceCanConfirmDuplicateWhenParagraphLayoutUnavailable() {
        let text = opening + String(repeating: "多个独立证据一致才将扫描页面移入回收站。", count: 8)
        let fingerprint = (0..<1024).map { UInt8($0 % 7 == 0 ? 40 : 220) }
        XCTAssertTrue(PageDuplicateDetector.isDuplicate(analysis(text, end: nil, fingerprint: fingerprint),
                                                        of: analysis(text, end: nil, fingerprint: fingerprint)))
    }

    func testChangedAmountCannotBeDiscardedDespiteSameOpeningEndingAndImage() {
        let body = String(repeating: "本合同正文内容与双方约定保持不变，并请核对所有信息。", count: 5)
        let first = opening + body + "应支付金额为1200.00元。" + body
        let second = opening + body + "应支付金额为1280.00元。" + body
        let fingerprint = (0..<1024).map { UInt8($0 % 7 == 0 ? 40 : 220) }
        XCTAssertFalse(PageDuplicateDetector.isDuplicate(analysis(first, fingerprint: fingerprint),
                                                         of: analysis(second, fingerprint: fingerprint)))
    }

    func testReorderedBodyIsNotDuplicateEvenWithMatchingOpeningAndEnding() {
        let firstBody = "前半部分介绍地理历史和传统文化，这段文字需要在另一段的前面。"
        let secondBody = "后半部分介绍科学技术和研究方法，这段文字需要在另一段的后面。"
        let ending = "结尾保持相同，但正文的实际顺序不同，应当保留两个版本供用户确认。"
        let first = opening + firstBody + secondBody + ending
        let second = opening + secondBody + firstBody + ending
        XCTAssertFalse(PageDuplicateDetector.isDuplicate(analysis(first), of: analysis(second)))
    }
}

final class VisionPageOrientationTests: XCTestCase {
    func testSidewaysPrintedPageIsMadeUprightAndReadFromTopToBottom() throws {
        let size = CGSize(width: 1200, height: 1600)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let original = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let paragraphs = [
                "PAGEFLOW READING ORDER FIRST",
                "这是第一行原创文字，用来验证书页的方向。",
                "页面需要先转正，再按顺序识别每一行。",
                "Chinese and English can share a document.",
                "每页的正文应该保留完整的段落阅读顺序。",
                "A small turn must not mix the lines together.",
                "The final paragraph appears below the opening.",
                "PAGEFLOW READING ORDER LAST"
            ]
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 40), .foregroundColor: UIColor.black
            ]
            for (index, text) in paragraphs.enumerated() {
                (text as NSString).draw(at: CGPoint(x: 100, y: CGFloat(210 + index * 125)),
                                       withAttributes: attributes)
            }
        }
        let rotatedSize = CGSize(width: size.height, height: size.width)
        let sideways = UIGraphicsImageRenderer(size: rotatedSize, format: format).image { context in
            context.cgContext.translateBy(x: rotatedSize.width / 2, y: rotatedSize.height / 2)
            context.cgContext.rotate(by: .pi / 2)
            original.draw(in: CGRect(x: -size.width / 2, y: -size.height / 2,
                                     width: size.width, height: size.height))
        }
        let upright = try TextRecognition.uprightImage(sideways)
        XCTAssertLessThan(upright.size.width, upright.size.height)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("PageFlow-OCR-orientation-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }
        try XCTUnwrap(upright.pngData()).write(to: url)
        let analysis = try TextRecognition.analyze(at: url, engine: .vision)
        let first = try XCTUnwrap(analysis.text.range(of: "FIRST"))
        let last = try XCTUnwrap(analysis.text.range(of: "LAST"))
        XCTAssertLessThan(first.lowerBound, last.lowerBound)
        XCTAssertGreaterThan(analysis.lines.count, 5)
        XCTAssertNotNil(analysis.firstParagraphEnd)
        XCTAssertEqual(analysis.visualFingerprint.count, 1024)
    }
}
