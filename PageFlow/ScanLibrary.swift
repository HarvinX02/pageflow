import CoreText
import SwiftUI
import UIKit
import Vision

struct ScanPage: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let capturedAt: Date
    let imageFileName: String
    var recognizedText: String?
}

struct ScanDocument: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var title: String
    let createdAt: Date
    var pages: [ScanPage]
    var watermarkText: String?
}

enum PDFPaper: String, CaseIterable, Identifiable, Sendable {
    case a4 = "A4"
    case a5 = "A5"

    var id: String { rawValue }

    fileprivate var size: CGSize {
        switch self {
        case .a4: CGSize(width: 595.28, height: 841.89)
        case .a5: CGSize(width: 419.53, height: 595.28)
        }
    }
}

enum PDFContent: Equatable, Sendable {
    case text
    case originalImage
}

enum ScanLibraryError: LocalizedError {
    case noActiveDocument
    case emptyDocument
    case invalidImage
    case missingImage
    case invalidPageOrder
    case invalidPageSelection
    case ocrInProgress
    case ocrFailed
    case emptyRecognizedText
    case pdfLayoutFailed
    case libraryUnavailable
    case documentUnavailable
    case captureInProgress
    case queueFull

    var errorDescription: String? {
        switch self {
        case .noActiveDocument: "请先新建扫描文档。"
        case .emptyDocument: "当前文档还没有扫描页。"
        case .invalidImage: "无法保存这张扫描图像。"
        case .missingImage: "扫描原图不存在，无法导出 PDF。"
        case .invalidPageOrder: "无法调整扫描页顺序。"
        case .invalidPageSelection: "所选扫描页已变化，请重新选择。"
        case .ocrInProgress: "文字识别尚未完成，请稍后再导出。"
        case .ocrFailed: "有页面未能完成文字识别，请重新扫描该页。"
        case .emptyRecognizedText: "没有识别到可导出的文字，请检查扫描页。"
        case .pdfLayoutFailed: "文字 PDF 排版失败，请重试。"
        case .libraryUnavailable: "扫描资料库无法安全写入，请先处理资料库错误。"
        case .documentUnavailable: "扫描任务已不存在，无法保存这一页。"
        case .captureInProgress: "扫描页仍在保存，请稍后再导出。"
        case .queueFull: "扫描处理稍慢，请等已扫描页面保存后继续翻页。"
        }
    }
}

@MainActor
final class ScanLibrary: ObservableObject {
    @Published private(set) var documents: [ScanDocument]
    @Published private(set) var activeDocumentID: UUID?
    @Published private(set) var lastError: String?
    @Published private(set) var pendingCaptureCount = 0
    @Published private(set) var ocrRevision = 0

    var activeDocument: ScanDocument? {
        documents.first { $0.id == activeDocumentID }
    }

    var activePages: [ScanPage] { activeDocument?.pages ?? [] }

    var pendingOCRCount: Int {
        activePages.filter { $0.recognizedText == nil }.count
    }

    var failedOCRCount: Int {
        let activePageIDs = Set(activePages.map(\.id))
        return failedOCRPageIDs.intersection(activePageIDs).count
    }

    private let rootURL: URL
    private let pagesURL: URL
    private let indexURL: URL
    private let ocrQueue = OperationQueue()
    private let storageQueue = OperationQueue()
    private let exportQueue = OperationQueue()
    private let persistenceLocked: Bool
    private var failedOCRPageIDs = Set<UUID>()

