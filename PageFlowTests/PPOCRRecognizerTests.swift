import CoreGraphics
import Dispatch
import Foundation
import ImageIO
import XCTest
@testable import PageFlow

final class PPOCRRecognizerTests: XCTestCase {
    private let characters = ["<blank>", "跳", "A", " ", "，", ","]

    func testCTCCollapsesAdjacentRepeatsButBlankSeparatesRepeatedCharacters() throws {
        let result = try decode(indices: [0, 1, 1, 0, 1, 2, 2, 3, 4, 5, 0],
                                scores: [1, 0.6, 0.99, 0.99, 0.7, 0.8, 0.99, 0.9, 0.85, 0.75, 0.99])
        XCTAssertEqual(result.text, "跳跳A ，,")
        // Only the first timestep of each emitted character contributes, including space.
        let emittedScores: [Float] = [0.6, 0.7, 0.8, 0.9, 0.85, 0.75]
        let expectedConfidence: Float = emittedScores.reduce(0, +) / Float(emittedScores.count)
        XCTAssertEqual(result.confidence, expectedConfidence, accuracy: 0.000001)
    }

    func testCTCPreservesLeadingTrailingAndRepeatedSpacesAndPunctuation() throws {
        let result = try decode(indices: [3, 2, 3, 0, 3, 4, 5, 3])
        XCTAssertEqual(result.text, " A  ，, ")
    }

    func testCTCAllBlankHasEmptyTextAndZeroConfidence() throws {
        XCTAssertEqual(try decode(indices: [0, 0, 0]), PPOCRLineResult(text: "", confidence: 0))
    }

    func testCTCArgmaxTieUsesFirstClassIncludingBlank() throws {
        let decoder = try PPOCRCTCDecoder(characters: characters)
        let result = try [Float(0.5), 0.5, 0, 0, 0, 0].withUnsafeBufferPointer {
            try decoder.decode($0, shape: [1, 1, characters.count])
        }
        XCTAssertEqual(result, PPOCRLineResult(text: "", confidence: 0))
    }

    func testCTCRejectsWrongRankBatchVocabularyOrUnboundedTimesteps() throws {
        let decoder = try PPOCRCTCDecoder(characters: characters)
        let invalidShapes = [[], [1, 6], [2, 1, 6], [1, 0, 6], [1, -1, 6],
                             [1, PPOCRRecognizer.maximumWidth + 1, 6], [1, Int.max, 6], [1, 1, 5]]
        for shape in invalidShapes {
            try [Float](repeating: 0, count: 6).withUnsafeBufferPointer { values in
                XCTAssertThrowsError(try decoder.decode(values, shape: shape), "Accepted shape \(shape)")
            }
        }
    }

    func testCTCRejectsTruncatedAndSurplusTensorData() throws {
        let decoder = try PPOCRCTCDecoder(characters: characters)
        for count in [0, 5, 7, 12] {
            try [Float](repeating: 0, count: count).withUnsafeBufferPointer { values in
                XCTAssertThrowsError(try decoder.decode(values, shape: [1, 1, 6]))
            }
        }
    }

    func testCTCRejectsNonfiniteOrOutOfRangeProbabilitiesEvenForLosingClasses() throws {
        let decoder = try PPOCRCTCDecoder(characters: characters)
        for invalid in [Float.nan, .infinity, -.infinity, -0.01, 1.01] {
            let values: [Float] = [0.1, 0.9, invalid, 0, 0, 0]
            try values.withUnsafeBufferPointer { buffer in
                XCTAssertThrowsError(try decoder.decode(buffer, shape: [1, 1, 6]))
            }
        }
    }

    func testCTCRejectsMissingVocabularyAndEmptyNonblankTokens() {
        for invalid in [[], [""], ["<blank>", ""], ["", "A", ""]] {
            XCTAssertThrowsError(try PPOCRCTCDecoder(characters: invalid))
        }
    }

    func testFullVocabularyAlreadyIncludesBlankAndFinalASCIISpace() throws {
        var vocabulary = ["blank"] + [String](repeating: "字", count: 18_383) + [" "]
        vocabulary[1] = "跳"
        let decoder = try PPOCRRecognizer.makeDecoder(vocabularyData: JSONEncoder().encode(vocabulary))
        XCTAssertEqual(decoder.characters, vocabulary)
        let values = probabilities(indices: [1, 18_384], scores: [0.9, 0.8], classes: vocabulary.count)
        let result = try values.withUnsafeBufferPointer { try decoder.decode($0, shape: [1, 2, 18_385]) }
        XCTAssertEqual(result.text, "跳 ")
        XCTAssertEqual(result.confidence, 0.85, accuracy: 0.000001)
    }

