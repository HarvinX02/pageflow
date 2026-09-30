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
                        let content = fitted(page.sourceSize, into: bounds)
                        // Drawing order also determines the PDF's selectable-text order.
                        for line in orderedRows(page.lines).flatMap({ $0 }) {
                            // Deskewing may move an edge line slightly outside 0...1.
                            // Shift it minimally back onto the page instead of clipping text.
                            let width = min(1, line.box.width)
                            let height = min(1, line.box.height)
                            let x = min(max(0, line.box.minX), 1 - width)
                            let y = min(max(0, line.box.minY), 1 - height)
                            let box = CGRect(x: content.minX + x * content.width,
                                             y: content.minY + y * content.height,
                                             width: width * content.width,
                                             height: height * content.height)
                            drawLine(line.text, in: box, context: cg)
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

    private static func drawLine(_ text: String, in box: CGRect, context: CGContext) {
        guard !text.isEmpty, box.width > 0, box.height > 0,
              box.minX.isFinite, box.minY.isFinite, box.width.isFinite, box.height.isFinite else { return }
        let attributed = NSAttributedString(string: text, attributes: [
            .font: UIFont.systemFont(ofSize: 12), .foregroundColor: UIColor.black
        ])
        let line = CTLineCreateWithAttributedString(attributed as CFAttributedString)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
        guard width > 0, ascent + descent > 0 else { return }
        let verticalScale = box.height / (ascent + descent)
        context.saveGState()
        context.translateBy(x: box.minX, y: box.minY + descent * verticalScale)
        context.scaleBy(x: box.width / width, y: verticalScale)
        context.textPosition = .zero
        CTLineDraw(line, context)
        context.restoreGState()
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
                .font: UIFont.monospacedSystemFont(ofSize: fontSize, weight: .regular),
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
            if let index = rows.indices.last, let anchor = rows[index].first,
               abs(anchor.box.midY - line.box.midY) < min(anchor.box.height, line.box.height) * 0.48 {
                rows[index].append(line)
            } else { rows.append([line]) }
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
