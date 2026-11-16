import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UIKit
import Vision

/// Vision coordinates: the origin is at the bottom left of the upright page.
struct OCRTextLine: Codable, Equatable, Sendable {
    let text: String
    let box: CGRect
    let confidence: Float
    let alternatives: [String]

    init(text: String, box: CGRect, confidence: Float = 1, alternatives: [String] = []) {
        self.text = text
        self.box = box
        self.confidence = confidence
        self.alternatives = alternatives
    }

    private enum CodingKeys: String, CodingKey { case text, box, confidence, alternatives }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        text = try values.decode(String.self, forKey: .text)
        box = try values.decode(CGRect.self, forKey: .box)
        confidence = try values.decodeIfPresent(Float.self, forKey: .confidence) ?? 1
        alternatives = try values.decodeIfPresent([String].self, forKey: .alternatives) ?? []
    }
}

struct OCRPageAnalysis: Codable, Equatable, Sendable {
    let lines: [OCRTextLine]
    let text: String
    let rawText: String
    let visualFingerprint: [UInt8]
    let firstParagraphEnd: CGPoint?
    let imageSize: CGSize?

    init(lines: [OCRTextLine], text: String, rawText: String,
         visualFingerprint: [UInt8] = [], firstParagraphEnd: CGPoint? = nil, imageSize: CGSize? = nil) {
        self.lines = lines
        self.text = text
        self.rawText = rawText
        self.visualFingerprint = visualFingerprint
        self.firstParagraphEnd = firstParagraphEnd
        self.imageSize = imageSize
    }
}

enum TextRecognition {
    private static let imageContext = CIContext(options: [.cacheIntermediates: false])
    private struct OrientationEvidence {
        let score: Double
        let horizontalLines: Int
        let meanConfidence: Double
    }

    /// Normal captures trust the camera's orientation metadata. A cheap text-box
    /// detector only invokes OCR direction probes when the printed rows are sideways.
    static func captureUprightImage(_ image: UIImage) throws -> UIImage {
        try captureUprightResult(image).image
    }

    /// The rotation is explicit so a cropped leaf can be traced back to the full
    /// camera original when the user edits its four corners later.
    static func captureUprightResult(_ image: UIImage) throws
        -> (image: UIImage, clockwiseQuarterTurns: Int) {
        let normalized = try normalize(image)
        guard let bitmap = normalized.cgImage else { throw ScanLibraryError.invalidImage }
        let geometry = textGeometry(in: bitmap)
        guard geometry.vertical >= 3, geometry.vertical > geometry.horizontal * 2 else {
            return (normalized, 0)
        }
        return (try? uprightResult(normalized)) ?? (normalized, 0)
    }

    static func uprightImage(_ image: UIImage) throws -> UIImage {
        try uprightResult(image).image
    }

    private static func uprightResult(_ image: UIImage) throws
        -> (image: UIImage, clockwiseQuarterTurns: Int) {
        let normalized = try normalize(image)
        guard let bitmap = normalized.cgImage else { throw ScanLibraryError.invalidImage }
        let probe = thumbnail(bitmap, maximumSide: 1100) ?? bitmap
        let initial = try orientationEvidence(probe, orientation: .up)
        if initial.horizontalLines >= 5 && initial.meanConfidence >= 0.78 {
            return (normalized, 0)
        }
        var bestOrientation = CGImagePropertyOrientation.up
        var best = initial
        for orientation in [CGImagePropertyOrientation.right, .left, .down] {
            let candidate = try orientationEvidence(probe, orientation: orientation)
            if candidate.score > best.score {
                best = candidate
                bestOrientation = orientation
            }
        }
        guard bestOrientation != .up, best.horizontalLines >= 3,
              best.meanConfidence >= 0.55,
              best.score > max(initial.score * 1.5, initial.score + 25)
        else { return (normalized, 0) }
        let uiOrientation: UIImage.Orientation
        let turns: Int
        switch bestOrientation {
        case .right: uiOrientation = .right; turns = 1
        case .left: uiOrientation = .left; turns = 3
        case .down: uiOrientation = .down; turns = 2
        default: uiOrientation = .up; turns = 0
        }
        return (try normalize(UIImage(cgImage: bitmap, scale: 1, orientation: uiOrientation)), turns)
    }