    func testResourceVocabularyRejectsMalformedJSONWrongCountMissingSpaceAndEmptyTokens() throws {
        for text in ["{}", "[1, 2]", "[\"blank\", \"A\", \" \"]", "not json"] {
            XCTAssertThrowsError(try PPOCRRecognizer.makeDecoder(vocabularyData: Data(text.utf8)))
        }
        var vocabulary = ["blank"] + [String](repeating: "字", count: 18_383) + ["\u{00A0}"]
        XCTAssertThrowsError(try PPOCRRecognizer.makeDecoder(vocabularyData: JSONEncoder().encode(vocabulary)))
        vocabulary[vocabulary.count - 1] = " "
        vocabulary[100] = ""
        XCTAssertThrowsError(try PPOCRRecognizer.makeDecoder(vocabularyData: JSONEncoder().encode(vocabulary)))
    }

    func testChineseIncludingSupplementaryIdeographsDoesNotInvokeEnglishModel() {
        for text in ["跳蚤 ABC", "\u{20000}", "\u{F900}", "〇"] {
            let primary = PPOCRLineResult(text: text, confidence: 0.1)
            let selected = PPOCRRecognizer.selectResult(chinese: primary) {
                XCTFail("English inference must not run for a CJK result")
                return PPOCRLineResult(text: "WRONG", confidence: 1)
            }
            XCTAssertEqual(selected, primary)
        }
    }

    func testNoCJKInvokesEnglishOnceAndKeepsHigherScoreWithoutTextCleanup() {
        var calls = 0
        let english = PPOCRLineResult(text: " DISTILLERY  ，, ", confidence: 0.9)
        let selected = PPOCRRecognizer.selectResult(chinese: PPOCRLineResult(text: "Distilery", confidence: 0.6)) {
            calls += 1
            return english
        }
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(selected, english)
    }

    func testEnglishLowerScoreKeepsChineseModelResultAndTieSelectsEnglish() {
        let primary = PPOCRLineResult(text: " A，B ", confidence: 0.8)
        for score in [Float(0.7), 0.8] {
            let english = PPOCRLineResult(text: "OTHER", confidence: score)
            let selected = PPOCRRecognizer.selectResult(chinese: primary) { english }
            XCTAssertEqual(selected, score == primary.confidence ? english : primary)
        }
    }

    func testBlankPrimaryStillRetriesEnglish() {
        let english = PPOCRLineResult(text: "DISTILLERY", confidence: 0.9)
        XCTAssertEqual(PPOCRRecognizer.selectResult(chinese: PPOCRLineResult(text: "", confidence: 0)) {
            english
        }, english)
    }

    func testEnglishFailurePropagates() {
        enum Failure: Error { case inference }
        XCTAssertThrowsError(try PPOCRRecognizer.selectResult(chinese: PPOCRLineResult(text: "A", confidence: 0.8)) {
            throw Failure.inference
        }) { error in
            XCTAssertTrue(error is Failure)
        }
    }

    func testPreprocessingProducesFloat32BGRPlanesInNCHWOrderAndZeroRightPadding() throws {
        var pixels = [UInt8]()
        for _ in 0..<48 { pixels += [255, 128, 0, 255, 0, 64, 255, 255] }
        let input = try PPOCRRecognizer.prepareInput(image(width: 2, height: 48, rgba: pixels))
        XCTAssertEqual(input.shape.map(\.intValue), [1, 3, 48, 320])
        XCTAssertEqual(input.contentWidth, 2)
        XCTAssertEqual(input.contentHeight, 48)
        XCTAssertEqual(input.data.length, 3 * 48 * 320 * MemoryLayout<Float>.stride)
        let values = floats(input)
        let plane = 48 * 320
        for row in [0, 17, 47] {
            let offset = row * 320
            XCTAssertEqual(values[offset], -1) // Blue of the red pixel.
            XCTAssertEqual(values[plane + offset], 128.0 / 127.5 - 1, accuracy: 0.000001)
            XCTAssertEqual(values[2 * plane + offset], 1)
            XCTAssertEqual(values[offset + 1], 1) // Blue of the blue pixel.
            XCTAssertEqual(values[plane + offset + 1], 64.0 / 127.5 - 1, accuracy: 0.000001)
            XCTAssertEqual(values[2 * plane + offset + 1], -1)
        }
        for channel in 0..<3 {
            for row in 0..<48 {
                let start = channel * plane + row * 320 + 2
                XCTAssertTrue(values[start..<(start + 318)].allSatisfy { $0 == 0 })
            }
        }
    }

