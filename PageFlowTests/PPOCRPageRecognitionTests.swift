import UIKit
import Vision
import XCTest
@testable import PageFlow

final class PPOCRPageRecognitionTests: XCTestCase {
    func testDefaultAndStoredEngineSelection() {
        let name = "PPOCR-default-\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(LocalOCREngine.selected(in: defaults), .ppocrV5)
        defaults.set("vision", forKey: LocalOCREngine.preferenceKey)
        XCTAssertEqual(LocalOCREngine.selected(in: defaults), .vision)
        defaults.set("unknown", forKey: LocalOCREngine.preferenceKey)
        XCTAssertEqual(LocalOCREngine.selected(in: defaults), .ppocrV5)
    }

    func testLongLineChunksPreserveEveryCharacterIncludingRepeatedDigitsAndSpaces() {
        for source in [String(repeating: "书页", count: 30),
                       "The total is 1111.11 and the final amount is 2222.22 dollars.",
                       "中英文 mixed text 111111.00 不应被边界去重或丢字"] {
            let ranges = PPOCRPageRecognition.chunkRanges(in: source)
            XCTAssertEqual(ranges.map { String(source[$0]) }.joined(), source)
            XCTAssertTrue(ranges.allSatisfy { source[$0].count <= 22 })
        }
    }

    func testMoreThanSixLinesUsePredictorWordingAndPreserveGeometry() throws {
        let bitmap = try pageBitmap()
        let observations = try detect(bitmap)
        XCTAssertGreaterThan(observations.count, 6)
        var calls = 0
        let lines = try PPOCRPageRecognition.lines(in: bitmap, observations: observations) { crop in
            calls += 1
            XCTAssertGreaterThan(crop.width, crop.height)
            return ("微调模型输出", 0.9)
        }
        XCTAssertEqual(lines.count, observations.count)
        XCTAssertGreaterThan(calls, 6)
        XCTAssertTrue(lines.allSatisfy { $0.text == "微调模型输出" })
        XCTAssertTrue(lines.allSatisfy { $0.box.minX >= 0 && $0.box.maxX <= 1 && $0.box.minY >= 0 && $0.box.maxY <= 1 })
    }

    func testInferenceErrorPropagatesWithoutSubstitutingVisionText() throws {
        enum TestFailure: Error { case inference }
        let bitmap = try pageBitmap()
        XCTAssertThrowsError(try PPOCRPageRecognition.lines(in: bitmap, observations: detect(bitmap)) { _ in
            throw TestFailure.inference
        }) { XCTAssertTrue($0 is TestFailure) }
    }

    func testSavedPageUsesBundledModelsAfterVisionLineRectification() throws {
        let bundle = Bundle(for: Self.self)
        func sample(_ name: String) throws -> UIImage {
            let url = try XCTUnwrap(bundle.url(forResource: name, withExtension: "png", subdirectory: "PPOCRSamples"))
            return try XCTUnwrap(UIImage(contentsOfFile: url.path))
        }
        let chinese = try sample("sample_1")
        let english = try sample("en_sample")
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let page: UIImage = UIGraphicsImageRenderer(size: CGSize(width: 1000, height: 1400), format: format).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 1000, height: 1400))
            for row in 0..<8 {
                let image = row.isMultiple(of: 2) ? chinese : english
                let y = CGFloat(100 + row * 150)
                let frame = CGRect(x: 100, y: y, width: image.size.width * 2, height: image.size.height * 2)
                image.draw(in: frame)
            }
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ppocr-page-\(UUID()).png")
        defer { try? FileManager.default.removeItem(at: url) }
        let data = try XCTUnwrap(page.pngData())
        try data.write(to: url)
        let analysis = try TextRecognition.analyze(at: url, engine: .ppocrV5)
        XCTAssertEqual(analysis.lines.count, 8)
        XCTAssertEqual(analysis.lines.filter { $0.text == "跳蚤市场以及其" }.count, 4)
        XCTAssertEqual(analysis.lines.filter { $0.text == "DISTILLERY" }.count, 4)
        XCTAssertEqual(analysis.imageSize, CGSize(width: 1000, height: 1400))
    }

    private func pageBitmap() throws -> CGImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: 1100, height: 1500), format: format).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 1100, height: 1500))
            for row in 0..<10 {
                ("ROW \(row) APPLE PROPOSAL" as NSString).draw(at: CGPoint(x: 90, y: 90 + row * 130),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 37), .foregroundColor: UIColor.black])
            }
        }
        return try XCTUnwrap(image.cgImage)
    }

    private func detect(_ bitmap: CGImage) throws -> [VNRecognizedTextObservation] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        try VNImageRequestHandler(cgImage: bitmap).perform([request])
        return request.results ?? []
    }
}