    init(baseURL: URL? = nil) {
        let baseURL = baseURL ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        rootURL = baseURL.appendingPathComponent("PageFlow", isDirectory: true)
        pagesURL = rootURL.appendingPathComponent("Pages", isDirectory: true)
        indexURL = rootURL.appendingPathComponent("library.json")

        var storedDocuments: [ScanDocument] = []
        var storedActiveID: UUID?
        var startupError: String?
        var locked = false

        do {
            try FileManager.default.createDirectory(at: pagesURL, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: indexURL.path) {
                do {
                    let data = try Data(contentsOf: indexURL)
                    let index = try JSONDecoder().decode(LibraryIndex.self, from: data)
                    storedDocuments = index.documents
                    storedActiveID = index.activeDocumentID
                } catch {
                    let backup = rootURL.appendingPathComponent(
                        "library-corrupt-\(UUID().uuidString).json"
                    )
                    do {
                        // A same-directory rename preserves the unreadable index before a fresh one is created.
                        try FileManager.default.moveItem(at: indexURL, to: backup)
                        startupError = "原扫描目录无法读取，已备份为 \(backup.lastPathComponent)。"
                    } catch {
                        locked = true
                        startupError = "原扫描目录无法读取且无法备份，已停止写入以保护原文件。"
                    }
                }
            }
        } catch {
            locked = true
            startupError = "无法读取扫描资料库：\(error.localizedDescription)"
        }

        documents = storedDocuments
        let validActiveID = storedActiveID.flatMap { id in
            storedDocuments.contains(where: { $0.id == id }) ? id : nil
        }
        activeDocumentID = validActiveID ?? storedDocuments.first?.id
        lastError = startupError
        persistenceLocked = locked

        ocrQueue.qualityOfService = .utility
        ocrQueue.maxConcurrentOperationCount = 1
        storageQueue.qualityOfService = .userInitiated
        storageQueue.maxConcurrentOperationCount = 1
        exportQueue.qualityOfService = .utility
        exportQueue.maxConcurrentOperationCount = 1

        if documents.isEmpty && !locked {
            createDocument()
        }
        for page in documents.flatMap(\.pages) where page.recognizedText == nil {
            scheduleOCR(for: page)
        }
    }

    @discardableResult
    func createDocument() -> UUID {
        let id = UUID()
        guard !persistenceLocked else { return id }
        let document = newDocument(id: id)
        documents.insert(document, at: 0)
        activeDocumentID = id
        queueIndexSave()
        return id
    }

    func selectDocument(_ id: UUID) {
        guard documents.contains(where: { $0.id == id }) else { return }
        activeDocumentID = id
        queueIndexSave()
    }

    func removeDocument(_ id: UUID) throws {
        guard !persistenceLocked else { throw ScanLibraryError.libraryUnavailable }
        guard let index = documents.firstIndex(where: { $0.id == id })
        else { throw ScanLibraryError.documentUnavailable }
        guard id != activeDocumentID || pendingCaptureCount == 0
        else { throw ScanLibraryError.captureInProgress }

        let removed = documents.remove(at: index)
        let removedPageIDs = Set(removed.pages.map(\.id))
        failedOCRPageIDs.subtract(removedPageIDs)
        let files = removed.pages.flatMap { [imageURL(for: $0), thumbnailURL(for: $0)] }

        if activeDocumentID == id {
            activeDocumentID = documents.first?.id
        }
        if documents.isEmpty {
            let document = newDocument()
            documents = [document]
            activeDocumentID = document.id
        }
        queueIndexSave(removingAfterWrite: files)
    }

    func renameActiveDocument(_ title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = activeIndex else { return }
        documents[index].title = trimmed
        queueIndexSave()
    }