    func testPreprocessingPreservesTopToBottomPixelOrder() throws {
        var pixels = [UInt8]()
        for row in 0..<48 { pixels += row < 24 ? [255, 0, 0, 255] : [0, 0, 255, 255] }
        let input = try PPOCRRecognizer.prepareInput(image(width: 1, height: 48, rgba: pixels))
        let values = floats(input)
        let plane = 48 * input.width
        XCTAssertEqual(values[0], -1)
        XCTAssertEqual(values[2 * plane], 1)
        XCTAssertEqual(values[47 * input.width], 1)
        XCTAssertEqual(values[2 * plane + 47 * input.width], -1)
    }

    func testPreprocessingNormalizesBlackWhiteAndMidgray() throws {
        let pixels = Array(repeating: [UInt8](arrayLiteral: 0, 0, 0, 255, 255, 255, 255, 255, 128, 128, 128, 255),
                           count: 48).flatMap { $0 }
        let values = floats(try PPOCRRecognizer.prepareInput(image(width: 3, height: 48, rgba: pixels)))
        for channel in 0..<3 {
            let start = channel * 48 * 320
            XCTAssertEqual(values[start], -1)
            XCTAssertEqual(values[start + 1], 1)
            XCTAssertEqual(values[start + 2], 128.0 / 127.5 - 1, accuracy: 0.000001)
        }
    }

    func testTransparentPixelsAreCompositedOntoWhiteBeforeNormalization() throws {
        let input = try PPOCRRecognizer.prepareInput(image(width: 1, height: 48,
                                                          rgba: [UInt8](repeating: 0, count: 48 * 4)))
        let values = floats(input)
        for channel in 0..<3 { XCTAssertEqual(values[channel * 48 * input.width], 1) }
    }

    func testPremultipliedSemitransparentPixelsAreCompositedBeforeReadingBGR() throws {
        let pixels = Array(repeating: [UInt8](arrayLiteral: 128, 0, 0, 128), count: 48).flatMap { $0 }
        let input = try PPOCRRecognizer.prepareInput(image(width: 1, height: 48, rgba: pixels))
        let values = floats(input)
        let plane = 48 * input.width
        // Half-transparent premultiplied red over white produces approximately (255, 127, 127).
        XCTAssertEqual(values[0], 127.0 / 127.5 - 1, accuracy: 2.0 / 255)
        XCTAssertEqual(values[plane], 127.0 / 127.5 - 1, accuracy: 2.0 / 255)
        XCTAssertEqual(values[2 * plane], 1, accuracy: 2.0 / 255)
    }

    func testDynamicWidthUsesCeilingAndDoesNotStretchNarrowImagesToMinimumWidth() throws {
        let input = try PPOCRRecognizer.prepareInput(solidImage(width: 67, height: 10))
        XCTAssertEqual(input.contentWidth, 322) // ceil(48 * 67 / 10), above the minimum 320.
        XCTAssertEqual(input.width, 322)
        XCTAssertEqual(input.contentHeight, 48)
        let narrow = try PPOCRRecognizer.prepareInput(solidImage(width: 1, height: 48))
        XCTAssertEqual(narrow.contentWidth, 1)
        XCTAssertEqual(narrow.width, 320)
    }

    func testVeryWideImageCapsAllocationAndPreservesAspectWithZeroBottomPadding() throws {
        let input = try PPOCRRecognizer.prepareInput(solidImage(width: 4096, height: 48))
        XCTAssertEqual(input.width, 1280)
        XCTAssertEqual(input.contentWidth, 1280)
        XCTAssertEqual(input.contentHeight, 15) // 48 * 1280 / 4096; glyphs retain their aspect.
        XCTAssertEqual(input.data.length, 3 * 48 * 1280 * MemoryLayout<Float>.stride)
        let values = floats(input)
        for channel in 0..<3 {
            let start = channel * 48 * 1280 + 15 * 1280
            let end = (channel + 1) * 48 * 1280
            XCTAssertTrue(values[start..<end].allSatisfy { $0 == 0 })
        }
    }