    static func analyze(at url: URL, engine: LocalOCREngine = .current) throws -> OCRPageAnalysis {
        guard let image = UIImage(contentsOfFile: url.path) else {
            throw ScanLibraryError.invalidImage
        }
        let normalized = try normalize(image)
        guard var bitmap = normalized.cgImage else { throw ScanLibraryError.invalidImage }
        // The first full-resolution request is the final request for a readable page.
        // Previously every leaf repeated 1–4 direction OCR probes before this request.
        var observations = try recognize(bitmap)
        let confidence = meanConfidence(observations)
        let horizontal = observations.filter { $0.boundingBox.width > $0.boundingBox.height * 2 }.count
        if (horizontal < 3 && confidence < 0.80) || confidence < 0.55 {
            let geometry = textGeometry(in: bitmap)
            if geometry.horizontal + geometry.vertical >= 3,
               let upright = try? uprightImage(normalized), let candidate = upright.cgImage,
               candidate !== bitmap {
                let rescued = try recognize(candidate)
                if recognitionScore(rescued) > recognitionScore(observations) * 1.10 {
                    bitmap = candidate
                    observations = rescued
                }
            }
        }

        if engine == .ppocrV5 {
            // Vision supplies page direction and line geometry; only the bundled
            // PP-OCRv5 recognizers produce the saved wording on this path.
            let lines = deskew(try PPOCRPageRecognition.lines(in: bitmap, observations: observations),
                               slope: pageSlope(observations))
            return OCRPageAnalysis(
                lines: lines, text: OCRParagraphFormatter.format(lines),
                rawText: OCRParagraphFormatter.rawText(lines),
                visualFingerprint: fingerprint(bitmap),
                firstParagraphEnd: OCRParagraphFormatter.firstParagraphEnd(lines),
                imageSize: CGSize(width: bitmap.width, height: bitmap.height))
        }

        let primary = textLines(from: observations)
        let detected = textRectangles(in: bitmap)
        let regions = OCRRegionRefinement.regions(lines: primary, detectedText: detected,
                                                  imageSize: CGSize(width: bitmap.width, height: bitmap.height))
        var regional: [OCRTextLine] = []
        for region in regions {
            // Crop actual pixels rather than running a second full-page request with
            // one large ROI. Reuse page coordinates and one global tilt estimate.
            guard let crop = recognitionCrop(bitmap, region: region) else { continue }
            let input = enhancedImage(crop.image) ?? crop.image
            if let observations = try? recognize(input, correctingLanguage: false) {
                regional.append(contentsOf: OCRRegionRefinement.map(textLines(from: observations), from: crop.region))
            }
        }
        var lines = reconcile(primary: primary, enhanced: regional, reviewConfidentDisagreements: true)
        lines = OCRRegionRefinement.recoverMissing(primary: lines, refined: regional, detectedText: detected)
        lines = deskew(lines, slope: pageSlope(observations))
        return OCRPageAnalysis(
            lines: lines,
            text: OCRParagraphFormatter.format(lines),
            rawText: OCRParagraphFormatter.rawText(lines),
            visualFingerprint: fingerprint(bitmap),
            firstParagraphEnd: OCRParagraphFormatter.firstParagraphEnd(lines),
            imageSize: CGSize(width: bitmap.width, height: bitmap.height)
        )
    }

    private static func textLines(from observations: [VNRecognizedTextObservation]) -> [OCRTextLine] {
        return observations.compactMap { observation -> OCRTextLine? in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            let original = observation.boundingBox
            let edgeHeight = (hypot(observation.topLeft.x - observation.bottomLeft.x,
                                    observation.topLeft.y - observation.bottomLeft.y)
                            + hypot(observation.topRight.x - observation.bottomRight.x,
                                    observation.topRight.y - observation.bottomRight.y)) / 2
            let height = max(original.height * 0.45, min(original.height, edgeHeight))
            let box = CGRect(x: original.minX,
                             y: original.midY - height / 2,
                             width: original.width, height: height)
            return OCRTextLine(text: candidate.string, box: box, confidence: candidate.confidence,
                               alternatives: reviewAlternatives(primaryText: candidate.string,
                                   confidence: candidate.confidence,
                                   candidates: observation.topCandidates(3).dropFirst().map { ($0.string, $0.confidence) }))
        }
    }

    /// A distant runner-up is not evidence of ambiguity on an otherwise clear row.
    /// Close alternatives still trigger regional review even when top confidence is high.
    static func reviewAlternatives(primaryText: String, confidence: Float,
                                   candidates: [(text: String, confidence: Float)]) -> [String] {
        var result: [String] = []
        for candidate in candidates {
            guard candidate.confidence >= confidence - 0.100_001,
                  !candidate.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  candidate.text != primaryText, !result.contains(candidate.text) else { continue }
            result.append(candidate.text)
        }
        return Array(result.prefix(3))
    }

    private static func pageSlope(_ observations: [VNRecognizedTextObservation]) -> CGFloat {
        let slopes = observations.compactMap { observation -> CGFloat? in
            let dx = observation.bottomRight.x - observation.bottomLeft.x
            guard dx > 0.12 else { return nil }
            let slope = (observation.bottomRight.y - observation.bottomLeft.y) / dx
            return abs(slope) < 0.20 ? slope : nil
        }
        return slopes.count >= 3 ? median(slopes) : 0
    }

