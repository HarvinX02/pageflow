import UIKit
import XCTest
@testable import PageFlow

final class RecycleBinTests: XCTestCase {
    private struct Index: Codable {
        let documents: [ScanDocument]
        let activeDocumentID: UUID?
        var recycledItems: [RecycledScanItem] = []
    }

    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("PageFlow-recycle-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: url.appendingPathComponent("PageFlow/Pages"), withIntermediateDirectories: true
        )
        return url
    }

    private func pages(_ count: Int) -> [ScanPage] {
        (0..<count).map {
            ScanPage(id: UUID(), capturedAt: Date(timeIntervalSince1970: Double($0)),
                     imageFileName: "page-\($0).jpg", recognizedText: "正文第\($0)页")
        }
    }

    private func write(_ document: ScanDocument, at base: URL,
                       recycled: [RecycledScanItem] = []) throws {
        let root = base.appendingPathComponent("PageFlow")
        try JSONEncoder().encode(Index(documents: [document], activeDocumentID: document.id,
                                       recycledItems: recycled))
            .write(to: root.appendingPathComponent("library.json"), options: .atomic)
        for page in document.pages + recycled.map(\.page) {
            try Data([1, 2, 3]).write(to: root.appendingPathComponent("Pages/\(page.imageFileName)"))
            let name = (page.imageFileName as NSString).deletingPathExtension
            try Data([4, 5, 6]).write(to: root.appendingPathComponent("Pages/\(name)-thumb.jpg"))
        }
    }

    @MainActor
    func testLegacyIndexLoadsWithoutLosingTextAndAddsEmptyRecycleBin() throws {
        let base = try directory()
        defer { try? FileManager.default.removeItem(at: base) }
        let id = UUID()
        let pageID = UUID()
        let oldIndex: [String: Any] = [
            "documents": [["id": id.uuidString, "title": "旧资料", "createdAt": 0,
                           "pages": [["id": pageID.uuidString, "capturedAt": 0,
                                      "imageFileName": "old.jpg", "recognizedText": "保留旧版文字"]]]],
            "activeDocumentID": id.uuidString
        ]
        try JSONSerialization.data(withJSONObject: oldIndex)
            .write(to: base.appendingPathComponent("PageFlow/library.json"))
        let library = ScanLibrary(baseURL: base)
        XCTAssertTrue(library.recycledItems.isEmpty)
        XCTAssertEqual(library.activePages.first?.recognizedText, "保留旧版文字")
        XCTAssertNil(library.activePages.first?.analysis)
        XCTAssertEqual(library.activeDocumentID, id)
        XCTAssertFalse(library.activePages[0].isTextManuallyEdited)
    }

    @MainActor
    func testPartialRestoreAcrossRestartPreservesOriginalOrderingAndFiles() throws {
        let base = try directory()
        defer { try? FileManager.default.removeItem(at: base) }
        let original = pages(4)
        let document = ScanDocument(id: UUID(), title: "四页文档", createdAt: Date(),
                                    pages: original, watermarkText: "样本")
        try write(document, at: base)
        let first = ScanLibrary(baseURL: base)
        try first.removePages([original[1].id, original[3].id])
        XCTAssertEqual(first.activePages.map(\.id), [original[0].id, original[2].id])
        let restarted = ScanLibrary(baseURL: base)
        let fourth = try XCTUnwrap(restarted.recycledItems.first { $0.page.id == original[3].id })
        try restarted.restoreItems([fourth.id])
        let second = try XCTUnwrap(restarted.recycledItems.first { $0.page.id == original[1].id })
        try restarted.restoreItems([second.id])
        XCTAssertEqual(restarted.activePages.map(\.id), original.map(\.id))
        XCTAssertTrue(restarted.recycledItems.isEmpty)
        for page in original {
            XCTAssertTrue(FileManager.default.fileExists(
                atPath: base.appendingPathComponent("PageFlow/Pages/\(page.imageFileName)").path
            ))
        }
        XCTAssertEqual(ScanLibrary(baseURL: base).activePages.map(\.id), original.map(\.id))
    }

    @MainActor
    func testDeletedDocumentRestoresIdentityTitleCreationDateAndSettings() throws {
        let base = try directory()
        defer { try? FileManager.default.removeItem(at: base) }
        let original = pages(3)
        let document = ScanDocument(id: UUID(), title: "需要恢复的书", createdAt: Date(timeIntervalSince1970: 42),
                                    pages: original, watermarkText: "试读水印")
        try write(document, at: base)
        let library = ScanLibrary(baseURL: base)
        try library.removeDocument(document.id)
        XCTAssertEqual(library.documents.count, 1)
        XCTAssertTrue(library.activePages.isEmpty)
        XCTAssertEqual(library.recycledItems.count, 3)
        XCTAssertTrue(library.recycledItems.allSatisfy { $0.reason == .documentDeleted })
        let restart = ScanLibrary(baseURL: base)
        try restart.restoreItems(Set(restart.recycledItems.map(\.id)))
        let restored = try XCTUnwrap(restart.activeDocument)
        XCTAssertEqual(restored.id, document.id)
        XCTAssertEqual(restored.title, document.title)
        XCTAssertEqual(restored.createdAt, document.createdAt)
        XCTAssertEqual(restored.watermarkText, document.watermarkText)
        XCTAssertEqual(restored.pages.map(\.id), original.map(\.id))
    }

    @MainActor
    func testRestoringSuspectedDuplicatePersistsReviewExemption() throws {
        let base = try directory()
        defer { try? FileManager.default.removeItem(at: base) }
        let original = pages(2)
        let document = ScanDocument(id: UUID(), title: "重复页恢复", createdAt: Date(),
                                    pages: [original[0]], watermarkText: nil,
                                    pageOrder: original.map(\.id))
        var duplicate = original[1]
        duplicate.autoReviewPending = true
        let item = RecycledScanItem(id: UUID(), page: duplicate,
                                   documentID: document.id, documentTitle: document.title,
                                   originalIndex: 1, deletedAt: Date(), reason: .duplicate,
                                   documentCreatedAt: document.createdAt, watermarkText: nil,
                                   documentPageOrder: original.map(\.id))
        try write(document, at: base, recycled: [item])
        let library = ScanLibrary(baseURL: base)
        try library.restoreItems([item.id])
        let restarted = ScanLibrary(baseURL: base)
        XCTAssertEqual(restarted.activePages.map(\.id), original.map(\.id))
        XCTAssertFalse(restarted.activePages[1].autoReviewPending)
        XCTAssertTrue(restarted.recycledItems.isEmpty)
    }

    @MainActor
    func testStaleSelectionDoesNotPartiallyRestoreOrPermanentlyDelete() throws {
        let base = try directory()
        defer { try? FileManager.default.removeItem(at: base) }
        let original = pages(2)
        let document = ScanDocument(id: UUID(), title: "原子选择", createdAt: Date(),
                                    pages: original, watermarkText: nil)
        try write(document, at: base)
        let library = ScanLibrary(baseURL: base)
        try library.removePages(Set(original.map(\.id)))
        let ids = Set([try XCTUnwrap(library.recycledItems.first?.id), UUID()])
        XCTAssertThrowsError(try library.restoreItems(ids))
        XCTAssertThrowsError(try library.permanentlyDeleteItems(ids))
        XCTAssertEqual(library.recycledItems.count, 2)
        XCTAssertTrue(library.activePages.isEmpty)
    }

    @MainActor
    func testPermanentDeletionRemovesOnlyExplicitlySelectedFiles() async throws {
        let base = try directory()
        defer { try? FileManager.default.removeItem(at: base) }
        let original = pages(2)
        let document = ScanDocument(id: UUID(), title: "永久删除", createdAt: Date(),
                                    pages: original, watermarkText: nil)
        try write(document, at: base)
        let library = ScanLibrary(baseURL: base)
        try library.removePages(Set(original.map(\.id)))
        let item = try XCTUnwrap(library.recycledItems.first { $0.page.id == original[0].id })
        try library.permanentlyDeleteItems([item.id])
        let removed = base.appendingPathComponent("PageFlow/Pages/\(original[0].imageFileName)")
        for _ in 0..<100 {
            if !FileManager.default.fileExists(atPath: removed.path) { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: removed.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: base.appendingPathComponent("PageFlow/Pages/page-0-thumb.jpg").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: base.appendingPathComponent("PageFlow/Pages/page-1.jpg").path))
        XCTAssertEqual(library.recycledItems.map(\.page.id), [original[1].id])
        XCTAssertThrowsError(try library.restoreItems([item.id]))
        XCTAssertEqual(ScanLibrary(baseURL: base).recycledItems.count, 1)
    }

    @MainActor
    func testBulkReprocessingPreservesManualEditsAndOriginalOCR() throws {
        let base = try directory()
        defer { try? FileManager.default.removeItem(at: base) }
        var page = pages(1)[0]
        page.analysis = OCRPageAnalysis(lines: [], text: "初始识别", rawText: "初始原始识别")
        let document = ScanDocument(id: UUID(), title: "人工校对", createdAt: Date(),
                                    pages: [page], watermarkText: nil)
        try write(document, at: base)
        let library = ScanLibrary(baseURL: base)
        library.updateRecognizedText("人工修正内容", for: page.id)
        library.reprocessActiveDocumentOCR()
        XCTAssertEqual(library.activePages[0].recognizedText, "人工修正内容")
        XCTAssertTrue(library.activePages[0].isTextManuallyEdited)
        XCTAssertEqual(library.activePages[0].analysis?.rawText, "初始原始识别")
        XCTAssertEqual(library.runningOCRCount, 0)
        XCTAssertEqual(ScanLibrary(baseURL: base).activePages[0].recognizedText, "人工修正内容")
    }

    @MainActor
    func testPreparedCaptureManifestRecoversAfterInterruptedIndexWrite() throws {
        struct Recovery: Encodable { let document: ScanDocument; let pages: [ScanPage] }
        let base = try directory()
        defer { try? FileManager.default.removeItem(at: base) }
        let original = pages(2)
        let document = ScanDocument(id: UUID(), title: "中断写入", createdAt: Date(),
                                    pages: [original[0]], watermarkText: "水印")
        try write(document, at: base)
        try Data([1]).write(to: base.appendingPathComponent("PageFlow/Pages/\(original[1].imageFileName)"))
        let manifest = base.appendingPathComponent("PageFlow/pending-capture-test.json")
        try JSONEncoder().encode(Recovery(document: document, pages: [original[1]]))
            .write(to: manifest, options: .atomic)
        let library = ScanLibrary(baseURL: base)
        XCTAssertEqual(library.activePages.map(\.id), original.map(\.id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: manifest.path))
        XCTAssertEqual(ScanLibrary(baseURL: base).activePages.map(\.id), original.map(\.id))
    }

    @MainActor
    func testFailedIndexCommitRollsBackDeletionAndRetainsPhoto() throws {
        let base = try directory()
        defer { try? FileManager.default.removeItem(at: base) }
        let original = pages(1)
        let document = ScanDocument(id: UUID(), title: "写入失败", createdAt: Date(),
                                    pages: original, watermarkText: nil)
        try write(document, at: base)
        let library = ScanLibrary(baseURL: base)
        let index = base.appendingPathComponent("PageFlow/library.json")
        try FileManager.default.moveItem(at: index, to: base.appendingPathComponent("saved-index.json"))
        try FileManager.default.createDirectory(at: index, withIntermediateDirectories: false)
        XCTAssertThrowsError(try library.removePages([original[0].id]))
        XCTAssertEqual(library.activePages.map(\.id), original.map(\.id))
        XCTAssertTrue(library.recycledItems.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: base.appendingPathComponent("PageFlow/Pages/\(original[0].imageFileName)").path
        ))
    }

    @MainActor
    func testImageExportsAreIndependentCopiesAndLongImagesHaveBoundedSize() async throws {
        let base = try directory()
        defer { try? FileManager.default.removeItem(at: base) }
        let original = pages(8)
        let document = ScanDocument(id: UUID(), title: "图片输出", createdAt: Date(),
                                    pages: original, watermarkText: nil)
        try write(document, at: base)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 900), format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 600, height: 900))
            UIColor.systemGreen.setFill()
            context.fill(CGRect(x: 50, y: 50, width: 500, height: 800))
        }
        let data = try XCTUnwrap(image.jpegData(compressionQuality: 0.9))
        for page in original {
            try data.write(to: base.appendingPathComponent("PageFlow/Pages/\(page.imageFileName)"))
        }
        let library = ScanLibrary(baseURL: base)
        let copies = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[URL], Error>) in
            library.enqueuePageImagesExport { continuation.resume(with: $0) }
        }
        XCTAssertEqual(copies.count, original.count)
        for url in copies {
            XCTAssertFalse(url.path.hasPrefix(base.path))
            XCTAssertEqual(try Data(contentsOf: url), data)
            try FileManager.default.removeItem(at: url)
        }
        let segments = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[URL], Error>) in
            library.enqueueStitchedImageExport { continuation.resume(with: $0) }
        }
        defer { for url in segments { try? FileManager.default.removeItem(at: url) } }
        XCTAssertEqual(segments.count, 2)
        for url in segments {
            let bitmap = try XCTUnwrap(UIImage(contentsOfFile: url.path)?.cgImage)
            XCTAssertEqual(bitmap.width, 1242)
            XCTAssertLessThanOrEqual(bitmap.height, 14000)
        }
        for page in original {
            XCTAssertTrue(FileManager.default.fileExists(
                atPath: base.appendingPathComponent("PageFlow/Pages/\(page.imageFileName)").path
            ))
        }
    }
}