    func enqueueCapture(
        _ image: UIImage,
        splitSpread: Bool,
        completion: @escaping (Result<Int, Error>) -> Void
    ) {
        guard !persistenceLocked else {
            completion(.failure(ScanLibraryError.libraryUnavailable))
            return
        }
        guard let documentID = activeDocumentID,
              documents.contains(where: { $0.id == documentID })
        else {
            completion(.failure(ScanLibraryError.noActiveDocument))
            return
        }
        guard pendingCaptureCount < 4 else {
            lastError = ScanLibraryError.queueFull.localizedDescription
            completion(.failure(ScanLibraryError.queueFull))
            return
        }
        pendingCaptureCount += 1

        let pagesURL = pagesURL
        let indexURL = indexURL
        storageQueue.addOperation { [weak self] in
            let capture: PreparedCapture
            do {
                capture = try CaptureStorage.prepare(image, splitSpread: splitSpread, in: pagesURL)
            } catch {
                DispatchQueue.main.sync {
                    MainActor.assumeIsolated {
                        if let self {
                            self.completeCapture(.failure(error), completion: completion)
                        } else {
                            completion(.failure(error))
                        }
                    }
                }
                return
            }

            do {
                let data = try DispatchQueue.main.sync {
                    try MainActor.assumeIsolated {
                        guard let self else { throw ScanLibraryError.libraryUnavailable }
                        return try self.encodedIndex(adding: capture.pages, to: documentID)
                    }
                }
                try data.write(to: indexURL, options: .atomic)
            } catch {
                CaptureStorage.removeFiles(capture.fileURLs)
                DispatchQueue.main.sync {
                    MainActor.assumeIsolated {
                        if let self {
                            self.completeCapture(.failure(error), completion: completion)
                        } else {
                            completion(.failure(error))
                        }
                    }
                }
                return
            }

            DispatchQueue.main.sync {
                MainActor.assumeIsolated {
                    if let self,
                       let documentIndex = self.documents.firstIndex(where: { $0.id == documentID }) {
                        self.documents[documentIndex].pages.append(contentsOf: capture.pages)
                        for page in capture.pages { self.scheduleOCR(for: page) }
                        self.completeCapture(.success(capture.pages.count), completion: completion)
                    } else {
                        if let self {
                            self.completeCapture(
                                .failure(ScanLibraryError.documentUnavailable),
                                completion: completion
                            )
                        } else {
                            completion(.failure(ScanLibraryError.documentUnavailable))
                        }
                    }
                }
            }
        }
    }

    func removePage(_ pageID: UUID) throws {
        try removePages([pageID])
    }

    func removePages(_ pageIDs: Set<UUID>) throws {
        guard !persistenceLocked else { throw ScanLibraryError.libraryUnavailable }
        guard let documentIndex = activeIndex else { throw ScanLibraryError.noActiveDocument }
        guard !pageIDs.isEmpty else { return }

        let pages = documents[documentIndex].pages
        let removed = pages.filter { pageIDs.contains($0.id) }
        guard removed.count == pageIDs.count else { throw ScanLibraryError.invalidPageSelection }

        documents[documentIndex].pages.removeAll { pageIDs.contains($0.id) }
        failedOCRPageIDs.subtract(pageIDs)
        let files = removed.flatMap { [imageURL(for: $0), thumbnailURL(for: $0)] }
        queueIndexSave(removingAfterWrite: files)
    }

    func updateRecognizedText(_ text: String, for pageID: UUID) {
        guard !persistenceLocked,
              let documentIndex = activeIndex,
              let pageIndex = documents[documentIndex].pages.firstIndex(where: { $0.id == pageID }),
              documents[documentIndex].pages[pageIndex].recognizedText != nil
        else { return }
        documents[documentIndex].pages[pageIndex].recognizedText =
            text.trimmingCharacters(in: .whitespacesAndNewlines)
        failedOCRPageIDs.remove(pageID)
        queueIndexSave()
    }

    func retryOCR(for pageID: UUID) {
        guard !persistenceLocked,
              let documentIndex = activeIndex,
              let pageIndex = documents[documentIndex].pages.firstIndex(where: { $0.id == pageID })
        else { return }
        documents[documentIndex].pages[pageIndex].recognizedText = nil
        failedOCRPageIDs.remove(pageID)
        queueIndexSave()
        scheduleOCR(for: documents[documentIndex].pages[pageIndex])
    }

    func removeWatermarkText(_ phrase: String) {
        let watermark = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !persistenceLocked, !watermark.isEmpty, let documentIndex = activeIndex else { return }
        documents[documentIndex].watermarkText = watermark
        for pageIndex in documents[documentIndex].pages.indices {
            guard let text = documents[documentIndex].pages[pageIndex].recognizedText else { continue }
            documents[documentIndex].pages[pageIndex].recognizedText =
                Self.cleanedText(text, removing: watermark)
        }
        queueIndexSave()
    }

    func clearWatermarkText() {
        guard !persistenceLocked, let documentIndex = activeIndex else { return }
        documents[documentIndex].watermarkText = nil
        queueIndexSave()
    }