    private static func deskew(_ lines: [OCRTextLine], slope: CGFloat) -> [OCRTextLine] {
        lines.map { line in
            OCRTextLine(text: line.text, box: line.box.offsetBy(dx: 0, dy: -slope * (line.box.midX - 0.5)),
                        confidence: line.confidence, alternatives: line.alternatives)
        }
    }

    private static func recognitionCrop(_ bitmap: CGImage, region: CGRect) -> (image: CGImage, region: CGRect)? {
        let size = CGSize(width: bitmap.width, height: bitmap.height)
        let pixels = CGRect(x: region.minX * size.width, y: (1 - region.maxY) * size.height,
                            width: region.width * size.width, height: region.height * size.height)
            .integral.intersection(CGRect(origin: .zero, size: size))
        guard pixels.width >= 24, pixels.height >= 16, let cropped = bitmap.cropping(to: pixels) else { return nil }
        let exactRegion = CGRect(x: pixels.minX / size.width, y: 1 - pixels.maxY / size.height,
                                 width: pixels.width / size.width, height: pixels.height / size.height)
        // Small glyphs get modest interpolation, not invented image detail.
        let scale = min(2, 2600 / CGFloat(cropped.width))
        guard scale > 1.1 else { return (cropped, exactRegion) }
        let image = CIImage(cgImage: cropped).applyingFilter("CILanczosScaleTransform", parameters: [
            kCIInputScaleKey: scale, kCIInputAspectRatioKey: 1
        ])
        return (imageContext.createCGImage(image, from: image.extent) ?? cropped, exactRegion)
    }

    /// A confidence increase alone is insufficient: the region and amount of text
    /// must agree, and numeric changes remain a manual-review decision.
    static func reconcile(primary: [OCRTextLine], enhanced: [OCRTextLine],
                          reviewConfidentDisagreements: Bool = false) -> [OCRTextLine] {
        primary.map { original in
            guard original.confidence < 0.85 || reviewConfidentDisagreements,
                  let alternative = enhanced.max(by: {
                      overlap(original.box, $0.box) < overlap(original.box, $1.box)
                  }), overlap(original.box, alternative.box) >= 0.65 else { return original }
            let lengthRatio = Double(min(original.text.count, alternative.text.count)) /
                Double(max(1, max(original.text.count, alternative.text.count)))
            let sameNumbers = PageDuplicateDetector.numericTokens(in: original.text) == PageDuplicateDetector.numericTokens(in: alternative.text)
            let replace = original.confidence < 0.85 && alternative.confidence >= original.confidence + 0.12 &&
                alternative.confidence >= 0.80 && lengthRatio >= 0.80 && sameNumbers &&
                similarWording(original.text, alternative.text)
            if original.confidence >= 0.85 &&
                (original.text == alternative.text || alternative.confidence < 0.85 || lengthRatio < 0.80) {
                return original
            }
            let chosen = replace ? alternative : original
            var candidates: [String] = []
            for text in [original.text, alternative.text] + original.alternatives + alternative.alternatives
                where text != chosen.text && !candidates.contains(text) {
                candidates.append(text)
            }
            // Disagreement stays visible for checking even after choosing the stronger result.
            let confidence = original.text == alternative.text ? max(original.confidence, alternative.confidence)
                : min(chosen.confidence, 0.74)
            return OCRTextLine(text: chosen.text, box: original.box, confidence: confidence,
                               alternatives: Array(candidates.prefix(3)))
        }
    }

    /// Equal length and geometry do not establish that two OCR passes read the same
    /// wording. Permit small, ordered corrections; keep larger disagreements for review.
    private static func similarWording(_ first: String, _ second: String) -> Bool {
        let a = Array(first.lowercased().filter { !$0.isWhitespace })
        let b = Array(second.lowercased().filter { !$0.isWhitespace })
        if a == b { return true }
        let length = max(a.count, b.count)
        guard min(a.count, b.count) >= 5, length <= 512 else { return false }
        let allowedEdits = length / 5
        guard abs(a.count - b.count) <= allowedEdits else { return false }
        var previous = Array(0...b.count)
        for (i, character) in a.enumerated() {
            var current = [i + 1] + Array(repeating: 0, count: b.count)
            for j in b.indices {
                let substitution = previous[j] + (character == b[j] ? 0 : 1)
                current[j + 1] = min(substitution, min(previous[j + 1] + 1, current[j] + 1))
            }
            if current.min()! > allowedEdits { return false }
            previous = current
        }
        return previous[b.count] <= allowedEdits
    }

    private static func overlap(_ first: CGRect, _ second: CGRect) -> CGFloat {
        let intersection = first.intersection(second)
        guard !intersection.isNull else { return 0 }
        return intersection.width * intersection.height /
            max(0.000001, max(first.width * first.height, second.width * second.height))
    }

