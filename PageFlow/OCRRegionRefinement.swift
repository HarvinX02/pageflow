import CoreGraphics
import Foundation

/// Plans bounded, real pixel crops. A Vision ROI alone still sends the entire
/// bitmap to the recognizer, which can lose small print when it resizes input.
enum OCRRegionRefinement {
    static let maximumRegions = 6
    private static let page = CGRect(x: 0, y: 0, width: 1, height: 1)

    static func regions(lines: [OCRTextLine], detectedText: [CGRect], imageSize: CGSize) -> [CGRect] {
        var candidates = lines.filter {
            $0.confidence < 0.85 || !$0.alternatives.isEmpty ||
            ($0.box.height * imageSize.height < 28 && $0.text.count >= 3)
        }.map(\.box)
        // Geometry offers evidence for a missed row, including an otherwise empty
        // OCR result. Do not create text from gaps without visible text evidence.
        candidates += detectedText.filter { box in
            box.width * imageSize.width > box.height * imageSize.height * 1.4 &&
            !lines.contains { coveredFraction(box, by: $0.box) >= 0.45 }
        }
        let sorted = candidates.filter(valid).sorted { $0.midY > $1.midY }
        var regions: [CGRect] = []
        for box in sorted {
            let padded = box.insetBy(dx: -max(0.012, box.height * 0.6),
                                    dy: -max(0.012, box.height * 0.7)).intersection(page)
            guard !padded.isNull, padded.width > 0, padded.height > 0 else { continue }
            // Interleaved columns need to merge with their own earlier region,
            // rather than only the most recently appended region from another column.
            if let index = regions.indices.last(where: {
                regions[$0].insetBy(dx: -0.01, dy: -0.015).intersects(padded) &&
                regions[$0].union(padded).height <= 0.26
            }) {
                regions[index] = regions[index].union(padded)
            } else { regions.append(padded) }
        }
        // Keep a bounded amount of work and give the least certain regions first
        // priority. The capture/storage queue never waits for these OCR passes.
        return Array(regions.sorted { first, second in
            let a = priority(first, lines: lines), b = priority(second, lines: lines)
            return a == b ? first.midY > second.midY : a > b
        }.prefix(maximumRegions))
    }

    static func map(_ lines: [OCRTextLine], from region: CGRect) -> [OCRTextLine] {
        lines.map {
            OCRTextLine(text: $0.text,
                        box: CGRect(x: region.minX + $0.box.minX * region.width,
                                    y: region.minY + $0.box.minY * region.height,
                                    width: $0.box.width * region.width, height: $0.box.height * region.height),
                        confidence: $0.confidence, alternatives: $0.alternatives)
        }
    }

    static func recoverMissing(primary: [OCRTextLine], refined: [OCRTextLine],
                               detectedText: [CGRect]) -> [OCRTextLine] {
        var result = primary
        for candidate in refined.sorted(by: { $0.confidence > $1.confidence }) {
            guard candidate.confidence >= 0.85, candidate.text.filter({ !$0.isWhitespace }).count >= 2,
                  valid(candidate.box),
                  detectedText.contains(where: { coveredFraction(candidate.box, by: $0.insetBy(dx: -0.008, dy: -0.008)) >= 0.45 }),
                  !result.contains(where: { sameRowRegion(candidate.box, $0.box) }) else { continue }
            // Recovered text remains marked for review; missing text is not proof
            // that the regional result is error-free.
            result.append(OCRTextLine(text: candidate.text, box: candidate.box, confidence: 0.74,
                                      alternatives: candidate.alternatives))
        }
        return result
    }

    static func sameRowRegion(_ a: CGRect, _ b: CGRect) -> Bool {
        let vertical = max(0, min(a.maxY, b.maxY) - max(a.minY, b.minY))
        let horizontal = max(0, min(a.maxX, b.maxX) - max(a.minX, b.minX))
        return vertical >= min(a.height, b.height) * 0.45 &&
            horizontal >= min(a.width, b.width) * 0.25
    }

    private static func priority(_ region: CGRect, lines: [OCRTextLine]) -> Double {
        let matched = lines.filter { region.intersects($0.box) }
        return matched.isEmpty ? 2 : 1 - Double(matched.map(\.confidence).min() ?? 1)
    }

    private static func coveredFraction(_ a: CGRect, by b: CGRect) -> CGFloat {
        let overlap = a.intersection(b)
        guard !overlap.isNull, a.width > 0, a.height > 0 else { return 0 }
        return overlap.width * overlap.height / (a.width * a.height)
    }

    private static func valid(_ box: CGRect) -> Bool {
        box.minX.isFinite && box.minY.isFinite && box.width.isFinite && box.height.isFinite &&
            box.width > 0.006 && box.height > 0.003 && box.width <= 1 && box.height < 0.3
    }
}
