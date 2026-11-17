import CoreText
import ImageIO
import UIKit

/// Immutable export input. OCR coordinates are normalized to the saved scan;
/// edited/legacy text deliberately has no fabricated association with old boxes.
struct PageTextLayout: Sendable {
    let sourceSize: CGSize
    let lines: [OCRTextLine]
    let editedOrLegacyText: String?
}

enum LayoutTextExporter {
    enum TextRole: Equatable { case body, heading, title, note }

    /// A single page establishes a small set of sizes before any line is drawn.
    /// Fonts retain their native proportions; only the text position is transformed.
    struct TypesetLine {
        let text: String
        let font: UIFont
        let tracking: CGFloat
        let baseline: CGPoint
        let availableBounds: CGRect
        let role: TextRole

        var attributedText: NSAttributedString {
            NSAttributedString(string: text, attributes: [
                .font: font, .foregroundColor: UIColor.black, .kern: tracking
            ])
        }
    }

    static func snapshot(_ document: ScanDocument, pagesURL: URL) -> [PageTextLayout] {
        let repeated = MarginalTextDetector.repeatedTexts(in: document.pages.compactMap(\.analysis))
        return document.pages.map { page in
            let sourceSize = imageSize(at: pagesURL.appendingPathComponent(page.imageFileName))
            if (!page.isTextManuallyEdited || page.layoutTextEdited == true), let analysis = page.analysis {
                return PageTextLayout(
                    sourceSize: analysis.imageSize ?? sourceSize,
                    lines: OCRParagraphFormatter.layoutLines(
                        analysis.lines, repeatedMarginalTexts: repeated, watermark: document.watermarkText
                    ),
                    editedOrLegacyText: nil
                )
            }
            var text = page.recognizedText ?? ""
            if let watermark = document.watermarkText, !watermark.isEmpty {
                text = text.replacingOccurrences(of: watermark, with: "", options: [.literal, .caseInsensitive])
            }
            return PageTextLayout(sourceSize: sourceSize, lines: [], editedOrLegacyText: text)
        }
    }

    /// Plain text preserves visual rows, indentation and relative blank lines.
    /// Form-feed is the standard text page separator; no invented page labels are added.
    static func plainText(_ pages: [PageTextLayout]) -> String {
        pages.map { page in
            if let edited = page.editedOrLegacyText { return edited }
            return textRows(page.lines)
        }.joined(separator: "\n\u{000C}\n")
    }