    private static func recognize(_ bitmap: CGImage, correctingLanguage: Bool = true,
                                  region: CGRect? = nil) throws -> [VNRecognizedTextObservation] {
        let request = request(level: .accurate)
        request.usesLanguageCorrection = correctingLanguage
        if let region { request.regionOfInterest = region }
        try VNImageRequestHandler(cgImage: bitmap, orientation: .up, options: [:]).perform([request])
        return request.results ?? []
    }

    private static func meanConfidence(_ observations: [VNRecognizedTextObservation]) -> Double {
        let values = observations.compactMap { $0.topCandidates(1).first?.confidence }
        return values.isEmpty ? 0 : values.reduce(0.0) { $0 + Double($1) } / Double(values.count)
    }

    private static func recognitionScore(_ observations: [VNRecognizedTextObservation]) -> Double {
        observations.reduce(0.0) {
            guard let result = $1.topCandidates(1).first else { return $0 }
            return $0 + Double(min(result.string.count, 80)) * pow(Double(result.confidence), 2)
        }
    }

    private static func textRectangles(in bitmap: CGImage) -> [CGRect] {
        let image = thumbnail(bitmap, maximumSide: 1100) ?? bitmap
        let request = VNDetectTextRectanglesRequest()
        request.reportCharacterBoxes = false
        guard (try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])) != nil else { return [] }
        return (request.results ?? []).map(\.boundingBox)
    }

    private static func textGeometry(in bitmap: CGImage) -> (horizontal: Int, vertical: Int) {
        let boxes = textRectangles(in: bitmap)
        let aspect = CGFloat(bitmap.width) / CGFloat(bitmap.height)
        return (boxes.filter { $0.width * aspect > $0.height * 2.5 }.count,
                boxes.filter { $0.height > $0.width * aspect * 2.5 }.count)
    }

    private static func enhancedImage(_ bitmap: CGImage) -> CGImage? {
        let image = CIImage(cgImage: bitmap)
            .applyingFilter("CIColorControls", parameters: ["inputSaturation": 0, "inputContrast": 1.08])
            .applyingFilter("CIUnsharpMask", parameters: ["inputRadius": 1.2, "inputIntensity": 0.35])
        return imageContext.createCGImage(image, from: image.extent)
    }

    static func recognize(at url: URL) throws -> String { try analyze(at: url).text }

    private static func request(level: VNRequestTextRecognitionLevel) -> VNRecognizeTextRequest {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = level
        request.usesLanguageCorrection = true
        request.minimumTextHeight = 0.004
        if let supported = try? request.supportedRecognitionLanguages() {
            let languages = ["zh-Hans", "zh-Hant", "en-US"].filter { supported.contains($0) }
            if !languages.isEmpty { request.recognitionLanguages = languages }
        }
        return request
    }

    private static func orientationEvidence(_ image: CGImage,
                                             orientation: CGImagePropertyOrientation) throws
        -> OrientationEvidence {
        // Accurate recognition at reduced resolution supports Chinese, unlike the fast
        // recognizer on some OS releases. Full-resolution OCR runs only after this probe.
        let probe = request(level: .accurate)
        try VNImageRequestHandler(cgImage: image, orientation: orientation, options: [:]).perform([probe])
        var weightedCharacters = 0.0
        var confidences = [Double]()
        for observation in probe.results ?? [] {
            guard observation.boundingBox.width > observation.boundingBox.height * 2.0,
                  let text = observation.topCandidates(1).first,
                  text.string.count >= 4 else { continue }
            let confidence = Double(text.confidence)
            weightedCharacters += Double(min(text.string.count, 60)) * confidence * confidence
            confidences.append(confidence)
        }
        return OrientationEvidence(score: weightedCharacters,
                                   horizontalLines: confidences.count,
                                   meanConfidence: confidences.isEmpty ? 0 :
                                    confidences.reduce(0, +) / Double(confidences.count))
    }

    private static func normalize(_ image: UIImage) throws -> UIImage {
        if image.imageOrientation == .up, image.cgImage != nil { return image }
        let width = CGFloat(image.cgImage?.width ?? Int(image.size.width * image.scale))
        let height = CGFloat(image.cgImage?.height ?? Int(image.size.height * image.scale))
        let swapsAxes: Bool
        switch image.imageOrientation {
        case .left, .leftMirrored, .right, .rightMirrored: swapsAxes = true
        default: swapsAxes = false
        }
        let size = CGSize(width: swapsAxes ? height : width, height: swapsAxes ? width : height)
        guard size.width > 0, size.height > 0 else { throw ScanLibraryError.invalidImage }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    private static func thumbnail(_ image: CGImage, maximumSide: CGFloat) -> CGImage? {
        let scale = min(1, maximumSide / CGFloat(max(image.width, image.height)))
        guard let context = CGContext(data: nil, width: max(1, Int(CGFloat(image.width) * scale)),
                                      height: max(1, Int(CGFloat(image.height) * scale)),
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(context.width), height: CGFloat(context.height)))
        return context.makeImage()
    }

    private static func fingerprint(_ image: CGImage) -> [UInt8] {
        let size = 32
        guard let context = CGContext(data: nil, width: size, height: size,
                                      bitsPerComponent: 8, bytesPerRow: size,
                                      space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return [] }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(size), height: CGFloat(size)))
        guard let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return [] }
        return Array(UnsafeBufferPointer(start: bytes, count: size * size))
    }
}

