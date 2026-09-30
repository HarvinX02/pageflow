import Foundation
import ImageIO
import PDFKit
import UIKit

struct ImportSummary: Sendable {
    var importedPages: Int = 0
    var failedItems: [String] = []
}

/// Synchronous background work: each callback must finish saving its page before the next
/// bitmap is rendered. Only local files are read; no uploaded or network OCR service is used.
enum ImportProcessing {
    private enum ImportError: LocalizedError {
        case localFilesOnly, notAFile, unsupportedImage, invalidPDF, lockedPDF, emptyPDF, invalidPage

        var errorDescription: String? {
            switch self {
            case .localFilesOnly: return "请选择本地照片或 PDF 文件。"
            case .notAFile: return "所选项目不是可读取的文件。"
            case .unsupportedImage: return "照片无法解码，文件可能损坏或格式不支持。"
            case .invalidPDF: return "PDF 无法打开，文件可能损坏。"
            case .lockedPDF: return "PDF 已加密，请先解除密码保护再导入。"
            case .emptyPDF: return "PDF 没有可导入的页面。"
            case .invalidPage: return "PDF 页面尺寸无效或无法渲染。"
            }
        }
    }

    static func process(
        urls: [URL],
        onImage: (UIImage, String) throws -> Void,
        progress: (Double, String) -> Void
    ) throws -> ImportSummary {
        var summary = ImportSummary()
        guard !urls.isEmpty else { return summary }
        progress(0, "正在准备导入")
        for (fileIndex, url) in urls.enumerated() {
            do {
                try withLocalCopy(of: url) { localURL in
                    let name = url.lastPathComponent
                    let isPDF = url.pathExtension.lowercased() == "pdf" || hasPDFHeader(localURL)
                    if isPDF {
                        guard let document = PDFDocument(url: localURL) else { throw ImportError.invalidPDF }
                        guard !document.isLocked else { throw ImportError.lockedPDF }
                        let count = document.pageCount
                        guard count > 0 else { throw ImportError.emptyPDF }
                        for index in 0..<count {
                            try autoreleasepool {
                                guard let page = document.page(at: index) else { throw ImportError.invalidPage }
                                let image = try render(page)
                                try onImage(image, "\(name) · 第 \(index + 1) 页")
                                summary.importedPages += 1
                            }
                            let fraction = (Double(fileIndex) + Double(index + 1) / Double(count)) / Double(urls.count)
                            progress(fraction, "正在导入 \(name)：\(index + 1)/\(count) 页")
                        }
                    } else {
                        try autoreleasepool {
                            let image = try decodeImage(localURL)
                            try onImage(image, name)
                            summary.importedPages += 1
                        }
                        progress(Double(fileIndex + 1) / Double(urls.count), "已导入 \(name)")
                    }
                }
            } catch {
                // A failed page stops only this input; pages already saved remain imported.
                summary.failedItems.append("\(url.lastPathComponent)：\(error.localizedDescription)")
                progress(Double(fileIndex + 1) / Double(urls.count), "未完成 \(url.lastPathComponent)，继续其他文件")
            }
        }
        progress(1, "已导入 \(summary.importedPages) 页")
        return summary
    }

    private static func withLocalCopy(of url: URL, body: (URL) throws -> Void) throws {
        guard url.isFileURL else { throw ImportError.localFilesOnly }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PageFlow-import-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let copy = directory.appendingPathComponent("input").appendingPathExtension(url.pathExtension)
        var coordinationError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges,
                                       error: &coordinationError) { coordinatedURL in
            do {
                guard try coordinatedURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
                else { throw ImportError.notAFile }
                try FileManager.default.copyItem(at: coordinatedURL, to: copy)
            } catch { copyError = error }
        }
        if let coordinationError { throw coordinationError }
        if let copyError { throw copyError }
        // The access scope stays active throughout decode/render/callback, even though the
        // coordinated snapshot already protects us against an external file being changed.
        try body(copy)
    }

    private static func hasPDFHeader(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: 5)) == Data("%PDF-".utf8)
    }

    private static func decodeImage(_ url: URL) throws -> UIImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL,
            [kCGImageSourceShouldCache: false] as CFDictionary), CGImageSourceGetCount(source) > 0,
              let bitmap = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 3000,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { throw ImportError.unsupportedImage }
        return UIImage(cgImage: bitmap, scale: 1, orientation: .up)
    }

    private static func render(_ page: PDFPage) throws -> UIImage {
        guard let reference = page.pageRef else { throw ImportError.invalidPage }
        let box = reference.getBoxRect(.cropBox).standardized
        guard box.width.isFinite, box.height.isFinite, box.width > 0, box.height > 0 else {
            throw ImportError.invalidPage
        }
        let quarterTurn = abs(reference.rotationAngle) % 180 == 90
        let width = quarterTurn ? box.height : box.width
        let height = quarterTurn ? box.width : box.height
        let scale = min(3000 / max(width, height), sqrt(12_000_000 / (width * height)))
        guard scale.isFinite, scale > 0 else { throw ImportError.invalidPage }
        let size = CGSize(width: max(1, floor(width * scale)), height: max(1, floor(height * scale)))
        guard size.width.isFinite, size.height.isFinite else { throw ImportError.invalidPage }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let destination = CGRect(origin: .zero, size: size)
            UIColor.white.setFill()
            renderer.fill(destination)
            let context = renderer.cgContext
            context.translateBy(x: 0, y: size.height)
            context.scaleBy(x: 1, y: -1)
            context.concatenate(reference.getDrawingTransform(.cropBox, rect: destination,
                                                              rotate: 0, preserveAspectRatio: true))
            context.drawPDFPage(reference)
        }
    }
}