    func movePages(fromOffsets offsets: IndexSet, toOffset destination: Int) throws {
        guard let documentIndex = activeIndex else { throw ScanLibraryError.noActiveDocument }
        var pages = documents[documentIndex].pages
        guard !offsets.isEmpty,
              offsets.allSatisfy({ pages.indices.contains($0) }),
              (0...pages.count).contains(destination)
        else { throw ScanLibraryError.invalidPageOrder }

        let moving = offsets.map { pages[$0] }
        for offset in offsets.reversed() { pages.remove(at: offset) }
        let insertionIndex = destination - offsets.filter { $0 < destination }.count
        pages.insert(contentsOf: moving, at: insertionIndex)
        documents[documentIndex].pages = pages
        queueIndexSave()
    }

    func image(for page: ScanPage) -> UIImage? {
        UIImage(contentsOfFile: imageURL(for: page).path)
    }

    func thumbnail(for page: ScanPage) -> UIImage? {
        UIImage(contentsOfFile: thumbnailURL(for: page).path)
    }

    func exportPDF(paper: PDFPaper = .a4, content: PDFContent = .text) throws -> URL {
        guard pendingCaptureCount == 0 else { throw ScanLibraryError.captureInProgress }
        guard let document = activeDocument else { throw ScanLibraryError.noActiveDocument }
        guard !document.pages.isEmpty else { throw ScanLibraryError.emptyDocument }
        let destination = exportFileURL(for: document, extension: "pdf")
        switch content {
        case .text:
            try PDFExporter.renderText(try textForExport(in: document), paper: paper, to: destination)
        case .originalImage:
            try PDFExporter.renderImages(document, paper: paper, pagesURL: pagesURL, to: destination)
        }
        return destination
    }

    func enqueuePDFExport(
        paper: PDFPaper,
        content: PDFContent = .text,
        completion: @escaping (Result<URL, Error>) -> Void
    ) {
        guard pendingCaptureCount == 0 else {
            completion(.failure(ScanLibraryError.captureInProgress))
            return
        }
        guard let document = activeDocument else {
            completion(.failure(ScanLibraryError.noActiveDocument))
            return
        }
        guard !document.pages.isEmpty else {
            completion(.failure(ScanLibraryError.emptyDocument))
            return
        }

        let recognizedText: String
        if content == .text {
            do { recognizedText = try textForExport(in: document) }
            catch {
                completion(.failure(error))
                return
            }
        } else {
            recognizedText = ""
        }

        let pagesURL = pagesURL
        let destination = exportFileURL(for: document, extension: "pdf")
        exportQueue.addOperation {
            let result: Result<URL, Error>
            do {
                switch content {
                case .text:
                    try PDFExporter.renderText(recognizedText, paper: paper, to: destination)
                case .originalImage:
                    try PDFExporter.renderImages(document, paper: paper, pagesURL: pagesURL, to: destination)
                }
                result = .success(destination)
            } catch {
                result = .failure(error)
            }
            DispatchQueue.main.sync {
                MainActor.assumeIsolated { completion(result) }
            }
        }
    }

    func exportText() throws -> URL {
        guard pendingCaptureCount == 0 else { throw ScanLibraryError.captureInProgress }
        guard let document = activeDocument else { throw ScanLibraryError.noActiveDocument }
        guard !document.pages.isEmpty else { throw ScanLibraryError.emptyDocument }
        _ = try textForExport(in: document)

        let body = document.pages.enumerated().map { index, page in
            "第 \(index + 1) 页\n\(page.recognizedText ?? "")"
        }.joined(separator: "\n\n") + "\n"
        let destination = try exportURL(for: document, extension: "txt")
        try Data(body.utf8).write(to: destination, options: .atomic)
        return destination
    }