enum OCRParagraphFormatter {
    private struct Paragraph {
        var text: String
        var end: CGPoint
    }

    static func format(_ lines: [OCRTextLine], repeatedMarginalTexts: Set<String> = []) -> String {
        paragraphs(filtered(lines, repeated: repeatedMarginalTexts)).map(\.text)
            .joined(separator: "\n\n")
    }

    /// Preserve each physical text line and its coordinates for both PDF and TXT.
    /// Apply the same marginal-text rules used by the reading view, without reflow.
    static func layoutLines(_ lines: [OCRTextLine], repeatedMarginalTexts: Set<String> = [],
                            watermark: String? = nil) -> [OCRTextLine] {
        filtered(lines, repeated: repeatedMarginalTexts).compactMap { line in
            let text: String
            if let watermark, !watermark.isEmpty {
                text = line.text.replacingOccurrences(of: watermark, with: "",
                                                      options: [.caseInsensitive, .literal])
            } else { text = line.text }
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return OCRTextLine(text: text, box: line.box, confidence: line.confidence,
                               alternatives: line.alternatives)
        }
    }

    static func firstParagraphEnd(_ lines: [OCRTextLine]) -> CGPoint? {
        paragraphs(filtered(lines, repeated: [])).first?.end
    }

    static func rawText(_ lines: [OCRTextLine]) -> String {
        readingBlocks(clean(lines)).flatMap(rows).map(\.text).joined(separator: "\n")
    }

    private static func clean(_ lines: [OCRTextLine]) -> [OCRTextLine] {
        lines.compactMap {
            let text = $0.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, $0.box.width > 0, $0.box.height > 0,
                  $0.box.origin.x.isFinite, $0.box.origin.y.isFinite else { return nil }
            return OCRTextLine(text: text, box: $0.box, confidence: $0.confidence,
                               alternatives: $0.alternatives)
        }
    }

    private static func filtered(_ lines: [OCRTextLine], repeated: Set<String>) -> [OCRTextLine] {
        let all = clean(lines)
        return all.filter { line in
            if MarginalTextDetector.isPageNumber(line) { return false }
            if MarginalTextDetector.isClearlyIsolatedMargin(line, among: all) { return false }
            return !(repeated.contains(MarginalTextDetector.key(line.text)) &&
                     MarginalTextDetector.isCandidate(line, among: all))
        }
    }

    private static func paragraphs(_ lines: [OCRTextLine]) -> [Paragraph] {
        readingBlocks(lines).flatMap { block -> [Paragraph] in
            let ordered = rows(block)
            guard let first = ordered.first else { return [] }
            let height = median(ordered.map(\.box.height))
            let leftEdges = ordered.map(\.box.minX).sorted()
            let rightEdges = ordered.map(\.box.maxX).sorted()
            let left = leftEdges[leftEdges.count / 5]
            let right = rightEdges[min(rightEdges.count - 1, rightEdges.count * 4 / 5)]
            let width = max(0.01, right - left)
            let indent = max(height * 0.8, width * 0.018)
            let shortLine = max(height * 2.2, width * 0.14)
            let pitches = zip(ordered, ordered.dropFirst()).map { pair in pair.0.box.midY - pair.1.box.midY }
                .filter { $0 > height * 0.6 && $0 < height * 3 }
            let pitch = pitches.isEmpty ? height * 1.4 : median(pitches)
            var result = [Paragraph]()
            var paragraph = Paragraph(text: first.text, end: CGPoint(x: first.box.maxX, y: first.box.midY))
            for (previous, current) in zip(ordered, ordered.dropFirst()) {
                let largeGap = previous.box.midY - current.box.midY > max(pitch * 1.5, height * 1.8)
                let indented = current.box.minX - left > indent
                let previousShort = right - previous.box.maxX > shortLine
                let returnsToMargin = current.box.minX - left <= indent
                if largeGap || indented || (previousShort && returnsToMargin) {
                    result.append(paragraph)
                    paragraph.text = current.text
                } else {
                    paragraph.text += separator(after: paragraph.text, before: current.text) + current.text
                }
                paragraph.end = CGPoint(x: current.box.maxX, y: current.box.midY)
            }
            result.append(paragraph)
            return result
        }
    }

