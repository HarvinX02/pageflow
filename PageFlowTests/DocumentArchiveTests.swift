import UIKit
import XCTest
@testable import PageFlow

final class DocumentArchiveTests: XCTestCase {
    private struct Index: Codable {
        let documents: [ScanDocument]
        let activeDocumentID: UUID?
        let recycledItems: [RecycledScanItem]
    }

    private func fixture() throws -> (URL, ScanDocument, Data) {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("PageFlow-archive-test-\(UUID().uuidString)")
        let pages = base.appendingPathComponent("PageFlow/Pages")
        try FileManager.default.createDirectory(at: pages, withIntermediateDirectories: true)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 800), format: format).image { context in
            UIColor.white.setFill(); context.fill(CGRect(x: 0, y: 0, width: 600, height: 800))
            UIColor.blue.setFill(); context.fill(CGRect(x: 10, y: 10, width: 100, height: 100))
        }
        let data = try XCTUnwrap(image.jpegData(compressionQuality: 0.9))
        let source = "source-fixture.jpg"
        try data.write(to: pages.appendingPathComponent(source))
        let scans = (0..<3).map { index in
            ScanPage(id: UUID(), capturedAt: Date(timeIntervalSince1970: Double(index)),
                     imageFileName: "page-\(index).jpg", recognizedText: "  校对第\(index)页\n",
                     isTextManuallyEdited: true, sourceImageFileName: source,
                     cropCorners: PagePoint.fullPage)
        }
        for scan in scans { try data.write(to: pages.appendingPathComponent(scan.imageFileName)) }
        let document = ScanDocument(id: UUID(), title: "备份样本", createdAt: Date(timeIntervalSince1970: 42),
                                    pages: scans, watermarkText: "水印", pageOrder: scans.map(\.id), tags: ["学习", "书籍"])
        try JSONEncoder().encode(Index(documents: [document], activeDocumentID: document.id, recycledItems: []))
            .write(to: base.appendingPathComponent("PageFlow/library.json"), options: .atomic)
        return (base, document, data)
    }

    func testStreamingArchiveSharesSourceAndVerifiesAllChunks() throws {
        let (base, document, _) = try fixture()
        defer { try? FileManager.default.removeItem(at: base) }
        let directory = base.appendingPathComponent("PageFlow/Pages")
        let large = Data((0..<700000).map { UInt8($0 % 251) })
        try large.write(to: directory.appendingPathComponent("source-fixture.jpg"))
        let archive = base.appendingPathComponent("book.pageflowbackup")
        try DocumentArchive.write(document: document, recycledItems: [], pagesURL: directory, to: archive)
        let package = try DocumentArchive.read(from: archive, into: base.appendingPathComponent("unpacked"))
        XCTAssertEqual(package.manifest.document, document)
        XCTAssertEqual(package.manifest.assets.filter { $0.name == "source-fixture.jpg" }.count, 1)
        XCTAssertEqual(try Data(contentsOf: package.directory.appendingPathComponent("source-fixture.jpg")), large)
    }

    func testDamagedChunkCannotBeRestoredAndCleansStaging() throws {
        let (base, document, _) = try fixture()
        defer { try? FileManager.default.removeItem(at: base) }
        let archive = base.appendingPathComponent("damaged.pageflowbackup")
        try DocumentArchive.write(document: document, recycledItems: [], pagesURL: base.appendingPathComponent("PageFlow/Pages"), to: archive)
        var lines = try String(contentsOf: archive, encoding: .utf8).components(separatedBy: "\n")
        var chunk = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(lines[1].utf8)) as? [String: Any])
        let encoded = try XCTUnwrap(chunk["data"] as? String)
        var bytes = try XCTUnwrap(Data(base64Encoded: encoded)); bytes[0] ^= 1
        chunk["data"] = bytes.base64EncodedString()
        lines[1] = String(decoding: try JSONSerialization.data(withJSONObject: chunk), as: UTF8.self)
        try lines.joined(separator: "\n").write(to: archive, atomically: true, encoding: .utf8)
        let staging = base.appendingPathComponent("invalid-staging")
        XCTAssertThrowsError(try DocumentArchive.read(from: archive, into: staging))
        XCTAssertFalse(FileManager.default.fileExists(atPath: staging.path))
    }

    func testArchiveRejectsTraversalDuplicateNamesAndExtremeOCRCoordinates() throws {
        let (base, document, _) = try fixture()
        defer { try? FileManager.default.removeItem(at: base) }
        let original = base.appendingPathComponent("original.pageflowbackup")
        try DocumentArchive.write(document: document, recycledItems: [], pagesURL: base.appendingPathComponent("PageFlow/Pages"), to: original)
        let lines = try String(contentsOf: original, encoding: .utf8).components(separatedBy: "\n")
        let header = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(lines[0].utf8)) as? [String: Any])
        for mode in ["traversal", "duplicate", "ocr"] {
            var changed = header
            var assets = try XCTUnwrap(changed["assets"] as? [[String: Any]])
            if mode == "traversal" { assets[0]["name"] = "../outside.jpg" }
            if mode == "duplicate" { assets.append(assets[0]) }
            changed["assets"] = assets
            if mode == "ocr" {
                var hostile = document
                hostile.pages[0].analysis = OCRPageAnalysis(
                    lines: [OCRTextLine(text: "不合法坐标", box: CGRect(x: 1e100, y: 0, width: 0.4, height: 0.03))],
                    text: "不合法坐标", rawText: "不合法坐标")
                changed["document"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(hostile))
            }
            var output = lines
            output[0] = String(decoding: try JSONSerialization.data(withJSONObject: changed), as: UTF8.self)
            let url = base.appendingPathComponent("\(mode).pageflowbackup")
            try output.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
            XCTAssertThrowsError(try DocumentArchive.read(from: url, into: base.appendingPathComponent("stage-\(mode)")))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: base.appendingPathComponent("outside.jpg").path))
    }

    @MainActor
    func testBackupRestoresAsNewTaskWithTagsSharedSourceAndRecycledOrder() async throws {
        let (base, document, _) = try fixture()
        defer { try? FileManager.default.removeItem(at: base) }
        let library = ScanLibrary(baseURL: base)
        try library.removePage(document.pages[1].id)
        let backup = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
            library.enqueueDocumentBackup(documentID: document.id) { continuation.resume(with: $0) }
        }
        defer { try? FileManager.default.removeItem(at: backup) }
        let restoredID = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UUID, Error>) in
            library.enqueueRestoreBackup(from: backup) { continuation.resume(with: $0) }
        }
        XCTAssertNotEqual(restoredID, document.id)
        let restored = try XCTUnwrap(library.documents.first { $0.id == restoredID })
        XCTAssertEqual(restored.tags, document.tags)
        XCTAssertEqual(restored.pages.count, 2)
        XCTAssertEqual(Set(restored.pages.compactMap(\.sourceImageFileName)).count, 1)
        XCTAssertNotEqual(restored.pages.first?.sourceImageFileName, document.pages.first?.sourceImageFileName)
        let recycled = try XCTUnwrap(library.recycledItems.first { $0.documentID == restoredID })
        try library.restoreItems([recycled.id])
        XCTAssertEqual(library.activePages.map(\.recognizedText), document.pages.map(\.recognizedText))
        XCTAssertEqual(library.documents.first { $0.id == document.id }?.pages.count, 2)
        XCTAssertEqual(ScanLibrary(baseURL: base).activePages.map(\.recognizedText), document.pages.map(\.recognizedText))
    }

    @MainActor
    func testCroppingMakesRecoverableSnapshotAndKeepsManualText() async throws {
        let (base, document, sourceData) = try fixture()
        defer { try? FileManager.default.removeItem(at: base) }
        let library = ScanLibrary(baseURL: base)
        let corners = [PagePoint(x: 0, y: 0), PagePoint(x: 0.5, y: 0),
                       PagePoint(x: 0.5, y: 1), PagePoint(x: 0, y: 1)]
        let newID = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UUID, Error>) in
            library.enqueueCrop(pageID: document.pages[0].id, corners: corners) { continuation.resume(with: $0) }
        }
        XCTAssertEqual(library.activePages.count, 3)
        XCTAssertEqual(library.activePages[0].id, newID)
        XCTAssertEqual(library.activePages[0].recognizedText, document.pages[0].recognizedText)
        XCTAssertTrue(library.activePages[0].isTextManuallyEdited)
        XCTAssertEqual(library.activePages[0].cropCorners, corners)
        XCTAssertEqual(library.recycledItems.first?.page.id, document.pages[0].id)
        XCTAssertEqual(library.recycledItems.first?.reason, .replaced)
        let cropped = try XCTUnwrap(library.image(for: library.activePages[0])?.cgImage)
        XCTAssertLessThan(cropped.width, cropped.height)
        XCTAssertEqual(try Data(contentsOf: base.appendingPathComponent("PageFlow/Pages/source-fixture.jpg")), sourceData)
    }

    @MainActor
    func testPermanentDeletionKeepsSharedSourceUntilLastReferenceIsRemoved() async throws {
        let (base, document, _) = try fixture()
        defer { try? FileManager.default.removeItem(at: base) }
        let library = ScanLibrary(baseURL: base)
        let source = base.appendingPathComponent("PageFlow/Pages/source-fixture.jpg")
        try library.removePage(document.pages[0].id)
        try library.permanentlyDeleteItems(Set(library.recycledItems.map(\.id)))
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        try library.removePages(Set(library.activePages.map(\.id)))
        try library.permanentlyDeleteItems(Set(library.recycledItems.map(\.id)))
        for _ in 0..<100 {
            if !FileManager.default.fileExists(atPath: source.path) { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
    }

    @MainActor
    func testLineCorrectionPreservesBoxesRawOCRAndManualWhitespace() throws {
        let (base, original, _) = try fixture()
        defer { try? FileManager.default.removeItem(at: base) }
        var document = original
        let box = CGRect(x: 0.1, y: 0.8, width: 0.7, height: 0.03)
        document.pages[0].analysis = OCRPageAnalysis(lines: [OCRTextLine(text: "错误", box: box, confidence: 0.4)],
                                                    text: "错误", rawText: "错误", imageSize: CGSize(width: 600, height: 800))
        try JSONEncoder().encode(Index(documents: [document], activeDocumentID: document.id, recycledItems: []))
            .write(to: base.appendingPathComponent("PageFlow/library.json"), options: .atomic)
        let library = ScanLibrary(baseURL: base)
        try library.updateOCRLine(pageID: document.pages[0].id, index: 0, text: "正确")
        let page = library.activePages[0]
        XCTAssertEqual(page.analysis?.lines[0].box, box)
        XCTAssertEqual(page.analysis?.lines[0].confidence, 1)
        XCTAssertEqual(page.analysis?.rawText, "错误")
        XCTAssertEqual(page.analysis?.imageSize, CGSize(width: 600, height: 800))
        XCTAssertTrue(page.layoutTextEdited == true)
        library.updateRecognizedText("  缩进\n\n", for: page.id)
        XCTAssertEqual(library.activePages[0].recognizedText, "  缩进\n\n")
        XCTAssertFalse(library.activePages[0].layoutTextEdited == true)
    }
}