    static func renderPDF(_ pages: [PageTextLayout], paper: PDFPaper, to destination: URL) throws {
        let paperSize = paper == .a4 ? CGSize(width: 595.28, height: 841.89) : CGSize(width: 419.53, height: 595.28)
        let bounds = CGRect(origin: .zero, size: paperSize)
        let renderer = UIGraphicsPDFRenderer(bounds: bounds)
        var failed = false
        do {
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try renderer.writePDF(to: destination) { context in
                for page in pages {
                    context.beginPage()
                    let cg = context.cgContext
                    cg.saveGState()
                    cg.translateBy(x: 0, y: bounds.height)
                    cg.scaleBy(x: 1, y: -1)
                    cg.textMatrix = .identity
                    if let edited = page.editedOrLegacyText {
                        if !drawEditedText(edited, in: bounds.insetBy(dx: 36, dy: 36), context: cg) {
                            failed = true
                        }
                    } else {
                        for line in typographyPlan(for: page, in: bounds) {
                            cg.textMatrix = .identity
                            cg.textPosition = line.baseline
                            CTLineDraw(CTLineCreateWithAttributedString(line.attributedText as CFAttributedString), cg)
                        }
                    }
                    cg.restoreGState()
                }
            }
            if failed { throw ScanLibraryError.pdfLayoutFailed }
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    static func typographyPlan(for page: PageTextLayout, in bounds: CGRect) -> [TypesetLine] {
        let rows = orderedRows(page.lines)
        let lines = rows.flatMap { $0 }
        guard !lines.isEmpty else { return [] }
        let content = fitted(page.sourceSize, into: bounds)
        let bodyHeight = dominantHeight(lines)
        let bodyLines = lines.filter { $0.box.height >= bodyHeight * 0.76 && $0.box.height <= bodyHeight * 1.27 }
        let referenceFont = UIFont.systemFont(ofSize: 12, weight: .regular)
        let heightSizes = bodyLines.map { line -> CGFloat in
            let ink = lineBounds(line.text, font: referenceFont)
            return line.box.height * content.height * 12 / max(1, ink.height)
        }
        let widthSizes = bodyLines.map { line -> CGFloat in
            let width = lineWidth(line.text, font: referenceFont)
            return line.box.width * content.width * 12 / max(1, width)
        }.sorted()
        var bodySize = min(48, max(2, median(heightSizes)))
        // The lower quartile prevents a few noisy height boxes from making most
        // lines too wide. Short lines remain short, rather than being justified.
        if !widthSizes.isEmpty { bodySize = min(bodySize, widthSizes[widthSizes.count / 4] * 1.04) }
        let centers = rows.map { median($0.map(\.box.midY)) }
        let pitches = zip(centers, centers.dropFirst()).map { $0.0 - $0.1 }
            .filter { $0 > bodyHeight * 1.05 && $0 < bodyHeight * 2.8 }
        if !pitches.isEmpty {
            bodySize = min(bodySize, median(pitches) * content.height * 0.92 / referenceFont.lineHeight * 12)
        }
        bodySize = max(0.5, bodySize)

        let largeLines = lines.filter { $0.box.height >= bodyHeight * 1.34 }
        let permitHeadings = largeLines.count <= max(3, lines.count / 4)
        func role(of line: OCRTextLine) -> TextRole {
            let ratio = line.box.height / bodyHeight
            if permitHeadings && ratio >= 1.72 { return .title }
            if permitHeadings && ratio >= 1.34 { return .heading }
            if ratio < 0.73 { return .note }
            return .body
        }
        func size(for role: TextRole) -> CGFloat {
            switch role {
            case .body: bodySize
            case .heading: bodySize * 1.30
            case .title: bodySize * 1.65
            case .note: bodySize * 0.82
            }
        }

        var output = [TypesetLine]()
        for row in rows {
            let rowCenter = median(row.map(\.box.midY))
            for source in row {
                let textRole = role(of: source)
                let sourceBox = normalizedBox(source.box)
                var box = CGRect(x: content.minX + sourceBox.minX * content.width,
                                 y: content.minY + sourceBox.minY * content.height,
                                 width: sourceBox.width * content.width,
                                 height: sourceBox.height * content.height)
                if textRole == .body {
                    // Share the column's right edge, so a slightly tighter OCR box
                    // does not create a different font size in every body line.
                    let peers = bodyLines.filter { abs($0.box.minX - source.box.minX) <= 0.045 }
                        .map(\.box.maxX).sorted()
                    if !peers.isEmpty {
                        let right = min(1, max(sourceBox.maxX, peers[min(peers.count - 1, peers.count * 3 / 4)]))
                        box.size.width = max(box.width, content.minX + right * content.width - box.minX)
                    }
                }
                // A neighbour on this row is a hard boundary, including headings
                // and table cells. Never let a longer correction cover that column.
                if let next = row.filter({ $0.box.minX > source.box.minX + 0.005 })
                    .map(\.box.minX).min() {
                    let right = content.minX + next * content.width - max(1, bodySize * 0.18)
                    box.size.width = max(0.5, min(box.width, right - box.minX))
                }
                var font = UIFont.systemFont(ofSize: size(for: textRole), weight: .regular)
                var tracking: CGFloat = 0
                let naturalWidth = lineWidth(source.text, font: font)
                if naturalWidth > box.width {
                    let intervals = max(1, source.text.count - 1)
                    // At most 2.5% of an em; glyph shapes themselves never change.
                    tracking = max(-font.pointSize * 0.025,
                                   (box.width - naturalWidth) / CGFloat(intervals))
                    let tightened = lineWidth(source.text, font: font, tracking: tracking)
                    if tightened > box.width {
                        let factor = box.width / tightened
                        font = UIFont.systemFont(ofSize: font.pointSize * factor, weight: .regular)
                        tracking *= factor
                    }
                }
                let width = lineWidth(source.text, font: font, tracking: tracking)
                // A centered source heading stays centered after removing width
                // stretching. Other text preserves its left edge and indentation.
                let centered = (textRole == .heading || textRole == .title) && abs(sourceBox.midX - 0.5) < 0.035
                let x = centered ? box.midX - width / 2 : box.minX
                var baseline = content.minY + min(1, max(0, rowCenter)) * content.height
                    - (font.ascender + font.descender) / 2
                // Keep the full font metrics on the sheet at its top/bottom edges.
                baseline = min(content.maxY - font.ascender, max(content.minY - font.descender, baseline))
                output.append(TypesetLine(text: source.text, font: font, tracking: tracking,
                                          baseline: CGPoint(x: x, y: baseline), availableBounds: box,
                                          role: textRole))
            }
        }
        return output
    }

    private static func dominantHeight(_ lines: [OCRTextLine]) -> CGFloat {
        // A dense cluster of similarly sized lines wins over isolated large titles.
        // Cap text-length weight so a single long heading cannot define body type.
        let best = lines.max { first, second in
            func score(_ candidate: OCRTextLine) -> Int {
                lines.filter { $0.box.height >= candidate.box.height * 0.82 &&
                    $0.box.height <= candidate.box.height * 1.22 }
                    .reduce(0) { $0 + min(30, max(4, $1.text.count)) }
            }
            let a = score(first), b = score(second)
            return a == b ? first.box.height > second.box.height : a < b
        }!
        return max(0.0001, median(lines.filter { $0.box.height >= best.box.height * 0.82 &&
            $0.box.height <= best.box.height * 1.22 }.map(\.box.height)))
    }

    private static func normalizedBox(_ box: CGRect) -> CGRect {
        let width = min(1, box.width), height = min(1, box.height)
        return CGRect(x: min(max(0, box.minX), 1 - width),
                      y: min(max(0, box.minY), 1 - height), width: width, height: height)
    }

    private static func lineWidth(_ text: String, font: UIFont, tracking: CGFloat = 0) -> CGFloat {
        let attributed = NSAttributedString(string: text, attributes: [.font: font, .kern: tracking])
        return CGFloat(CTLineGetTypographicBounds(
            CTLineCreateWithAttributedString(attributed as CFAttributedString), nil, nil, nil
        ))
    }

    private static func lineBounds(_ text: String, font: UIFont) -> CGRect {
        let attributed = NSAttributedString(string: text, attributes: [.font: font])
        return CTLineGetBoundsWithOptions(CTLineCreateWithAttributedString(attributed as CFAttributedString),
                                         .useGlyphPathBounds)
    }

    /// Manual edits have no reliable source geometry. Keep their explicit line breaks,
    /// fit all text within that scan's page, and never substitute stale OCR text.
    private static func drawEditedText(_ text: String, in bounds: CGRect, context: CGContext) -> Bool {
        guard !text.isEmpty else { return true }
        var fontSize: CGFloat = 14
        for _ in 0..<80 {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byWordWrapping
            let attributed = NSAttributedString(string: text, attributes: [
                .font: UIFont.systemFont(ofSize: fontSize, weight: .regular),
                .foregroundColor: UIColor.black, .paragraphStyle: paragraph
            ])
            let framesetter = CTFramesetterCreateWithAttributedString(attributed as CFAttributedString)
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0),
                                                CGPath(rect: bounds, transform: nil), nil)
            if CTFrameGetVisibleStringRange(frame).length >= attributed.length {
                CTFrameDraw(frame, context)
                return true
            }
            fontSize *= 0.88
        }
        return false
    }

