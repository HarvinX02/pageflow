import CoreGraphics
import XCTest
@testable import PageFlow

final class OCRRegionRefinementTests: XCTestCase {
    private let size = CGSize(width: 2000, height: 3000)
    private func line(_ text: String, y: CGFloat, confidence: Float = 1) -> OCRTextLine {
        OCRTextLine(text: text, box: CGRect(x: 0.1, y: y, width: 0.8, height: 0.025), confidence: confidence)
    }

    func testReadablePageDoesNotRepeatOCRButMissingRowGetsAPixelCrop() throws {
        let primary = [line("First row", y: 0.8), line("Last row", y: 0.5)]
        XCTAssertTrue(OCRRegionRefinement.regions(lines: primary, detectedText: primary.map(\.box), imageSize: size).isEmpty)
        let missed = CGRect(x: 0.1, y: 0.65, width: 0.8, height: 0.025)
        let regions = OCRRegionRefinement.regions(lines: primary, detectedText: primary.map(\.box) + [missed], imageSize: size)
        XCTAssertEqual(regions.count, 1)
        XCTAssertTrue(try XCTUnwrap(regions.first).contains(missed))
    }

    func testUncertainPageHasBoundedRefinementWorkAndInBoundsPadding() {
        let lines = (0..<24).map { line("Uncertain row", y: CGFloat($0) / 24, confidence: 0.3) }
        let regions = OCRRegionRefinement.regions(lines: lines, detectedText: [], imageSize: size)
        XCTAssertFalse(regions.isEmpty)
        XCTAssertLessThanOrEqual(regions.count, OCRRegionRefinement.maximumRegions)
        for region in regions {
            XCTAssertGreaterThanOrEqual(region.minX, 0)
            XCTAssertGreaterThanOrEqual(region.minY, 0)
            XCTAssertLessThanOrEqual(region.maxX, 1)
            XCTAssertLessThanOrEqual(region.maxY, 1)
        }
    }

    func testRegionalCoordinatesMapToWholePageWithoutIndependentDeskew() throws {
        let local = OCRTextLine(text: "Local row", box: CGRect(x: 0.1, y: 0.2, width: 0.8, height: 0.1))
        let mapped = try XCTUnwrap(OCRRegionRefinement.map([local], from: CGRect(x: 0.2, y: 0.5, width: 0.5, height: 0.2)).first)
        XCTAssertEqual(mapped.box.minX, 0.25, accuracy: 0.0001)
        XCTAssertEqual(mapped.box.minY, 0.54, accuracy: 0.0001)
        XCTAssertEqual(mapped.box.width, 0.4, accuracy: 0.0001)
        XCTAssertEqual(mapped.box.height, 0.02, accuracy: 0.0001)
    }

    func testOnlyGeometrySupportedMissingLinesAreRecoveredAndNeverDuplicated() {
        let existing = line("Existing row", y: 0.8)
        let recovered = line("Previously missed", y: 0.6, confidence: 0.95)
        let noise = line("Unsupported noise", y: 0.4, confidence: 0.99)
        let weak = line("Weak result", y: 0.2, confidence: 0.6)
        let result = OCRRegionRefinement.recoverMissing(primary: [existing],
            refined: [existing, recovered, recovered, noise, weak], detectedText: [existing.box, recovered.box, weak.box])
        XCTAssertEqual(result.map(\.text), [existing.text, recovered.text])
        XCTAssertLessThan(result[1].confidence, 0.75)
    }

    func testStrongRegionalDisagreementFlagsConfidentOriginalWithoutOverwritingIt() {
        let original = line("合同金额 12.00 元", y: 0.8, confidence: 0.99)
        let regional = line("合同金额 120.0 元", y: 0.8, confidence: 0.99)
        let checked = TextRecognition.reconcile(primary: [original], enhanced: [regional], reviewConfidentDisagreements: true)
        XCTAssertEqual(checked.first?.text, original.text)
        XCTAssertLessThan(checked.first?.confidence ?? 1, 0.75)
        XCTAssertTrue(checked.first?.alternatives.contains(regional.text) == true)
    }