    func testMissingInjectedResourceDirectoryThrowsWithoutInitializingRuntime() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertThrowsError(try PPOCRRecognizer(resourceDirectory: directory)) { error in
            guard case PPOCRError.missingResource(let path) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertEqual(path, directory.appendingPathComponent("recognizer-cn.onnx").path)
        }
    }

    // These are required integration fixtures, not optional skipped tests. The parent registers
    // PPOCRv5 and PPOCRSamples in either the application bundle or this test bundle.
    func testBundledChineseModelRecognizesSample1() throws {
        let result = try Self.bundledRecognizer.get().recognize(sampleImage("sample_1"))
        XCTAssertEqual(result.text, "跳蚤市场以及其")
        assertValidConfidence(result)
    }

    func testBundledEnglishModelRecognizesDistillery() throws {
        let result = try Self.bundledRecognizer.get().recognize(sampleImage("en_sample"))
        XCTAssertEqual(result.text, "DISTILLERY")
        assertValidConfidence(result)
    }

    func testBundledSessionsCanBeReusedByConcurrentCallers() throws {
        let recognizer = try Self.bundledRecognizer.get()
        let images = try [sampleImage("sample_1"), sampleImage("en_sample")]
        let results = ConcurrentResults()
        DispatchQueue.concurrentPerform(iterations: images.count) { index in
            results.set(Result { try recognizer.recognize(images[index]) }, at: index)
        }
        for (index, expected) in ["跳蚤市场以及其", "DISTILLERY"].enumerated() {
            let result = try XCTUnwrap(results.value(at: index)).get()
            XCTAssertEqual(result.text, expected)
            assertValidConfidence(result)
        }
    }

    private func decode(indices: [Int], scores: [Float]? = nil) throws -> PPOCRLineResult {
        let decoder = try PPOCRCTCDecoder(characters: characters)
        let values = probabilities(indices: indices, scores: scores ?? [Float](repeating: 0.9, count: indices.count),
                                   classes: characters.count)
        return try values.withUnsafeBufferPointer { try decoder.decode($0, shape: [1, indices.count, characters.count]) }
    }

    private func probabilities(indices: [Int], scores: [Float], classes: Int) -> [Float] {
        var values = [Float](repeating: 0, count: indices.count * classes)
        for time in indices.indices {
            for index in 0..<classes { values[time * classes + index] = (1 - scores[time]) / Float(classes - 1) }
            values[time * classes + indices[time]] = scores[time]
        }
        return values
    }

    private func image(width: Int, height: Int, rgba: [UInt8]) throws -> CGImage {
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let provider = try XCTUnwrap(CGDataProvider(data: Data(rgba) as CFData))
        return try XCTUnwrap(CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                     bytesPerRow: width * 4, space: colorSpace,
                                     bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Big.rawValue |
                                         CGImageAlphaInfo.premultipliedLast.rawValue),
                                     provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    }

    private func solidImage(width: Int, height: Int) throws -> CGImage {
        try image(width: width, height: height, rgba: [UInt8](repeating: 255, count: width * height * 4))
    }

    private func floats(_ input: PPOCRRecognizer.InputTensor) -> [Float] {
        Array(UnsafeBufferPointer(start: input.data.bytes.assumingMemoryBound(to: Float.self),
                                  count: input.data.length / MemoryLayout<Float>.stride))
    }

    private static let bundles = [Bundle.main, Bundle(for: PPOCRRecognizerTests.self)]
    private static let bundledRecognizer: Result<PPOCRRecognizer, Error> = Result {
        for bundle in bundles {
            let required = [("recognizer-cn", "onnx"), ("recognizer-en", "onnx"), ("characters", "json")]
            if required.allSatisfy({ bundle.url(forResource: $0.0, withExtension: $0.1, subdirectory: "PPOCRv5") != nil }) {
                return try PPOCRRecognizer(bundle: bundle)
            }
        }
        throw PPOCRError.missingResource("PPOCRv5/{recognizer-cn.onnx, recognizer-en.onnx, characters.json}")
    }

    private func sampleImage(_ name: String) throws -> CGImage {
        let url = try XCTUnwrap(Self.bundles.compactMap {
            $0.url(forResource: name, withExtension: "png", subdirectory: "PPOCRSamples")
        }.first, "Register PPOCRSamples/\(name).png in the main or test bundle")
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        return try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    private func assertValidConfidence(_ result: PPOCRLineResult, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(result.confidence.isFinite, file: file, line: line)
        XCTAssertGreaterThan(result.confidence, 0, file: file, line: line)
        XCTAssertLessThanOrEqual(result.confidence, 1, file: file, line: line)
    }

    private final class ConcurrentResults: @unchecked Sendable {
        private let lock = NSLock()
        private var results: [Result<PPOCRLineResult, Error>?] = [nil, nil]

        func set(_ result: Result<PPOCRLineResult, Error>, at index: Int) {
            lock.lock()
            defer { lock.unlock() }
            results[index] = result
        }

        func value(at index: Int) -> Result<PPOCRLineResult, Error>? {
            lock.lock()
            defer { lock.unlock() }
            return results[index]
        }
    }
}