    /// Find a vertical whitespace gutter before grouping rows. Reading all rows by y
    /// first would alternate the left and right pages of an unsplit spread.
    private static func readingBlocks(_ lines: [OCRTextLine], depth: Int = 0) -> [[OCRTextLine]] {
        guard lines.count >= 6, depth < 3 else { return lines.isEmpty ? [] : [lines] }
        let height = median(lines.map(\.box.height))
        var best: (divider: CGFloat, score: CGFloat)?
        for step in 25...75 {
            let divider = CGFloat(step) / 100
            let left = lines.filter { $0.box.maxX <= divider }
            let right = lines.filter { $0.box.minX >= divider }
            let spanning = lines.count - left.count - right.count
            guard left.count >= 3, right.count >= 3,
                  spanning <= max(1, lines.count / 8) else { continue }
            let gap = (right.map(\.box.minX).min() ?? divider)
                - (left.map(\.box.maxX).max() ?? divider)
            guard gap >= max(0.025, height * 0.8),
                  median(left.map(\.box.width)) >= 0.14,
                  median(right.map(\.box.width)) >= 0.14 else { continue }
            let overlap = min(left.map(\.box.maxY).max() ?? 0, right.map(\.box.maxY).max() ?? 0)
                - max(left.map(\.box.minY).min() ?? 1, right.map(\.box.minY).min() ?? 1)
            guard overlap >= height * 2.5 else { continue }
            let score = gap * CGFloat(min(left.count, right.count)) - CGFloat(spanning) * 0.02
            if best == nil || score > best!.score { best = (divider, score) }
        }
        guard let divider = best?.divider else { return [lines] }
        let spanning = rows(lines.filter { $0.box.minX < divider && $0.box.maxX > divider })
        let columnLines = lines.filter { $0.box.maxX <= divider || $0.box.minX >= divider }
        var blocks = [[OCRTextLine]]()
        var ceiling = CGFloat.infinity
        // A full-width title/section line forms a horizontal band boundary.
        for span in spanning {
            let band = columnLines.filter { $0.box.midY < ceiling && $0.box.midY > span.box.midY }
            for column in [band.filter { $0.box.maxX <= divider }, band.filter { $0.box.minX >= divider }] {
                blocks += readingBlocks(column, depth: depth + 1)
            }
            blocks.append([span])
            ceiling = span.box.midY
        }
        let remaining = columnLines.filter { $0.box.midY < ceiling }
        for column in [remaining.filter { $0.box.maxX <= divider }, remaining.filter { $0.box.minX >= divider }] {
            blocks += readingBlocks(column, depth: depth + 1)
        }
        return blocks
    }

    private static func rows(_ lines: [OCRTextLine]) -> [OCRTextLine] {
        let ordered = lines.sorted {
            if $0.box.midY == $1.box.midY { return $0.box.minX < $1.box.minX }
            return $0.box.midY > $1.box.midY
        }
        var groups = [[OCRTextLine]]()
        for line in ordered {
            if let index = groups.indices.last, let anchor = groups[index].first,
               abs(anchor.box.midY - line.box.midY) <= min(anchor.box.height, line.box.height) * 0.48 {
                groups[index].append(line)
            } else {
                groups.append([line])
            }
        }
        return groups.map { fragments in
            let sorted = fragments.sorted { $0.box.minX < $1.box.minX }
            var text = ""
            var bounds = CGRect.null
            for fragment in sorted {
                if !text.isEmpty { text += separator(after: text, before: fragment.text) }
                text += fragment.text
                bounds = bounds.union(fragment.box)
            }
            return OCRTextLine(text: text, box: bounds,
                               confidence: sorted.map(\.confidence).min() ?? 0)
        }
    }

    private static func separator(after previous: String, before next: String) -> String {
        guard let last = previous.last, let first = next.first else { return "" }
        if last == "-" || last == "\u{00AD}" || isCJK(last) || isCJK(first) { return "" }
        if ",.;:!?)]}".contains(first) { return "" }
        return " "
    }

    private static func isCJK(_ character: Character) -> Bool {
        character.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x3000...0x30FF, 0x3400...0x9FFF, 0xF900...0xFAFF,
                 0xFF00...0xFFEF, 0x20000...0x2FA1F: return true
            default: return false
            }
        }
    }
}

enum MarginalTextDetector {
    /// A unique running footer can be safely separated only with strong spatial
    /// evidence. Keep footnote blocks, marked notes, large titles and sparse pages.
    static func isClearlyIsolatedMargin(_ line: OCRTextLine, among lines: [OCRTextLine]) -> Bool {
        guard line.box.midY < 0.10 || line.box.midY > 0.94,
              line.box.width <= 0.55, line.text.count <= 40 else { return false }
        let body = lines.filter {
            $0.box.midY >= 0.16 && $0.box.midY <= 0.87 && $0.box.width >= 0.25
        }
        guard body.count >= 6 else { return false }
        let height = median(body.map(\.box.height))
        guard line.box.height <= height * 0.72,
              (body.map { abs($0.box.midY - line.box.midY) }.min() ?? 0) >= height * 3.5
        else { return false }
        return !isFootnote(line, among: lines, bodyHeight: height)
    }