    private func textForExport(in document: ScanDocument) throws -> String {
        let pending = document.pages.filter { $0.recognizedText == nil }
        if pending.contains(where: { failedOCRPageIDs.contains($0.id) }) {
            throw ScanLibraryError.ocrFailed
        }
        if !pending.isEmpty { throw ScanLibraryError.ocrInProgress }
        let text = document.pages.compactMap(\.recognizedText)
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n\n")
        guard !text.isEmpty else { throw ScanLibraryError.emptyRecognizedText }
        return text
    }

    private var activeIndex: Int? {
        documents.firstIndex { $0.id == activeDocumentID }
    }

    private func newDocument(id: UUID = UUID()) -> ScanDocument {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return ScanDocument(
            id: id,
            title: "扫描 \(formatter.string(from: Date()))",
            createdAt: Date(),
            pages: [],
            watermarkText: nil
        )
    }

    private func completeCapture(
        _ result: Result<Int, Error>,
        completion: (Result<Int, Error>) -> Void
    ) {
        pendingCaptureCount -= 1
        if case .failure(let error) = result {
            lastError = "保存扫描页失败：\(error.localizedDescription)"
        }
        completion(result)
    }

    private func encodedIndex(adding pages: [ScanPage] = [], to documentID: UUID? = nil) throws -> Data {
        guard !persistenceLocked else { throw ScanLibraryError.libraryUnavailable }
        var snapshot = documents
        if let documentID {
            guard let index = snapshot.firstIndex(where: { $0.id == documentID })
            else { throw ScanLibraryError.documentUnavailable }
            snapshot[index].pages.append(contentsOf: pages)
        }
        return try JSONEncoder().encode(
            LibraryIndex(documents: snapshot, activeDocumentID: activeDocumentID)
        )
    }

    private func queueIndexSave(removingAfterWrite fileURLs: [URL] = []) {
        guard !persistenceLocked else { return }
        let indexURL = indexURL
        storageQueue.addOperation { [weak self] in
            do {
                let data = try DispatchQueue.main.sync {
                    try MainActor.assumeIsolated {
                        guard let self else { throw ScanLibraryError.libraryUnavailable }
                        return try self.encodedIndex()
                    }
                }
                try data.write(to: indexURL, options: .atomic)
                CaptureStorage.removeFiles(fileURLs)
            } catch {
                DispatchQueue.main.sync {
                    MainActor.assumeIsolated {
                        self?.lastError = "无法保存扫描资料库：\(error.localizedDescription)"
                    }
                }
            }
        }
    }

    private func imageURL(for page: ScanPage) -> URL {
        pagesURL.appendingPathComponent(page.imageFileName)
    }

    private func thumbnailURL(for page: ScanPage) -> URL {
        let name = (page.imageFileName as NSString).deletingPathExtension
        return pagesURL.appendingPathComponent("\(name)-thumb.jpg")
    }

    private func exportURL(for document: ScanDocument, extension fileExtension: String) throws -> URL {
        let destination = exportFileURL(for: document, extension: fileExtension)
        try FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        return destination
    }

    private func exportFileURL(for document: ScanDocument, extension fileExtension: String) -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PageFlow-Exports", isDirectory: true)
        let forbidden = "/\\:*?\"<>|\r\n"
        let cleaned = String(document.title.map { forbidden.contains($0) ? "-" : $0 })
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let title = cleaned.isEmpty ? "扫描文档" : String(cleaned.prefix(60))
        return directory.appendingPathComponent(
            "\(title)-\(UUID().uuidString.prefix(8)).\(fileExtension)"
        )
    }

    private func scheduleOCR(for page: ScanPage) {
        let pageURL = imageURL(for: page)
        let pageID = page.id
        ocrQueue.addOperation { [weak self] in
            let result: OCRResult
            do {
                result = .success(try TextRecognition.recognize(at: pageURL))
            } catch {
                result = .failure(error.localizedDescription)
            }
            Task { @MainActor [weak self] in
                self?.finishOCR(result, for: pageID)
            }
        }
    }

    private func finishOCR(_ result: OCRResult, for pageID: UUID) {
        guard let documentIndex = documents.firstIndex(where: { document in
            document.pages.contains { $0.id == pageID }
        }), let pageIndex = documents[documentIndex].pages.firstIndex(where: { $0.id == pageID }),
              documents[documentIndex].pages[pageIndex].recognizedText == nil
        else { return }

        switch result {
        case .success(let text):
            documents[documentIndex].pages[pageIndex].recognizedText = Self.cleanedText(
                text, removing: documents[documentIndex].watermarkText
            )
            failedOCRPageIDs.remove(pageID)
            queueIndexSave()
        case .failure(let message):
            failedOCRPageIDs.insert(pageID)
            lastError = "第 \(pageIndex + 1) 页文字识别失败：\(message)"
        }
        ocrRevision &+= 1
    }

    private static func cleanedText(_ text: String, removing watermark: String?) -> String {
        guard let watermark, !watermark.isEmpty else { return text }
        return text.replacingOccurrences(
            of: watermark, with: "", options: [.caseInsensitive, .literal]
        ).trimmingCharacters(in: .whitespacesAndNewlines)
    }

}