    private static func textRows(_ lines: [OCRTextLine]) -> String {
        let rows = orderedRows(lines)
        guard !rows.isEmpty else { return "" }
        let all = rows.flatMap { $0 }
        let left = all.map(\.box.minX).min() ?? 0
        let widths = all.compactMap { line -> CGFloat? in
            let count = displayWidth(line.text)
            return count > 0 ? line.box.width / CGFloat(count) : nil
        }
        let unitWidth = max(0.002, median(widths))
        let heights = all.map(\.box.height)
        let typicalHeight = median(heights)
        let centers = rows.map { row in median(row.map(\.box.midY)) }
        let pitches = zip(centers, centers.dropFirst()).map { pair in pair.0 - pair.1 }
            .filter { $0 >= typicalHeight * 0.65 && $0 <= typicalHeight * 2.3 }
        let pitch = pitches.isEmpty ? typicalHeight * 1.45 : median(pitches)
        var output = [String]()
        for (index, row) in rows.enumerated() {
            if index > 0, pitch > 0 {
                let emptyLines = min(60, max(0, Int(((centers[index - 1] - centers[index]) / pitch).rounded()) - 1))
                output.append(contentsOf: repeatElement("", count: emptyLines))
            }
            var text = ""
            var currentColumn = 0
            for fragment in row {
                let column = max(0, Int(((fragment.box.minX - left) / unitWidth).rounded()))
                // Adjacent OCR fragments can split one Chinese word. Only use the
                // measured gap; inserting a mandatory separator corrupts that text.
                let spaces = max(0, column - currentColumn)
                text += String(repeating: " ", count: spaces) + fragment.text
                currentColumn += spaces + displayWidth(fragment.text)
            }
            output.append(text)
        }
        return output.joined(separator: "\n")
    }

