import PDFKit
import SwiftUI
import UIKit
import XCTest
@testable import PageFlow

final class FileScanningTests: XCTestCase {
    @MainActor
    func testFullScreenImageFitsZoomsAndRefitsAfterRotation() {
        let view = FileZoomScrollView()
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 480)
        view.display(sample())
        view.layoutIfNeeded()
        let fit = view.minimumZoomScale
        XCTAssertEqual(view.zoomScale, fit, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(view.maximumZoomScale, fit * 8)
        view.setZoomScale(fit * 3, animated: false)
        view.layoutIfNeeded()
        XCTAssertEqual(view.zoomScale, fit * 3, accuracy: 0.001)
        XCTAssertGreaterThan(view.contentSize.width, view.bounds.width)
        view.frame = CGRect(x: 0, y: 0, width: 640, height: 320)
        view.setNeedsLayout()
        view.layoutIfNeeded()
        XCTAssertEqual(view.zoomScale, view.minimumZoomScale, accuracy: 0.001)
        XCTAssertEqual(view.minimumZoomScale, 0.5, accuracy: 0.001)
    }

    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("PageFlow-file-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func sample() -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: 480, height: 640), format: format).image { context in
            UIColor(white: 0.85, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 480, height: 640))
            UIColor.red.setStroke()
            context.cgContext.setLineWidth(8)
            context.cgContext.strokeEllipse(in: CGRect(x: 365, y: 490, width: 78, height: 78))
            ("合同文件\nDocument scan" as NSString).draw(at: CGPoint(x: 70, y: 90),
                withAttributes: [.font: UIFont.systemFont(ofSize: 26), .foregroundColor: UIColor.black])
        }
    }

    func testLegacyDocumentsRemainInTextRecognitionAndWorkflowRoundTrips() throws {
        let legacy: [String: Any] = ["id": UUID().uuidString, "title": "已有任务", "createdAt": 0, "pages": []]
        let document = try JSONDecoder().decode(ScanDocument.self, from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertEqual(document.workflow, .textRecognition)
        XCTAssertFalse(document.isFavorite)
        var file = document
        file.workflow = .documentScan
        file.isFavorite = true
        XCTAssertTrue(try JSONDecoder().decode(ScanDocument.self, from: JSONEncoder().encode(file)).isFavorite)
        XCTAssertEqual(try JSONDecoder().decode(ScanDocument.self, from: JSONEncoder().encode(file)).workflow, .documentScan)
    }

    func testPaddedRegionEnclosesSkewedPaperAndClampsAtCameraEdges() throws {
        let paper = [CGPoint(x: 0.1, y: 0.90), CGPoint(x: 0.84, y: 0.96),
                     CGPoint(x: 0.97, y: 0.12), CGPoint(x: 0.02, y: 0.05)]
        let padded = try XCTUnwrap(ScannerCropGeometry.paddedDocumentRegion(paper))
        for point in paper {
            XCTAssertLessThanOrEqual(padded[0].x, point.x)
            XCTAssertGreaterThanOrEqual(padded[1].x, point.x)
            XCTAssertGreaterThanOrEqual(padded[0].y, point.y)
            XCTAssertLessThanOrEqual(padded[2].y, point.y)
        }
        XCTAssertTrue(padded.allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) })
        XCTAssertEqual(ScannerCropGeometry.paddedDocumentRegion([
            CGPoint(x: 0, y: 1), CGPoint(x: 1, y: 1), CGPoint(x: 1, y: 0), .zero
        ]), [CGPoint(x: 0, y: 1), CGPoint(x: 1, y: 1), CGPoint(x: 1, y: 0), .zero])
        XCTAssertNil(ScannerCropGeometry.paddedDocumentRegion([.zero]))
    }

    @MainActor
    func testWorkflowSwitchResumesSeparateTasks() throws {
        let base = try directory()
        defer { try? FileManager.default.removeItem(at: base) }
        let library = ScanLibrary(baseURL: base)
        let textID = library.activeDocumentID
        library.openWorkflow(.documentScan)
        let fileID = library.activeDocumentID
        XCTAssertNotEqual(fileID, textID)
        library.openWorkflow(.textRecognition)
        XCTAssertEqual(library.activeDocumentID, textID)
        library.openWorkflow(.documentScan)
        XCTAssertEqual(library.activeDocumentID, fileID)
        XCTAssertEqual(library.documents.count, 2)
    }

    @MainActor
    func testFileCaptureAndManualCropKeepOriginalAndRegenerateEnhancedWithoutOCR() async throws {
        let base = try directory()
        defer { try? FileManager.default.removeItem(at: base) }
        let library = ScanLibrary(baseURL: base)
        library.openWorkflow(.documentScan)
        let original = sample()
        let data = try XCTUnwrap(original.jpegData(compressionQuality: 0.98))
        let initial = [PagePoint(x: 0.05, y: 0.05), PagePoint(x: 0.95, y: 0.05),
                       PagePoint(x: 0.95, y: 0.95), PagePoint(x: 0.05, y: 0.95)]
        let payload = ScanCapturePayload(originalData: data, originalImage: original, croppedImage: original,
                                         greenCorners: initial, splitSpread: true)
        let count: Int = try await withCheckedThrowingContinuation { continuation in
            library.enqueueCapture(payload) { continuation.resume(with: $0) }
        }
        XCTAssertEqual(count, 1, "File scans must not split or run further automatic trimming")
        let first = try XCTUnwrap(library.activePages.first)
        XCTAssertEqual(first.cropCorners, initial)
        XCTAssertEqual(first.imageFilter, .enhanced)
        XCTAssertFalse(first.autoReviewPending)
        XCTAssertEqual(library.pendingOCRCount, 0)
        XCTAssertEqual(library.pendingCloudOCRCount, 0)
        let source = try XCTUnwrap(library.previewURLs(for: first).source)
        XCTAssertEqual(try Data(contentsOf: source), data)
        let cropped = [PagePoint(x: 0.25, y: 0.20), PagePoint(x: 0.75, y: 0.20),
                       PagePoint(x: 0.75, y: 0.80), PagePoint(x: 0.25, y: 0.80)]
        let newID: UUID = try await withCheckedThrowingContinuation { continuation in
            library.enqueueCrop(pageID: first.id, corners: cropped) { continuation.resume(with: $0) }
        }
        let edited = try XCTUnwrap(library.activePages.first)
        XCTAssertEqual(edited.id, newID)
        XCTAssertEqual(edited.cropCorners, cropped)
        XCTAssertEqual(edited.sourceImageFileName, first.sourceImageFileName)
        XCTAssertEqual(edited.imageFilter, .enhanced)
        XCTAssertEqual(library.pendingOCRCount, 0)
        XCTAssertEqual(try Data(contentsOf: source), data)
        let enhanced = try XCTUnwrap(library.image(for: edited))
        let expected = try ImageEditProcessing.render(sourceURL: source, corners: cropped, quarterTurns: 0, filter: .enhanced)
        XCTAssertEqual(enhanced.size.width, expected.size.width, accuracy: 1)
        XCTAssertEqual(enhanced.size.height, expected.size.height, accuracy: 1)
        XCTAssertLessThan(enhanced.size.width, original.size.width * 0.6)
        XCTAssertEqual(library.recycledItems.first?.page.id, first.id)
        XCTAssertEqual(library.recycledItems.first?.documentWorkflow, .documentScan)
        let pdf: URL = try await withCheckedThrowingContinuation { continuation in
            library.enqueuePDFExport(paper: .a4, content: .originalImage) { continuation.resume(with: $0) }
        }
        XCTAssertEqual(try XCTUnwrap(PDFDocument(url: pdf)).pageCount, 1)
        let word: URL = try await withCheckedThrowingContinuation { continuation in
            library.enqueueImageWordExport { continuation.resume(with: $0) }
        }
        let entries = try storedEntries(Data(contentsOf: word))
        XCTAssertEqual(entries["word/media/page1.jpg"], try Data(contentsOf: library.previewURLs(for: edited).image))
        let attachment = XCTAttachment(data: try Data(contentsOf: word),
                                      uniformTypeIdentifier: "org.openxmlformats.wordprocessingml.document")
        attachment.name = "PageFlow-Cropped-Scan.docx"
        attachment.lifetime = .keepAlways
        add(attachment)
        let restarted = ScanLibrary(baseURL: base)
        XCTAssertEqual(restarted.activeDocument?.workflow, .documentScan)
        XCTAssertEqual(restarted.activePages.first?.cropCorners, cropped)
        XCTAssertEqual(restarted.pendingOCRCount, 0)
        try restarted.requestReplacement(pageID: edited.id)
        restarted.openWorkflow(.textRecognition)
        XCTAssertNil(restarted.replacementTargetPageID, "Switching workflows must never replace a page from the other workflow")
    }

    @MainActor
    func testHomeStartsFreshAndFileImportCanExportOnePageWithoutEditingTheDocument() async throws {
        let base = try directory()
        defer { try? FileManager.default.removeItem(at: base) }
        let library = ScanLibrary(baseURL: base)
        let url = base.appendingPathComponent("example.jpg")
        try XCTUnwrap(sample().jpegData(compressionQuality: 0.95)).write(to: url)
        let imported: ImportSummary = try await withCheckedThrowingContinuation { continuation in
            library.enqueueImport(urls: [url, url], workflow: .documentScan) { continuation.resume(with: $0) }
        }
        XCTAssertEqual(imported.importedPages, 2)
        let document = try XCTUnwrap(library.activeDocument)
        XCTAssertTrue(document.pages.allSatisfy { $0.imageFilter == .enhanced && $0.recognizedText == nil })
        XCTAssertEqual(library.pendingOCRCount, 0)
        let selected = try library.exportSnapshot(range: 2...2, name: "单页")
        XCTAssertEqual(selected.title, "单页")
        XCTAssertEqual(selected.pages.map(\.id), [try XCTUnwrap(document.pages.last).id])
        XCTAssertThrowsError(try library.exportSnapshot(range: 0...1, name: nil))
        XCTAssertThrowsError(try library.exportSnapshot(range: 1...3, name: nil))
        XCTAssertEqual(library.activeDocument, document)
        library.toggleFavorite(document.id)
        XCTAssertTrue(library.startNewScan(.documentScan))
        let draft = library.activeDocumentID
        XCTAssertNotEqual(draft, document.id)
        XCTAssertTrue(library.startNewScan(.documentScan))
        XCTAssertEqual(library.activeDocumentID, draft)
        XCTAssertEqual(library.documents.first { $0.id == document.id }?.isFavorite, true)
    }

    func testWordPackageHasTwoImagesRelationshipsAndValidXML() throws {
        let base = try directory()
        defer { try? FileManager.default.removeItem(at: base) }
        let image = try XCTUnwrap(sample().jpegData(compressionQuality: 0.95))
        try image.write(to: base.appendingPathComponent("scan.jpg"))
        let pages = (0..<2).map { _ in
            ScanPage(id: UUID(), capturedAt: Date(), imageFileName: "scan.jpg", recognizedText: nil)
        }
        let document = ScanDocument(id: UUID(), title: "扫描", createdAt: Date(), pages: pages,
                                    watermarkText: nil, workflow: .documentScan)
        let url = base.appendingPathComponent("scan.docx")
        try ImageWordExporter.write(document, pagesURL: base, to: url)
        let entries = try storedEntries(Data(contentsOf: url))
        XCTAssertEqual(entries.count, 6)
        XCTAssertEqual(entries["word/media/page1.jpg"], image)
        XCTAssertEqual(entries["word/media/page2.jpg"], image)
        for (name, data) in entries where name.hasSuffix("xml") || name.hasSuffix("rels") {
            XCTAssertTrue(XMLParser(data: data).parse(), name)
        }
        let body = String(decoding: try XCTUnwrap(entries["word/document.xml"]), as: UTF8.self)
        XCTAssertTrue(body.contains("r:embed=\"rId1\""))
        XCTAssertTrue(body.contains("r:embed=\"rId2\""))
        XCTAssertEqual(body.components(separatedBy: "<w:pageBreakBefore/>").count - 1, 1)
        let attachment = XCTAttachment(data: try Data(contentsOf: url),
                                      uniformTypeIdentifier: "org.openxmlformats.wordprocessingml.document")
        attachment.name = "PageFlow-Two-Page-Scan.docx"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testHomeScreenReviewSnapshot() async throws {
        // Capture the app's actual scene. A detached UIWindow can produce an all-black image.
        let window = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first(where: { $0.isKeyWindow }))
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(250))
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        XCTAssertGreaterThan(try XCTUnwrap(PageQualityReading.measure(image)).detailScore, 1,
                             "The startup screen must render visible content")
        let attachment = XCTAttachment(image: image)
        attachment.name = "PageFlow-Start-Screen.png"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func storedEntries(_ data: Data) throws -> [String: Data] {
        let bytes = [UInt8](data)
        func number(_ offset: Int, _ count: Int) -> Int {
            (0..<count).reduce(0) { $0 | Int(bytes[offset + $1]) << ($1 * 8) }
        }
        var offset = 0
        var entries: [String: Data] = [:]
        while offset + 30 <= bytes.count && number(offset, 4) == 0x04034b50 {
            XCTAssertEqual(number(offset + 8, 2), 0)
            let size = number(offset + 18, 4), nameLength = number(offset + 26, 2)
            let extraLength = number(offset + 28, 2)
            let contentStart = offset + 30 + nameLength + extraLength
            guard contentStart + size <= bytes.count else { throw ScanLibraryError.invalidImage }
            let name = String(decoding: bytes[(offset + 30)..<(offset + 30 + nameLength)], as: UTF8.self)
            entries[name] = Data(bytes[contentStart..<(contentStart + size)])
            offset = contentStart + size
        }
        XCTAssertGreaterThanOrEqual(bytes.count - offset, 22)
        XCTAssertEqual(number(offset, 4), 0x02014b50)
        return entries
    }
}