    func testLowConfidenceOriginalIsNotReplacedByUnrelatedSentenceOfSimilarLength() {
        let original = line("这是项目付款之前需要完成的审核流程", y: 0.8, confidence: 0.4)
        let unrelated = line("明天安排新的仓库设备进行常规维护保养", y: 0.8, confidence: 0.99)
        let result = TextRecognition.reconcile(primary: [original], enhanced: [unrelated])
        XCTAssertEqual(result.first?.text, original.text)
        XCTAssertLessThan(result.first?.confidence ?? 1, 0.75)
        XCTAssertTrue(result.first?.alternatives.contains(unrelated.text) == true)
    }

    func testRegionalCharacterCorrectionStillWorksWithOrderedWordingGuard() {
        let original = line("书页文字应当保留完整的阅读顺庠", y: 0.8, confidence: 0.4)
        let corrected = line("书页文字应当保留完整的阅读顺序", y: 0.8, confidence: 0.99)
        let result = TextRecognition.reconcile(primary: [original], enhanced: [corrected])
        XCTAssertEqual(result.first?.text, corrected.text)
        XCTAssertTrue(result.first?.alternatives.contains(original.text) == true)
    }

    func testInterleavedColumnsMergeSpatiallyInsteadOfExhaustingRegionLimit() {
        let lines: [OCRTextLine] = (0..<3).flatMap { index -> [OCRTextLine] in
            [CGFloat(0.06), CGFloat(0.58)].map { x in
                OCRTextLine(text: "需要核对的正文行",
                            box: CGRect(x: x, y: 0.80 - CGFloat(index) * 0.06, width: 0.35, height: 0.025),
                            confidence: 0.4)
            }
        }
        let regions = OCRRegionRefinement.regions(lines: lines, detectedText: [], imageSize: size)
        XCTAssertEqual(regions.count, 2)
        for original in lines {
            XCTAssertTrue(regions.contains { $0.contains(original.box) })
        }
        XCTAssertTrue(regions.allSatisfy { $0.width < 0.5 })
    }

    func testOutOfPageCandidatesDoNotProduceNullPixelCropRegions() {
        let outside = OCRTextLine(text: "Invalid geometry", box: CGRect(x: 2, y: 2, width: 0.4, height: 0.02),
                                  confidence: 0.4)
        XCTAssertTrue(OCRRegionRefinement.regions(lines: [outside], detectedText: [], imageSize: size).isEmpty)
    }

    func testDistantRunnerUpDoesNotTriggerSecondPassForClearPrint() {
        let alternatives = TextRecognition.reviewAlternatives(primaryText: "清楚的正文行", confidence: 0.99,
                                                              candidates: [("很不可能的备选", 0.55)])
        let clear = OCRTextLine(text: "清楚的正文行", box: line("", y: 0.8).box,
                                confidence: 0.99, alternatives: alternatives)
        XCTAssertTrue(alternatives.isEmpty)
        XCTAssertTrue(OCRRegionRefinement.regions(lines: [clear], detectedText: [clear.box], imageSize: size).isEmpty)
    }

    func testCloseAlternativeStillReviewsHighConfidenceAmbiguity() {
        let alternatives = TextRecognition.reviewAlternatives(primaryText: "书页中的正文行", confidence: 0.99,
                                                              candidates: [("书页中的正交行", 0.94), ("无关候选", 0.4)])
        let ambiguous = OCRTextLine(text: "书页中的正文行", box: line("", y: 0.8).box,
                                    confidence: 0.99, alternatives: alternatives)
        XCTAssertEqual(alternatives, ["书页中的正交行"])
        XCTAssertFalse(OCRRegionRefinement.regions(lines: [ambiguous], detectedText: [ambiguous.box], imageSize: size).isEmpty)
    }
}