private struct LibraryIndex: Codable {
    let documents: [ScanDocument]
    let activeDocumentID: UUID?
}

private enum OCRResult: Sendable {
    case success(String)
    case failure(String)
}

private struct PreparedCapture {
    let pages: [ScanPage]
    let fileURLs: [URL]
}

private enum CaptureStorage {
    static func prepare(_ image: UIImage, splitSpread: Bool, in directory: URL) throws -> PreparedCapture {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let images: [UIImage]
        if splitSpread {
            images = try split(image)
        } else {
            images = [image]
        }
        var pages: [ScanPage] = []
        var fileURLs: [URL] = []

        do {
            for image in images {
                try autoreleasepool {
                    guard let imageData = image.jpegData(compressionQuality: 0.93),
                          let thumbnailData = makeThumbnail(image)?.jpegData(compressionQuality: 0.78)
                    else { throw ScanLibraryError.invalidImage }

                    let id = UUID()
                    let page = ScanPage(
                        id: id, capturedAt: Date(),
                        imageFileName: "\(id.uuidString).jpg", recognizedText: nil
                    )
                    let fullURL = directory.appendingPathComponent(page.imageFileName)
                    let smallURL = directory.appendingPathComponent("\(id.uuidString)-thumb.jpg")
                    fileURLs.append(fullURL)
                    try imageData.write(to: fullURL, options: .atomic)
                    fileURLs.append(smallURL)
                    try thumbnailData.write(to: smallURL, options: .atomic)
                    pages.append(page)
                }
            }
        } catch {
            removeFiles(fileURLs)
            throw error
        }
        return PreparedCapture(pages: pages, fileURLs: fileURLs)
    }

    static func removeFiles(_ urls: [URL]) {
        for url in urls { try? FileManager.default.removeItem(at: url) }
    }

    private static func split(_ image: UIImage) throws -> [UIImage] {
        let bitmap: CGImage
        if image.imageOrientation == .up, let source = image.cgImage {
            bitmap = source
        } else {
            let sourceWidth = image.cgImage?.width ?? Int(image.size.width * image.scale)
            let sourceHeight = image.cgImage?.height ?? Int(image.size.height * image.scale)
            let rotated: Bool
            switch image.imageOrientation {
            case .left, .leftMirrored, .right, .rightMirrored: rotated = true
            default: rotated = false
            }
            let size = CGSize(
                width: CGFloat(rotated ? sourceHeight : sourceWidth),
                height: CGFloat(rotated ? sourceWidth : sourceHeight)
            )
            guard size.width >= 2, size.height >= 1 else { throw ScanLibraryError.invalidImage }
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let normalized = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                image.draw(in: CGRect(origin: .zero, size: size))
            }
            guard let result = normalized.cgImage else { throw ScanLibraryError.invalidImage }
            bitmap = result
        }

        guard bitmap.width >= 2, bitmap.height >= 1 else { throw ScanLibraryError.invalidImage }
        let split = gutterPosition(in: bitmap) ?? bitmap.width / 2
        guard let left = bitmap.cropping(to: CGRect(
            x: 0, y: 0, width: CGFloat(split), height: CGFloat(bitmap.height)
        )), let right = bitmap.cropping(to: CGRect(
            x: CGFloat(split), y: 0,
            width: CGFloat(bitmap.width - split), height: CGFloat(bitmap.height)
        )) else { throw ScanLibraryError.invalidImage }