    private static func isFootnote(_ line: OCRTextLine, among lines: [OCRTextLine], bodyHeight: CGFloat) -> Bool {
        let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.range(of: #"^(?:[\*†‡①②③④⑤⑥⑦⑧⑨⑩]|\d+[.、)）]|注|註|按[:：]|编者|編者|译者|譯者|Note\b|Source\b)"#,
                      options: [.regularExpression, .caseInsensitive]) != nil { return true }
        // Two or more nearby small lines are a footnote block, not a running label.
        let nearbySmallLines = lines.filter {
            $0 != line && !isPageNumber($0) && $0.box.height <= bodyHeight * 0.85 &&
            abs($0.box.midY - line.box.midY) <= max(line.box.height, $0.box.height) * 2.6
        }
        return !nearbySmallLines.isEmpty
    }

    static func repeatedTexts(in analyses: [OCRPageAnalysis]) -> Set<String> {
        var counts = [String: Int]()
        for analysis in analyses {
            let candidates = Set(analysis.lines.filter { isCandidate($0, among: analysis.lines) }
                .map { key($0.text) }.filter { !$0.isEmpty })
            for candidate in candidates { counts[candidate, default: 0] += 1 }
        }
        return Set(counts.filter { $0.value >= 2 }.map(\.key))
    }

    static func key(_ text: String) -> String {
        text.lowercased().replacingOccurrences(of: #"[\s\p{P}\d]+"#, with: "", options: .regularExpression)
    }

    static func isPageNumber(_ line: OCRTextLine) -> Bool {
        let bottom = line.box.midY < 0.13
        let top = line.box.midY > 0.93
        guard bottom || top, line.box.width < 0.18 else { return false }
        let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.range(of: #"^(?:[-—–·•]\s*)?(?:(?:第\s*)?\d{1,4}(?:\s*页)?|[ivxlcdmIVXLCDM]{1,7})(?:\s*[-—–·•])?$"#,
                          options: .regularExpression) != nil
    }

    static func isCandidate(_ line: OCRTextLine, among lines: [OCRTextLine]) -> Bool {
        guard line.box.midY < 0.16 || line.box.midY > 0.87,
              line.text.count <= 70 else { return false }
        let body = lines.filter { $0.box.midY >= 0.16 && $0.box.midY <= 0.87 }
        guard body.count >= 3 else { return false }
        let bodyHeight = median(body.map(\.box.height))
        // A large title or a normal body line near the page edge is never excluded
        // just for sharing words with another page.
        guard line.box.height <= bodyHeight * 1.08 else { return false }
        guard !isFootnote(line, among: lines, bodyHeight: bodyHeight) else { return false }
        let nearest = body.map { abs($0.box.midY - line.box.midY) }.min() ?? 0
        return line.box.height <= bodyHeight * 0.86 || nearest >= bodyHeight * 2.8
    }
}

enum PageDuplicateDetector {
    static func openingPrefix(in text: String, count: Int = 8) -> String {
        String(normalized(text).prefix(max(0, count)))
    }

    static func isRecentDuplicate(_ current: OCRPageAnalysis, of previous: OCRPageAnalysis) -> Bool {
        let currentText = normalized(current.text)
        let previousText = normalized(previous.text)
        let currentOpening = openingPrefix(in: current.text)
        let previousOpening = openingPrefix(in: previous.text)
        guard currentOpening.count == 8, previousOpening.count == 8,
              similarity(currentOpening, previousOpening) >= 0.75,
              numericTokens(in: current.text) == numericTokens(in: previous.text) else { return false }
        guard min(currentText.count, previousText.count) >= 24 else { return false }
        let lengthRatio = Double(min(currentText.count, previousText.count)) /
            Double(max(1, max(currentText.count, previousText.count)))
        let sameText = lengthRatio >= 0.55 && similarity(currentText, previousText) >= 0.80
        let sameVisual = lengthRatio >= 0.85 && similarity(currentText, previousText) >= 0.60 &&
            visualMatch(current.visualFingerprint, previous.visualFingerprint)
        return sameText || sameVisual
    }

