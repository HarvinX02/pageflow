import CoreImage
import Foundation
import UIKit
import Vision

/// Vision proposes geometry; the bundled recognizers supply all saved wording.
enum PPOCRPageRecognition {
    private static let context = CIContext(options: [.cacheIntermediates: false])
    typealias Prediction = (text: String, confidence: Float)

    static func lines(in bitmap: CGImage, observations: [VNRecognizedTextObservation],
                      predict: ((CGImage) throws -> Prediction)? = nil) throws -> [OCRTextLine] {
        var lines: [OCRTextLine] = []
        for observation in observations {
            guard let proposal = observation.topCandidates(1).first else { continue }
            let ranges = chunkRanges(in: proposal.string)
            let proposedBoxes = ranges.map { try? proposal.boundingBox(for: $0) }
            // Some OS/language combinations return a whole-line rectangle for
            // each character range. Never recognize that same whole line repeatedly.
            let canSplit = ranges.count > 1 && proposedBoxes.allSatisfy { rectangle in
                guard let rectangle else { return false }
                return rectangle.boundingBox.width < observation.boundingBox.width * 0.96
            }
            let boxes: [VNRectangleObservation] = canSplit
                ? proposedBoxes.compactMap { $0 } : [observation]
            var text = ""
            var confidence: Float = 1
            for (index, box) in boxes.enumerated() {
                let crop = try rectifiedCrop(bitmap, rectangle: box)
                let result: Prediction
                if let predict { result = try predict(crop) }
                else {
                    let value = try PPOCRRecognizer.shared.get().recognize(crop)
                    result = (value.text, value.confidence)
                }
                let wording = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !wording.isEmpty else { continue }
                text += wording
                confidence = min(confidence, result.confidence)
                if canSplit, index < boxes.count - 1,
                   proposal.string[ranges[index]].last?.isWhitespace == true {
                    text += " "
                }
            }
            guard !text.isEmpty else { continue }
            if ranges.count > 1 && !canSplit { confidence = min(confidence, 0.74) }
            let original = observation.boundingBox
            let edgeHeight = (hypot(observation.topLeft.x - observation.bottomLeft.x,
                                    observation.topLeft.y - observation.bottomLeft.y)
                            + hypot(observation.topRight.x - observation.bottomRight.x,
                                    observation.topRight.y - observation.bottomRight.y)) / 2
            let height = max(original.height * 0.45, min(original.height, edgeHeight))
            let storedBox = CGRect(x: original.minX, y: original.midY - height / 2,
                                   width: original.width, height: height)
            lines.append(OCRTextLine(text: text, box: storedBox, confidence: confidence))
        }
        return lines
    }

    /// Keep word boundaries when possible; do not remove repeated glyphs across
    /// chunks, since they may be legitimate numbers or repeated Chinese characters.
    static func chunkRanges(in text: String, maximumCharacters: Int = 22) -> [Range<String.Index>] {
        guard maximumCharacters > 0 else { return [] }
        var result: [Range<String.Index>] = []
        var start = text.startIndex
        while start < text.endIndex {
            var end = text.index(start, offsetBy: maximumCharacters, limitedBy: text.endIndex) ?? text.endIndex
            if end < text.endIndex {
                let minimum = text.index(start, offsetBy: maximumCharacters / 2)
                var boundary = end
                while boundary > minimum {
                    let previous = text.index(before: boundary)
                    if text[previous].isWhitespace { end = boundary; break }
                    boundary = previous
                }
            }
            result.append(start..<end)
            start = end
        }
        return result
    }

    private static func rectifiedCrop(_ bitmap: CGImage, rectangle: VNRectangleObservation) throws -> CGImage {
        let size = CGSize(width: bitmap.width, height: bitmap.height)
        func pixel(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x * size.width, y: point.y * size.height) }
        let tl = pixel(rectangle.topLeft), tr = pixel(rectangle.topRight)
        let bl = pixel(rectangle.bottomLeft), br = pixel(rectangle.bottomRight)
        let horizontal = CGPoint(x: ((tr.x - tl.x) + (br.x - bl.x)) / 2,
                                 y: ((tr.y - tl.y) + (br.y - bl.y)) / 2)
        let vertical = CGPoint(x: ((tl.x - bl.x) + (tr.x - br.x)) / 2,
                               y: ((tl.y - bl.y) + (tr.y - br.y)) / 2)
        let horizontalPadding = min(0.015, 2 / max(1, hypot(horizontal.x, horizontal.y)))
        let verticalPadding = min(0.10, 3 / max(1, hypot(vertical.x, vertical.y)))
        func expanded(_ p: CGPoint, _ x: CGFloat, _ y: CGFloat) -> CIVector {
            CIVector(x: min(size.width, max(0, p.x + horizontal.x * x * horizontalPadding
                                           + vertical.x * y * verticalPadding)),
                     y: min(size.height, max(0, p.y + horizontal.y * x * horizontalPadding
                                            + vertical.y * y * verticalPadding)))
        }
        let input = CIImage(cgImage: bitmap)
        let output = input.applyingFilter("CIPerspectiveCorrection", parameters: [
            "inputTopLeft": expanded(tl, -1, 1), "inputTopRight": expanded(tr, 1, 1),
            "inputBottomLeft": expanded(bl, -1, -1), "inputBottomRight": expanded(br, 1, -1)
        ])
        guard output.extent.width >= 2, output.extent.height >= 2,
              !output.extent.isInfinite, !output.extent.isNull,
              let crop = context.createCGImage(output, from: output.extent) else {
            throw ScanLibraryError.invalidImage
        }
        return crop
    }
}