        return [
            UIImage(cgImage: left, scale: 1, orientation: .up),
            UIImage(cgImage: right, scale: 1, orientation: .up)
        ]
    }

    private static func gutterPosition(in bitmap: CGImage) -> Int? {
        let sampleWidth = 256
        let sampleHeight = 128
        guard let context = CGContext(
            data: nil, width: sampleWidth, height: sampleHeight,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return nil }
        context.interpolationQuality = .medium
        context.draw(bitmap, in: CGRect(
            x: 0, y: 0, width: CGFloat(sampleWidth), height: CGFloat(sampleHeight)
        ))
        guard let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }

        let stride = context.bytesPerRow
        var brightness = Array(repeating: 0.0, count: sampleWidth)
        for x in 0..<sampleWidth {
            var sum = 0
            for y in 24..<104 { sum += Int(bytes[y * stride + x]) }
            brightness[x] = Double(sum) / 80
        }
        func smoothed(_ x: Int) -> Double {
            ((x - 2)...(x + 2)).reduce(0.0) { $0 + brightness[$1] } / 5
        }

        let midpoint = sampleWidth / 2
        var bestColumn: Int?
        var bestScore = 10.0
        for x in 88...168 {
            let shoulders = (smoothed(x - 17) + smoothed(x + 17)) / 2
            let contrast = shoulders - smoothed(x)
            let score = contrast - Double(abs(x - midpoint)) * 0.12
            if score > bestScore {
                bestScore = score
                bestColumn = x
            }
        }
        guard let bestColumn else { return nil }
        let pixel = Int(Double(bitmap.width) * Double(bestColumn) / Double(sampleWidth))
        return max(1, min(bitmap.width - 1, pixel))
    }

    private static func makeThumbnail(_ image: UIImage) -> UIImage? {
        guard image.size.width > 0, image.size.height > 0 else { return nil }
        let scale = min(1, 320 / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

enum PDFExporter {
    static func renderImages(
        _ document: ScanDocument,
        paper: PDFPaper,
        pagesURL: URL,
        to destination: URL
    ) throws {
        let bounds = CGRect(origin: .zero, size: paper.size)
        let renderer = UIGraphicsPDFRenderer(bounds: bounds)
        var missingImage = false

        do {
            try FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try renderer.writePDF(to: destination) { context in
                for page in document.pages {
                    autoreleasepool {
                        let url = pagesURL.appendingPathComponent(page.imageFileName)
                        guard let image = UIImage(contentsOfFile: url.path) else {
                            missingImage = true
                            return
                        }
                        context.beginPage()
                        image.draw(in: aspectFit(image.size, in: bounds))
                    }
                    if missingImage { break }
                }
            }
            if missingImage { throw ScanLibraryError.missingImage }
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    static func renderText(_ text: String, paper: PDFPaper, to destination: URL) throws {
        let bounds = CGRect(origin: .zero, size: paper.size)
        let margin: CGFloat = paper == .a4 ? 48 : 36
        let textBounds = bounds.insetBy(dx: margin, dy: margin)
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineSpacing = 5
        paragraphStyle.paragraphSpacing = 10
        paragraphStyle.lineBreakMode = .byWordWrapping
        let attributed = NSAttributedString(string: text, attributes: [
            .font: UIFont.systemFont(ofSize: paper == .a4 ? 14 : 12),
            .foregroundColor: UIColor.black,
            .paragraphStyle: paragraphStyle
        ])
        let framesetter = CTFramesetterCreateWithAttributedString(attributed as CFAttributedString)
        let path = CGPath(rect: textBounds, transform: nil)
        let renderer = UIGraphicsPDFRenderer(bounds: bounds)
        var layoutFailed = false

        do {
            try FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try renderer.writePDF(to: destination) { context in
                var offset = 0
                while offset < attributed.length {
                    context.beginPage()
                    let frame = CTFramesetterCreateFrame(
                        framesetter, CFRange(location: offset, length: 0), path, nil
                    )
                    let visible = CTFrameGetVisibleStringRange(frame)
                    guard visible.length > 0 else {
                        layoutFailed = true
                        break
                    }
                    let cgContext = context.cgContext
                    cgContext.saveGState()
                    cgContext.translateBy(x: 0, y: bounds.height)
                    cgContext.scaleBy(x: 1, y: -1)
                    cgContext.textMatrix = .identity
                    CTFrameDraw(frame, cgContext)
                    cgContext.restoreGState()
                    offset += visible.length
                }
            }
            if layoutFailed { throw ScanLibraryError.pdfLayoutFailed }
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    private static func aspectFit(_ imageSize: CGSize, in bounds: CGRect) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return bounds }
        let scale = min(bounds.width / imageSize.width, bounds.height / imageSize.height)
        let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(
            x: bounds.midX - size.width / 2,
            y: bounds.midY - size.height / 2,
            width: size.width, height: size.height
        )
    }
}

private enum TextRecognition {
    static func recognize(at url: URL) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        if let supported = try? request.supportedRecognitionLanguages() {
            let preferred = ["zh-Hans", "en-US"].filter { supported.contains($0) }
            if !preferred.isEmpty { request.recognitionLanguages = preferred }
        }
        try VNImageRequestHandler(url: url, options: [:]).perform([request])
        let lines = (request.results ?? []).compactMap { observation -> OCRTextLine? in
            guard let text = observation.topCandidates(1).first?.string else { return nil }
            return OCRTextLine(text: text, box: observation.boundingBox)
        }
        return OCRParagraphFormatter.format(lines)
    }
}

struct OCRTextLine {
    let text: String
    let box: CGRect
}

enum OCRParagraphFormatter {
    static func format(_ lines: [OCRTextLine]) -> String {
        let ordered = lines.compactMap { line -> OCRTextLine? in
            let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : OCRTextLine(text: text, box: line.box)
        }.sorted {
            if $0.box.midY != $1.box.midY { return $0.box.midY > $1.box.midY }
            return $0.box.minX < $1.box.minX
        }
        guard let first = ordered.first else { return "" }

        let heights = ordered.map(\.box.height).sorted()
        let lineHeight = heights[heights.count / 2]
        let leftEdges = ordered.map(\.box.minX).sorted()
        let rightEdges = ordered.map(\.box.maxX).sorted()
        let left = leftEdges[leftEdges.count / 5]
        let right = rightEdges[rightEdges.count * 4 / 5]
        let textWidth = max(0, right - left)
        let indentThreshold = max(lineHeight * 0.8, textWidth * 0.018)
        let shortLineThreshold = max(lineHeight * 2.2, textWidth * 0.14)
        let pitches = zip(ordered, ordered.dropFirst())
            .map { pair in pair.0.box.midY - pair.1.box.midY }
            .filter { $0 > lineHeight * 0.6 && $0 < lineHeight * 3 }
            .sorted()
        let linePitch = pitches.isEmpty ? lineHeight * 1.4 : pitches[pitches.count / 2]

        var paragraphs = [String]()
        var paragraph = first.text
        for (previous, current) in zip(ordered, ordered.dropFirst()) {
            let largeGap = previous.box.midY - current.box.midY >
                max(linePitch * 1.5, lineHeight * 1.8)
            let indented = current.box.minX - left > indentThreshold
            let previousShort = right - previous.box.maxX > shortLineThreshold
            let returnsToMargin = current.box.minX - left <= indentThreshold

            if largeGap || indented || (previousShort && returnsToMargin) {
                paragraphs.append(paragraph)
                paragraph = current.text
            } else {
                paragraph += separator(after: paragraph, before: current.text) + current.text
            }
        }
        paragraphs.append(paragraph)
        return paragraphs.joined(separator: "\n\n")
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
                 0xFF00...0xFFEF, 0x20000...0x2FA1F:
                return true
            default:
                return false
            }
        }
    }
}