    private static func orderedRows(_ lines: [OCRTextLine]) -> [[OCRTextLine]] {
        let valid = lines.filter {
            !$0.text.isEmpty && $0.box.width > 0 && $0.box.height > 0 &&
            $0.box.origin.x.isFinite && $0.box.origin.y.isFinite &&
            $0.box.width.isFinite && $0.box.height.isFinite
        }.sorted {
            if $0.box.midY == $1.box.midY { return $0.box.minX < $1.box.minX }
            return $0.box.midY > $1.box.midY
        }
        var rows = [[OCRTextLine]]()
        for line in valid {
            if let index = rows.indices.last {
                let row = rows[index]
                let center = median(row.map(\.box.midY))
                let smallestHeight = min(row.map(\.box.height).min() ?? line.box.height, line.box.height)
                let tolerance = max(0.006, smallestHeight * 0.82)
                if abs(center - line.box.midY) < tolerance {
                    rows[index].append(line)
                    continue
                }
            }
            rows.append([line])
        }
        return rows.map { $0.sorted { $0.box.minX < $1.box.minX } }
    }

    private static func displayWidth(_ text: String) -> Int {
        text.reduce(0) { total, character in
            total + (character.unicodeScalars.contains {
                (0x2E80...0xA4CF).contains($0.value) || (0xAC00...0xD7FF).contains($0.value) ||
                (0xF900...0xFAFF).contains($0.value) || (0xFE10...0xFE6F).contains($0.value) ||
                (0xFF01...0xFF60).contains($0.value) || $0.value >= 0x1F000
            } ? 2 : 1)
        }
    }

    private static func median(_ values: [CGFloat]) -> CGFloat {
        let sorted = values.sorted()
        return sorted.isEmpty ? 0 : sorted[sorted.count / 2]
    }

    private static func fitted(_ source: CGSize, into bounds: CGRect) -> CGRect {
        guard source.width > 0, source.height > 0,
              source.width.isFinite, source.height.isFinite else { return bounds }
        let scale = min(bounds.width / source.width, bounds.height / source.height)
        let size = CGSize(width: source.width * scale, height: source.height * scale)
        return CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                      width: size.width, height: size.height)
    }

    private static func imageSize(at url: URL) -> CGSize {
        if FileManager.default.fileExists(atPath: url.path),
           let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
           let height = properties[kCGImagePropertyPixelHeight] as? NSNumber,
           width.doubleValue > 0, height.doubleValue > 0 {
            return CGSize(width: width.doubleValue, height: height.doubleValue)
        }
        return CGSize(width: 595.28, height: 841.89)
    }
}