    static func isDuplicate(_ current: OCRPageAnalysis, of previous: OCRPageAnalysis) -> Bool {
        let currentText = normalized(current.text)
        let previousText = normalized(previous.text)
        // Sparse pages, chapter headings and OCR failures are ambiguous, and remain active.
        guard min(currentText.count, previousText.count) >= 100,
              min(current.lines.count, previous.lines.count) >= 4 else { return false }
        // Page numbers have already been excluded from analysis.text. A changed
        // amount, date or body number is evidence of different content, even when
        // the surrounding contract/template wording and image look identical.
        guard numericTokens(in: current.text) == numericTokens(in: previous.text) else { return false }
        let ratio = Double(min(currentText.count, previousText.count)) /
            Double(max(currentText.count, previousText.count))
        guard ratio >= 0.90, similarity(currentText, previousText) >= 0.94,
              hasSmallOrderedDifference(currentText, previousText) else { return false }

        let sameOpening = similarity(String(currentText.prefix(36)), String(previousText.prefix(36))) >= 0.94
        let currentParagraph = normalized(current.text.components(separatedBy: "\n\n").first ?? "")
        let previousParagraph = normalized(previous.text.components(separatedBy: "\n\n").first ?? "")
        let sameEnding = min(currentParagraph.count, previousParagraph.count) >= 24 &&
            similarity(String(currentParagraph.suffix(24)), String(previousParagraph.suffix(24))) >= 0.90
        let sameLayout: Bool
        if let first = current.firstParagraphEnd, let second = previous.firstParagraphEnd {
            sameLayout = abs(first.x - second.x) <= 0.045 && abs(first.y - second.y) <= 0.04
        } else { sameLayout = false }
        let sameVisual = visualMatch(current.visualFingerprint, previous.visualFingerprint)
        // Body similarity is mandatory. An opening alone, a matching header, or the
        // same paragraph height cannot discard a different continuation page.
        let confirmations = [sameOpening, sameEnding && sameLayout, sameVisual].filter { $0 }.count
        return confirmations >= 2
    }

    private static func normalized(_ text: String) -> String {
        String(String.UnicodeScalarView(
            text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
        ))
    }

    static func numericTokens(in text: String) -> [String] {
        let folded = text.folding(options: [.widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        guard let pattern = try? NSRegularExpression(pattern: #"[-+−]?\d+(?:[.,，．:/]\d+)*[%％]?"#) else { return [] }
        return pattern.matches(in: folded, range: NSRange(folded.startIndex..., in: folded)).compactMap {
            Range($0.range, in: folded).map { String(folded[$0]) }
        }
    }

    /// Banded edit distance keeps sequence evidence, unlike an unordered trigram set.
    /// Allow at most 1.5% OCR edits (24 maximum), and stop as soon as the band fails.
    private static func hasSmallOrderedDifference(_ left: String, _ right: String) -> Bool {
        if left == right { return true }
        let first = Array(left)
        let second = Array(right)
        let budget = max(1, min(24, Int(Double(max(first.count, second.count)) * 0.015)))
        guard abs(first.count - second.count) <= budget else { return false }
        let infinity = budget + 1
        var previous = [Int](repeating: infinity, count: second.count + 1)
        var current = previous
        for column in 0...min(second.count, budget) { previous[column] = column }
        for row in 1...first.count {
            let lower = max(1, row - budget)
            let upper = min(second.count, row + budget)
            guard lower <= upper else { return false }
            current[0] = min(row, infinity)
            if lower > 1 { current[lower - 1] = infinity }
            if upper < second.count { current[upper + 1] = infinity }
            var minimum = infinity
            for column in lower...upper {
                let replacement = previous[column - 1] + (first[row - 1] == second[column - 1] ? 0 : 1)
                current[column] = min(min(previous[column] + 1, current[column - 1] + 1), replacement)
                minimum = min(minimum, current[column])
            }
            if minimum > budget { return false }
            swap(&previous, &current)
        }
        return previous[second.count] <= budget
    }

    private static func similarity(_ left: String, _ right: String) -> Double {
        if left == right { return left.isEmpty ? 0 : 1 }
        let first = shingles(left)
        let second = shingles(right)
        guard !first.isEmpty, !second.isEmpty else { return 0 }
        return 2 * Double(first.intersection(second).count) / Double(first.count + second.count)
    }

    private static func shingles(_ text: String) -> Set<String> {
        let characters = Array(text)
        guard characters.count >= 3 else { return Set([text]) }
        return Set((0...(characters.count - 3)).map { String(characters[$0...($0 + 2)]) })
    }

    private static func visualMatch(_ first: [UInt8], _ second: [UInt8]) -> Bool {
        guard first.count == second.count, first.count >= 256 else { return false }
        let firstMean = first.reduce(0.0) { $0 + Double($1) } / Double(first.count)
        let secondMean = second.reduce(0.0) { $0 + Double($1) } / Double(second.count)
        let contrast = first.reduce(0.0) { $0 + abs(Double($1) - firstMean) } / Double(first.count)
        guard contrast >= 5 else { return false }
        let difference = zip(first, second).reduce(0.0) {
            $0 + abs((Double($1.0) - firstMean) - (Double($1.1) - secondMean))
        } / Double(first.count)
        return difference <= 7.5
    }
}

private func median(_ values: [CGFloat]) -> CGFloat {
    guard !values.isEmpty else { return 0 }
    let ordered = values.sorted()
    return ordered[ordered.count / 2]
}
