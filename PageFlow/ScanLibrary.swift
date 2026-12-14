import Combine
import CoreText
import ImageIO
import SwiftUI
import UIKit
import Vision

struct ScanPage: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let capturedAt: Date
    var imageFileName: String
    var recognizedText: String?
    var analysis: OCRPageAnalysis? = nil
    var isTextManuallyEdited: Bool = false
    var autoReviewPending: Bool = false
    var sourceImageFileName: String? = nil
    var cropCorners: [PagePoint]? = nil
    var rotationQuarterTurns: Int? = nil
    var imageFilter: PageImageFilter? = nil
    var layoutTextEdited: Bool? = nil
    var enhancedOCR: MiniCPMResult? = nil
    var oxrOCR: MiniCPMResult? = nil

    func enhancement(for region: MiniCPMRegion) -> MiniCPMResult? {
        region.isOXR ? oxrOCR : enhancedOCR
    }

    mutating func setEnhancement(_ result: MiniCPMResult?, for region: MiniCPMRegion) {
        if region.isOXR { oxrOCR = result } else { enhancedOCR = result }
    }

    init(id: UUID, capturedAt: Date, imageFileName: String, recognizedText: String?,
         analysis: OCRPageAnalysis? = nil, isTextManuallyEdited: Bool = false,
         autoReviewPending: Bool = false, sourceImageFileName: String? = nil,
         cropCorners: [PagePoint]? = nil, rotationQuarterTurns: Int? = nil,
         imageFilter: PageImageFilter? = nil, layoutTextEdited: Bool? = nil,
         enhancedOCR: MiniCPMResult? = nil, oxrOCR: MiniCPMResult? = nil) {
        self.id = id
        self.capturedAt = capturedAt
        self.imageFileName = imageFileName
        self.recognizedText = recognizedText
        self.analysis = analysis
        self.isTextManuallyEdited = isTextManuallyEdited
        self.autoReviewPending = autoReviewPending
        self.sourceImageFileName = sourceImageFileName
        self.cropCorners = cropCorners
        self.rotationQuarterTurns = rotationQuarterTurns
        self.imageFilter = imageFilter
        self.layoutTextEdited = layoutTextEdited
        self.enhancedOCR = enhancedOCR
        self.oxrOCR = oxrOCR
    }

    private enum CodingKeys: String, CodingKey {
        case id, capturedAt, imageFileName, recognizedText, analysis
        case isTextManuallyEdited, autoReviewPending
        case sourceImageFileName, cropCorners, rotationQuarterTurns, imageFilter, layoutTextEdited
        case enhancedOCR, oxrOCR
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        capturedAt = try values.decode(Date.self, forKey: .capturedAt)
        imageFileName = try values.decode(String.self, forKey: .imageFileName)
        recognizedText = try values.decodeIfPresent(String.self, forKey: .recognizedText)
        analysis = try values.decodeIfPresent(OCRPageAnalysis.self, forKey: .analysis)
        // Older versions did not record edits. Preserve existing text until the user
        // explicitly reprocesses it, instead of replacing it during migration.
        isTextManuallyEdited = try values.decodeIfPresent(Bool.self, forKey: .isTextManuallyEdited) ?? false
        autoReviewPending = try values.decodeIfPresent(Bool.self, forKey: .autoReviewPending) ?? false
        sourceImageFileName = try values.decodeIfPresent(String.self, forKey: .sourceImageFileName)
        cropCorners = try values.decodeIfPresent([PagePoint].self, forKey: .cropCorners)
        rotationQuarterTurns = try values.decodeIfPresent(Int.self, forKey: .rotationQuarterTurns)
        imageFilter = try values.decodeIfPresent(PageImageFilter.self, forKey: .imageFilter)
        layoutTextEdited = try values.decodeIfPresent(Bool.self, forKey: .layoutTextEdited)
        enhancedOCR = try values.decodeIfPresent(MiniCPMResult.self, forKey: .enhancedOCR)
        oxrOCR = try values.decodeIfPresent(MiniCPMResult.self, forKey: .oxrOCR)
        if enhancedOCR?.isValid == false || enhancedOCR?.region.isOXR == true ||
            oxrOCR?.isValid == false || oxrOCR?.region.isOXR == false {
            throw DecodingError.dataCorruptedError(forKey: .enhancedOCR, in: values,
                                                   debugDescription: "Invalid enhanced OCR result")
        }
    }
}

enum ScanWorkflow: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case documentScan, textRecognition
    var id: String { rawValue }
    var title: String { self == .documentScan ? "文件扫描" : "文字识别" }
}

struct ScanDocument: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var title: String
    let createdAt: Date
    var pages: [ScanPage]
    var watermarkText: String?
    // Includes recycled pages, so restoring subsets also restores their original order.
    var pageOrder: [UUID]? = nil
    var tags: [String] = []
    var workflow: ScanWorkflow = .textRecognition
    var isFavorite = false
    var recentDate: Date { pages.map(\.capturedAt).max() ?? createdAt }

    init(id: UUID, title: String, createdAt: Date, pages: [ScanPage], watermarkText: String?,
         pageOrder: [UUID]? = nil, tags: [String] = [], workflow: ScanWorkflow = .textRecognition,
         isFavorite: Bool = false) {
        self.id = id; self.title = title; self.createdAt = createdAt; self.pages = pages
        self.watermarkText = watermarkText; self.pageOrder = pageOrder; self.tags = tags
        self.workflow = workflow
        self.isFavorite = isFavorite
    }

    private enum CodingKeys: String, CodingKey { case id, title, createdAt, pages, watermarkText, pageOrder, tags, workflow, isFavorite }
    init(from decoder: Decoder) throws {
        let v = try decoder.container(keyedBy: CodingKeys.self)
        id = try v.decode(UUID.self, forKey: .id)
        title = try v.decode(String.self, forKey: .title)
        createdAt = try v.decode(Date.self, forKey: .createdAt)
        pages = try v.decode([ScanPage].self, forKey: .pages)
        watermarkText = try v.decodeIfPresent(String.self, forKey: .watermarkText)
        pageOrder = try v.decodeIfPresent([UUID].self, forKey: .pageOrder)
        tags = try v.decodeIfPresent([String].self, forKey: .tags) ?? []
        workflow = try v.decodeIfPresent(ScanWorkflow.self, forKey: .workflow) ?? .textRecognition
        isFavorite = try v.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
    }
}

enum RecycleReason: String, Codable, CaseIterable, Sendable {
    case userDeleted, duplicate, obstructed, documentDeleted, replaced

    var title: String {
        switch self {
        case .userDeleted: "手动删除"
        case .duplicate: "疑似重复"
        case .obstructed: "疑似手部遮挡"
        case .documentDeleted: "任务已删除"
        case .replaced: "裁剪、调整或补扫前的版本"
        }
    }

    var displayTitle: String { title }
}

struct RecycledScanItem: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var page: ScanPage
    let documentID: UUID
    let documentTitle: String
    let originalIndex: Int
    let deletedAt: Date
    let reason: RecycleReason
    let documentCreatedAt: Date
    let watermarkText: String?
    let documentPageOrder: [UUID]
    var documentTags: [String]? = nil
    var documentWorkflow: ScanWorkflow? = nil
    var documentFavorite: Bool? = nil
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
    @Published private(set) var recycledItems: [RecycledScanItem]
    @Published private(set) var activeDocumentID: UUID?
    @Published private(set) var lastError: String?
    @Published private(set) var lastErrorIsOCR = false
    @Published private(set) var pendingCaptureCount = 0
    @Published private(set) var ocrRevision = 0
    @Published private(set) var replacementTargetPageID: UUID?
    @Published private(set) var isImporting = false
    @Published private(set) var operationProgress: Double = 0
    @Published private(set) var operationMessage = ""
    @Published private(set) var cloudOCRStates: [UUID: CloudOCRState] = [:]
    let cloudSettings: CloudOCRSettings

    var activeDocument: ScanDocument? {
        documents.first { $0.id == activeDocumentID }
    }

    var activePages: [ScanPage] { activeDocument?.pages ?? [] }

    var pendingOCRCount: Int {
        runningOCRCount
    }

    var runningOCRCount: Int { activePages.filter { ocrTokens[$0.id] != nil }.count }

    func isOCRFailed(pageID: UUID) -> Bool { failedOCRPageIDs.contains(pageID) }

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
    private var ocrTokens: [UUID: UUID] = [:]
    private var pendingCapturesByDocument: [UUID: Int] = [:]
    private let cloudClient: MiniCPMClient
    private var cloudQueue: [CloudOCRJob] = []
    private var cloudWorker: Task<Void, Never>?
    private var cloudRequest: Task<MiniCPMResult, Error>?
    private var activeCloudPageID: UUID?
    private var cloudTokens: [UUID: UUID] = [:]
    private var cloudServiceObservation: AnyCancellable?

    init(baseURL: URL? = nil, cloudSettings: CloudOCRSettings? = nil,
         cloudClient: MiniCPMClient = MiniCPMClient()) {
        self.cloudSettings = cloudSettings ?? CloudOCRSettings()
        self.cloudClient = cloudClient
        let baseURL = baseURL ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        rootURL = baseURL.appendingPathComponent("PageFlow", isDirectory: true)
        pagesURL = rootURL.appendingPathComponent("Pages", isDirectory: true)
        indexURL = rootURL.appendingPathComponent("library.json")

        var storedDocuments: [ScanDocument] = []
        var storedRecycledItems: [RecycledScanItem] = []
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
                    storedRecycledItems = index.recycledItems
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

        // Recovery manifests are removed only after their pages enter an atomic index.
        // A failed save or process termination never silently discards prepared photos.
        if !locked {
            let recoveryPagesURL = pagesURL
            let manifests = (try? FileManager.default.contentsOfDirectory(
                at: rootURL, includingPropertiesForKeys: nil
            ))?.filter { $0.lastPathComponent.hasPrefix("pending-capture-") && $0.pathExtension == "json" } ?? []
            let recoveries = manifests.compactMap { url -> CaptureRecovery? in
                guard let data = try? Data(contentsOf: url) else { return nil }
                return try? JSONDecoder().decode(CaptureRecovery.self, from: data)
            }.sorted { ($0.pages.first?.capturedAt ?? .distantPast) < ($1.pages.first?.capturedAt ?? .distantPast) }
            var knownPageIDs = Set(storedDocuments.flatMap(\.pages).map(\.id) + storedRecycledItems.map { $0.page.id })
            for manifest in recoveries {
                if let stagingName = manifest.stagingDirectory, let mappings = manifest.assetMappings {
                    guard stagingName.hasPrefix("restore-staging-"), DocumentArchive.isSafeAssetName(stagingName),
                          mappings.allSatisfy({ DocumentArchive.isSafeAssetName($0.key) && DocumentArchive.isSafeAssetName($0.value) }) else { continue }
                    let stagingURL = rootURL.appendingPathComponent(stagingName, isDirectory: true)
                    do {
                        for (old, new) in mappings {
                            let destination = recoveryPagesURL.appendingPathComponent(new)
                            if !FileManager.default.fileExists(atPath: destination.path) {
                                try FileManager.default.copyItem(at: stagingURL.appendingPathComponent(old), to: destination)
                            }
                        }
                    } catch {
                        startupError = "备份恢复尚未完成，已保留恢复记录：\(error.localizedDescription)"
                        continue
                    }
                }
                var pages = manifest.pages.filter {
                    !knownPageIDs.contains($0.id) && FileManager.default.fileExists(
                        atPath: recoveryPagesURL.appendingPathComponent($0.imageFileName).path
                    )
                }
                let hasPreparedPage = manifest.pages.contains { knownPageIDs.contains($0.id) || FileManager.default.fileExists(atPath: recoveryPagesURL.appendingPathComponent($0.imageFileName).path) }
                if pages.isEmpty, !hasPreparedPage, let fallback = manifest.sourceFallback,
                   !knownPageIDs.contains(fallback.id),
                   FileManager.default.fileExists(atPath: recoveryPagesURL.appendingPathComponent(fallback.imageFileName).path) {
                    pages = [fallback]
                }
                guard !pages.isEmpty || !(manifest.recycledItems ?? []).isEmpty || manifest.stagingDirectory != nil else { continue }
                knownPageIDs.formUnion(pages.map(\.id))
                if let index = storedDocuments.firstIndex(where: { $0.id == manifest.document.id }) {
                    if let targetID = manifest.replacementPageID, pages.count == 1,
                       let position = storedDocuments[index].pages.firstIndex(where: { $0.id == targetID }) {
                        let document = storedDocuments[index]
                        storedRecycledItems.append(RecycledScanItem(
                            id: UUID(), page: document.pages[position], documentID: document.id,
                            documentTitle: document.title, originalIndex: position, deletedAt: Date(), reason: .replaced,
                            documentCreatedAt: document.createdAt, watermarkText: document.watermarkText,
                            documentPageOrder: document.pageOrder ?? document.pages.map(\.id), documentTags: document.tags,
                            documentWorkflow: document.workflow, documentFavorite: document.isFavorite))
                        var order = document.pageOrder ?? document.pages.map(\.id)
                        order.insert(contentsOf: pages.map(\.id), at: min((order.firstIndex(of: targetID) ?? position) + 1, order.count))
                        storedDocuments[index].pageOrder = order
                        storedDocuments[index].pages.replaceSubrange(position...position, with: pages)
                    } else {
                        storedDocuments[index].pageOrder = (storedDocuments[index].pageOrder ?? storedDocuments[index].pages.map(\.id)) + pages.map(\.id)
                        storedDocuments[index].pages.append(contentsOf: pages)
                    }
                } else {
                    var document = manifest.document
                    document.pages = pages
                    let recoverable = pages.map(\.id) + (manifest.recycledItems ?? []).map { $0.page.id }
                    var order: [UUID] = []
                    for id in (manifest.document.pageOrder ?? []) + recoverable where recoverable.contains(id) && !order.contains(id) {
                        order.append(id)
                    }
                    document.pageOrder = order
                    storedDocuments.insert(document, at: 0)
                }
                for item in manifest.recycledItems ?? [] where !storedRecycledItems.contains(where: { $0.id == item.id }) {
                    storedRecycledItems.append(item)
                }
            }
        }
        documents = storedDocuments
        recycledItems = storedRecycledItems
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
        if !locked { queueIndexSave() }
        for page in documents.flatMap(\.pages) where page.recognizedText == nil {
            scheduleOCR(for: page)
        }
        cloudServiceObservation = self.cloudSettings.$region.removeDuplicates().dropFirst().sink { [weak self] _ in
            self?.cancelCloudOCR()
        }
    }

    @discardableResult
    func createDocument(workflow: ScanWorkflow = .textRecognition) -> UUID {
        let id = UUID()
        guard !persistenceLocked else { return id }
        let oldDocuments = documents
        let oldActiveID = activeDocumentID
        var document = newDocument(id: id)
        document.workflow = workflow
        if workflow == .documentScan { document.title = "文件 " + document.title }
        documents.insert(document, at: 0)
        activeDocumentID = id
        if !queueIndexSave() {
            documents = oldDocuments
            activeDocumentID = oldActiveID
        }
        return id
    }

    @discardableResult
    func startNewScan(_ workflow: ScanWorkflow) -> Bool {
        guard !persistenceLocked, pendingCaptureCount == 0, !isImporting else { return false }
        cancelReplacement()
        if let draft = documents.first(where: {
            $0.workflow == workflow && $0.pages.isEmpty && $0.tags.isEmpty && !$0.isFavorite &&
            ($0.pageOrder ?? []).isEmpty && $0.watermarkText == nil &&
            $0.title == (workflow == .documentScan ? "文件 " : "") + defaultTitle(at: $0.createdAt)
        }) {
            selectDocument(draft.id)
            return activeDocumentID == draft.id
        }
        let id = createDocument(workflow: workflow)
        return activeDocumentID == id
    }

    func toggleFavorite(_ id: UUID) {
        guard !persistenceLocked, let index = documents.firstIndex(where: { $0.id == id }) else { return }
        documents[index].isFavorite.toggle()
        if !queueIndexSave() { documents[index].isFavorite.toggle() }
    }

    func openWorkflow(_ workflow: ScanWorkflow) {
        if activeDocument?.workflow == workflow { return }
        replacementTargetPageID = nil
        if let document = documents.first(where: { $0.workflow == workflow }) {
            selectDocument(document.id)
        } else {
            createDocument(workflow: workflow)
        }
    }

    func selectDocument(_ id: UUID) {
        guard documents.contains(where: { $0.id == id }) else { return }
        let previous = activeDocumentID
        activeDocumentID = id
        if !queueIndexSave() { activeDocumentID = previous }
    }

    func removeDocument(_ id: UUID) throws {
        guard !persistenceLocked else { throw ScanLibraryError.libraryUnavailable }
        guard let index = documents.firstIndex(where: { $0.id == id })
        else { throw ScanLibraryError.documentUnavailable }
        guard (pendingCapturesByDocument[id] ?? 0) == 0
        else { throw ScanLibraryError.captureInProgress }

        let previousDocuments = documents
        let previousRecycle = recycledItems
        let previousActiveID = activeDocumentID
        let removed = documents.remove(at: index)
        let removedPageIDs = Set(removed.pages.map(\.id))
        for (position, page) in removed.pages.enumerated() {
            recycledItems.append(recycleItem(page, in: removed, at: position, reason: .documentDeleted))
        }

        if activeDocumentID == id {
            activeDocumentID = documents.first?.id
        }
        if documents.isEmpty {
            let document = newDocument()
            documents = [document]
            activeDocumentID = document.id
        }
        do { try saveIndex() }
        catch {
            documents = previousDocuments
            recycledItems = previousRecycle
            activeDocumentID = previousActiveID
            throw error
        }
        failedOCRPageIDs.subtract(removedPageIDs)
        for pageID in removedPageIDs { ocrTokens.removeValue(forKey: pageID) }
        cancelCloudOCR(pageIDs: removedPageIDs)
    }

    func renameActiveDocument(_ title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !persistenceLocked, !trimmed.isEmpty, let index = activeIndex else { return }
        let previous = documents[index].title
        documents[index].title = trimmed
        if !queueIndexSave() { documents[index].title = previous }
    }

    func enqueueCapture(
        _ image: UIImage,
        splitSpread: Bool,
        completion: @escaping (Result<Int, Error>) -> Void
    ) {
        guard let data = image.jpegData(compressionQuality: 0.96) else {
            completion(.failure(ScanLibraryError.invalidImage)); return
        }
        enqueueCapture(ScanCapturePayload(originalData: data, originalImage: image, croppedImage: image,
                                           greenCorners: PagePoint.fullPage, splitSpread: splitSpread),
                       completion: completion)
    }

    func enqueueCapture(_ payload: ScanCapturePayload, completion: @escaping (Result<Int, Error>) -> Void) {
        enqueuePayload(payload, replacing: replacementTargetPageID) { completion($0.map(\.count)) }
    }

    func requestReplacement(pageID: UUID) throws {
        guard activePages.contains(where: { $0.id == pageID }), pendingCaptureCount == 0 else {
            throw ScanLibraryError.invalidPageSelection
        }
        replacementTargetPageID = pageID
    }

    func cancelReplacement() { replacementTargetPageID = nil }

    func enqueueReplacement(pageID: UUID, payload: ScanCapturePayload,
                            completion: @escaping (Result<UUID, Error>) -> Void) {
        enqueuePayload(payload, replacing: pageID) { result in
            completion(result.flatMap { ids in ids.first.map(Result.success) ?? .failure(ScanLibraryError.invalidImage) })
        }
    }

    private func enqueuePayload(_ payload: ScanCapturePayload, replacing replacementID: UUID?,
                                completion: @escaping (Result<[UUID], Error>) -> Void) {
        guard !persistenceLocked else {
            completion(.failure(ScanLibraryError.libraryUnavailable))
            return
        }
        let target = replacementID.flatMap { id in documents.first { $0.pages.contains { $0.id == id } } }
        guard let document = replacementID == nil ? activeDocument : target
        else {
            completion(.failure(ScanLibraryError.noActiveDocument))
            return
        }
        let documentID = document.id
        guard pendingCaptureCount < 4 else {
            lastError = ScanLibraryError.queueFull.localizedDescription
            lastErrorIsOCR = false
            completion(.failure(ScanLibraryError.queueFull))
            return
        }
        pendingCaptureCount += 1
        pendingCapturesByDocument[documentID, default: 0] += 1

        let pagesURL = pagesURL
        let recoveryURL = rootURL.appendingPathComponent("pending-capture-\(UUID().uuidString).json")
        storageQueue.addOperation { [weak self] in
            let capture: PreparedCapture
            do {
                capture = try CaptureStorage.prepare(
                    payload, in: pagesURL, document: document, recoveryURL: recoveryURL,
                    replacing: replacementID
                )
            } catch {
                DispatchQueue.main.sync {
                    MainActor.assumeIsolated {
                        if let self {
                            self.completeCapture(.failure(error), documentID: documentID, completion: completion)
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
                        let previousDocuments = self.documents, previousRecycle = self.recycledItems
                        do {
                            try self.insertPreparedPages(capture.pages, in: documentIndex, replacing: replacementID)
                            try self.saveIndex()
                            if let replacementID {
                                self.ocrTokens.removeValue(forKey: replacementID)
                                self.cancelCloudOCR(pageIDs: [replacementID])
                            }
                            try? FileManager.default.removeItem(at: recoveryURL)
                            for page in capture.pages { self.scheduleOCR(for: page) }
                            if let warning = capture.warning {
                                self.lastError = "已保留 \(capture.pages.count) 页，但部分图像保存未完成：\(warning)"
                                self.lastErrorIsOCR = false
                            }
                            if self.replacementTargetPageID == replacementID { self.replacementTargetPageID = nil }
                            self.completeCapture(.success(capture.pages.map(\.id)), documentID: documentID, completion: completion)
                        } catch {
                            if replacementID != nil {
                                self.documents = previousDocuments; self.recycledItems = previousRecycle
                            }
                            // Keep both the in-memory pages and manifest for retry/restart.
                            self.completeCapture(.failure(error), documentID: documentID, completion: completion)
                        }
                    } else {
                        if let self {
                            self.completeCapture(
                                .failure(ScanLibraryError.documentUnavailable),
                                documentID: documentID,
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
        guard (pendingCapturesByDocument[documents[documentIndex].id] ?? 0) == 0 else { throw ScanLibraryError.captureInProgress }
        guard !pageIDs.isEmpty else { return }

        let pages = documents[documentIndex].pages
        let removed = pages.filter { pageIDs.contains($0.id) }
        guard removed.count == pageIDs.count else { throw ScanLibraryError.invalidPageSelection }

        let oldDocument = documents[documentIndex]
        let oldRecycle = recycledItems
        documents[documentIndex].pageOrder = oldDocument.pageOrder ?? pages.map(\.id)
        for (position, page) in pages.enumerated() where pageIDs.contains(page.id) {
            recycledItems.append(recycleItem(page, in: documents[documentIndex], at: position, reason: .userDeleted))
        }
        documents[documentIndex].pages.removeAll { pageIDs.contains($0.id) }
        reformatDocument(at: documentIndex)
        do { try saveIndex() }
        catch {
            documents[documentIndex] = oldDocument
            recycledItems = oldRecycle
            throw error
        }
        failedOCRPageIDs.subtract(pageIDs)
        for pageID in pageIDs { ocrTokens.removeValue(forKey: pageID) }
        cancelCloudOCR(pageIDs: pageIDs)
    }

    func restoreItems(_ itemIDs: Set<UUID>) throws {
        guard !persistenceLocked else { throw ScanLibraryError.libraryUnavailable }
        guard !itemIDs.isEmpty else { return }
        let selected = recycledItems.filter { itemIDs.contains($0.id) }
        guard selected.count == itemIDs.count else { throw ScanLibraryError.invalidPageSelection }
        guard selected.allSatisfy({ FileManager.default.fileExists(atPath: imageURL(for: $0.page).path) })
        else { throw ScanLibraryError.missingImage }
        let oldDocuments = documents
        let oldRecycle = recycledItems
        let oldActiveID = activeDocumentID
        var needsOCR: [ScanPage] = []

        for item in selected.sorted(by: { $0.originalIndex < $1.originalIndex }) {
            if !documents.contains(where: { $0.id == item.documentID }) {
                documents.insert(ScanDocument(
                    id: item.documentID, title: item.documentTitle,
                    createdAt: item.documentCreatedAt, pages: [], watermarkText: item.watermarkText,
                    pageOrder: item.documentPageOrder, tags: item.documentTags ?? [],
                    workflow: item.documentWorkflow ?? .textRecognition, isFavorite: item.documentFavorite ?? false
                ), at: 0)
            }
            guard let index = documents.firstIndex(where: { $0.id == item.documentID }) else { continue }
            var page = item.page
            page.autoReviewPending = false
            var order = documents[index].pageOrder ?? documents[index].pages.map(\.id)
            for id in item.documentPageOrder where !order.contains(id) { order.append(id) }
            if !order.contains(page.id) { order.insert(page.id, at: min(item.originalIndex, order.count)) }
            documents[index].pageOrder = order
            if !documents[index].pages.contains(where: { $0.id == page.id }) {
                documents[index].pages.append(page)
                documents[index].pages.sort {
                    (order.firstIndex(of: $0.id) ?? Int.max) < (order.firstIndex(of: $1.id) ?? Int.max)
                }
            }
            if page.recognizedText == nil { needsOCR.append(page) }
        }
        recycledItems.removeAll { itemIDs.contains($0.id) }
        if let first = selected.first { activeDocumentID = first.documentID }
        for id in Set(selected.map(\.documentID)) {
            if let index = documents.firstIndex(where: { $0.id == id }) { reformatDocument(at: index) }
        }
        do { try saveIndex() }
        catch {
            documents = oldDocuments
            recycledItems = oldRecycle
            activeDocumentID = oldActiveID
            throw error
        }
        for page in needsOCR { scheduleOCR(for: page) }
    }

    func permanentlyDeleteItems(_ itemIDs: Set<UUID>) throws {
        guard !persistenceLocked else { throw ScanLibraryError.libraryUnavailable }
        guard !itemIDs.isEmpty else { return }
        let removed = recycledItems.filter { itemIDs.contains($0.id) }
        guard removed.count == itemIDs.count else { throw ScanLibraryError.invalidPageSelection }
        let oldRecycle = recycledItems
        recycledItems.removeAll { itemIDs.contains($0.id) }
        do { try saveIndex() }
        catch {
            recycledItems = oldRecycle
            throw error
        }
        let retained = referencedFileNames()
        let names = Set(removed.flatMap { Array(DocumentArchive.files(for: $0.page)) }).subtracting(retained)
        let files = names.map { pagesURL.appendingPathComponent($0) }
        // Enqueued exports retain their input files until they finish. An item is no
        // longer restorable once this explicit permanent-delete transaction commits.
        exportQueue.addOperation { [weak self] in
            var errors: [String] = []
            for file in files where FileManager.default.fileExists(atPath: file.path) {
                do { try FileManager.default.removeItem(at: file) }
                catch { errors.append(error.localizedDescription) }
            }
            if !errors.isEmpty {
                let message = errors.joined(separator: "；")
                Task { @MainActor [weak self] in
                    self?.lastError = "回收站记录已移除，但部分文件清理失败：\(message)"
                    self?.lastErrorIsOCR = false
                }
            }
        }
    }

    func reprocessOCR() {
        guard !persistenceLocked, let documentIndex = activeIndex else { return }
        let oldDocument = documents[documentIndex]
        var pages: [ScanPage] = []
        for index in documents[documentIndex].pages.indices {
            guard !documents[documentIndex].pages[index].isTextManuallyEdited else { continue }
            documents[documentIndex].pages[index].recognizedText = nil
            documents[documentIndex].pages[index].autoReviewPending = false
            let page = documents[documentIndex].pages[index]
            pages.append(page)
        }
        guard queueIndexSave() else {
            documents[documentIndex] = oldDocument
            return
        }
        for page in pages {
            failedOCRPageIDs.remove(page.id)
            scheduleOCR(for: page)
        }
    }

    func reprocessActiveDocumentOCR() { reprocessOCR() }

    func sourceImage(for page: ScanPage) -> UIImage? {
        let name = page.sourceImageFileName ?? page.imageFileName
        return ImageEditProcessing.sourcePreview(at: pagesURL.appendingPathComponent(name))
    }

    func previewURLs(for page: ScanPage) -> (image: URL, source: URL?) {
        (imageURL(for: page), page.sourceImageFileName.map { pagesURL.appendingPathComponent($0) })
    }

    func enqueueCrop(pageID: UUID, corners: [PagePoint], completion: @escaping (Result<UUID, Error>) -> Void) {
        enqueueImageEdit(pageID: pageID, corners: corners, quarterTurns: nil, filter: nil, completion: completion)
    }

    func enqueueImageAdjustment(pageID: UUID, quarterTurns: Int, filter: PageImageFilter,
                                completion: @escaping (Result<UUID, Error>) -> Void) {
        enqueueImageEdit(pageID: pageID, corners: nil, quarterTurns: quarterTurns, filter: filter, completion: completion)
    }

    private func enqueueImageEdit(pageID: UUID, corners: [PagePoint]?, quarterTurns: Int?, filter: PageImageFilter?,
                                  completion: @escaping (Result<UUID, Error>) -> Void) {
        guard !persistenceLocked, let index = documents.firstIndex(where: { $0.pages.contains { $0.id == pageID } }),
              let oldPage = documents[index].pages.first(where: { $0.id == pageID }) else {
            completion(.failure(ScanLibraryError.invalidPageSelection)); return
        }
        guard (pendingCapturesByDocument[documents[index].id] ?? 0) == 0 else {
            completion(.failure(ScanLibraryError.captureInProgress)); return
        }
        let document = documents[index]
        let originalName = oldPage.sourceImageFileName ?? oldPage.imageFileName
        let originalURL = pagesURL.appendingPathComponent(originalName)
        let sourceIsValid = ImageEditProcessing.sourcePreview(at: originalURL, maximumSide: 32) != nil
        let sourceName = sourceIsValid ? originalName : oldPage.imageFileName
        let sourceURL = pagesURL.appendingPathComponent(sourceName)
        let chosenCorners = corners ?? (sourceIsValid ? oldPage.cropCorners : nil) ?? PagePoint.fullPage
        guard ImageEditProcessing.validCorners(chosenCorners) else {
            completion(.failure(ScanLibraryError.invalidImage)); return
        }
        let turns = quarterTurns ?? oldPage.rotationQuarterTurns ?? 0
        let chosenFilter: PageImageFilter = document.workflow == .documentScan ? .enhanced : (filter ?? oldPage.imageFilter ?? .original)
        pendingCaptureCount += 1
        pendingCapturesByDocument[document.id, default: 0] += 1
        let directory = pagesURL
        let recoveryURL = rootURL.appendingPathComponent("pending-capture-\(UUID().uuidString).json")
        exportQueue.addOperation { [weak self] in
            let result: Result<ScanPage, Error>
            do {
                let image = try ImageEditProcessing.render(sourceURL: sourceURL, corners: chosenCorners,
                                                           quarterTurns: turns, filter: chosenFilter)
                let id = UUID()
                let page = ScanPage(id: id, capturedAt: oldPage.capturedAt, imageFileName: "\(id.uuidString).jpg",
                                    recognizedText: oldPage.isTextManuallyEdited ? oldPage.recognizedText : nil,
                                    isTextManuallyEdited: oldPage.isTextManuallyEdited,
                                    sourceImageFileName: sourceName, cropCorners: chosenCorners,
                                    rotationQuarterTurns: ((turns % 4) + 4) % 4, imageFilter: chosenFilter,
                                    layoutTextEdited: false)
                try JSONEncoder().encode(CaptureRecovery(document: document, pages: [page], replacementPageID: pageID))
                    .write(to: recoveryURL, options: .atomic)
                try CaptureStorage.write(image, as: page, in: directory)
                result = .success(page)
            } catch { result = .failure(error) }
            DispatchQueue.main.sync {
                MainActor.assumeIsolated {
                    guard let self else { completion(.failure(ScanLibraryError.libraryUnavailable)); return }
                    do {
                        let page = try result.get()
                        guard let current = self.documents.firstIndex(where: { $0.id == document.id }) else {
                            throw ScanLibraryError.documentUnavailable
                        }
                        let previousDocuments = self.documents, previousRecycle = self.recycledItems
                        do {
                            try self.insertPreparedPages([page], in: current, replacing: pageID)
                            try self.saveIndex()
                            self.ocrTokens.removeValue(forKey: pageID)
                            self.cancelCloudOCR(pageIDs: [pageID])
                        } catch {
                            self.documents = previousDocuments; self.recycledItems = previousRecycle
                            throw error
                        }
                        try? FileManager.default.removeItem(at: recoveryURL)
                        if page.recognizedText == nil { self.scheduleOCR(for: page) }
                        else { self.automaticallyEnhance(page) }
                        self.completeCapture(.success(page.id), documentID: document.id, completion: completion)
                    } catch {
                        self.completeCapture(.failure(error), documentID: document.id, completion: completion)
                    }
                }
            }
        }
    }

    func updateOCRLine(pageID: UUID, index: Int, text: String) throws {
        guard !persistenceLocked, let doc = documents.firstIndex(where: { $0.pages.contains { $0.id == pageID } }),
              let pageIndex = documents[doc].pages.firstIndex(where: { $0.id == pageID }),
              let analysis = documents[doc].pages[pageIndex].analysis, analysis.lines.indices.contains(index)
        else { throw ScanLibraryError.invalidPageSelection }
        let oldPage = documents[doc].pages[pageIndex]
        var lines = analysis.lines
        lines[index] = OCRTextLine(text: text.trimmingCharacters(in: .whitespacesAndNewlines),
                                  box: lines[index].box, confidence: 1, alternatives: [])
        let updatedText = OCRParagraphFormatter.format(lines)
        documents[doc].pages[pageIndex].analysis = OCRPageAnalysis(
            lines: lines, text: updatedText, rawText: analysis.rawText,
            visualFingerprint: analysis.visualFingerprint, firstParagraphEnd: analysis.firstParagraphEnd, imageSize: analysis.imageSize)
        documents[doc].pages[pageIndex].recognizedText = Self.cleanedText(updatedText, removing: documents[doc].watermarkText)
        documents[doc].pages[pageIndex].isTextManuallyEdited = true
        documents[doc].pages[pageIndex].layoutTextEdited = true
        documents[doc].pages[pageIndex].autoReviewPending = false
        do { try saveIndex() } catch { documents[doc].pages[pageIndex] = oldPage; throw error }
        ocrTokens.removeValue(forKey: pageID)
        ocrRevision &+= 1
    }

    func updateTags(documentID: UUID, tags: [String]) throws {
        guard !persistenceLocked, let index = documents.firstIndex(where: { $0.id == documentID }) else {
            throw ScanLibraryError.documentUnavailable
        }
        let old = documents[index].tags
        var cleaned: [String] = []
        for tag in tags {
            let trimmed = String(tag.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
            if !trimmed.isEmpty && !cleaned.contains(trimmed) { cleaned.append(trimmed) }
            if cleaned.count == 30 { break }
        }
        documents[index].tags = cleaned
        do { try saveIndex() } catch { documents[index].tags = old; throw error }
    }

    func searchDocuments(query: String) -> [ScanDocument] {
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !terms.isEmpty else { return documents }
        return documents.filter { document in
            let text = ([document.title] + document.tags + document.pages.compactMap(\.recognizedText)).joined(separator: "\n")
            return terms.allSatisfy { text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }

    func enqueueImport(urls: [URL], into documentID: UUID? = nil, workflow: ScanWorkflow = .textRecognition,
                       completion: @escaping (Result<ImportSummary, Error>) -> Void) {
        guard !isImporting, pendingCaptureCount == 0, !persistenceLocked else {
            completion(.failure(ScanLibraryError.captureInProgress)); return
        }
        let destinationID = documentID ?? createDocument(workflow: workflow)
        guard let document = documents.first(where: { $0.id == destinationID }) else {
            completion(.failure(ScanLibraryError.documentUnavailable)); return
        }
        isImporting = true; operationProgress = 0; operationMessage = "正在导入"
        pendingCaptureCount += 1
        pendingCapturesByDocument[destinationID, default: 0] += 1
        let directory = pagesURL, recoveryDirectory = rootURL
        storageQueue.addOperation { [weak self] in
            let result: Result<ImportSummary, Error>
            do {
                let summary = try ImportProcessing.process(urls: urls, onImage: { image, _ in
                    guard let data = image.jpegData(compressionQuality: 0.95) else { throw ScanLibraryError.invalidImage }
                    let payload = ScanCapturePayload(originalData: data, originalImage: image, croppedImage: image,
                                                     greenCorners: PagePoint.fullPage, splitSpread: false)
                    let recoveryURL = recoveryDirectory.appendingPathComponent("pending-capture-\(UUID().uuidString).json")
                    let capture = try CaptureStorage.prepare(payload, in: directory, document: document,
                                                              recoveryURL: recoveryURL, automaticReview: false)
                    try DispatchQueue.main.sync {
                        try MainActor.assumeIsolated {
                            guard let self, let index = self.documents.firstIndex(where: { $0.id == destinationID }) else {
                                throw ScanLibraryError.documentUnavailable
                            }
                            try self.insertPreparedPages(capture.pages, in: index, replacing: nil)
                            try self.saveIndex()
                            try? FileManager.default.removeItem(at: recoveryURL)
                            for page in capture.pages { self.scheduleOCR(for: page) }
                        }
                    }
                }, progress: { fraction, message in
                    DispatchQueue.main.sync {
                        MainActor.assumeIsolated {
                            self?.operationProgress = fraction; self?.operationMessage = message
                        }
                    }
                })
                result = .success(summary)
            } catch { result = .failure(error) }
            DispatchQueue.main.sync {
                MainActor.assumeIsolated {
                    guard let self else { completion(result); return }
                    self.isImporting = false; self.operationProgress = 1
                    self.operationMessage = "导入完成"
                    self.completeCapture(result, documentID: destinationID, completion: completion)
                }
            }
        }
    }

    func enqueueDocumentBackup(documentID: UUID, completion: @escaping (Result<URL, Error>) -> Void) {
        guard !isImporting, pendingCaptureCount == 0 else {
            completion(.failure(ScanLibraryError.captureInProgress)); return
        }
        guard let document = documents.first(where: { $0.id == documentID }) else {
            completion(.failure(ScanLibraryError.documentUnavailable)); return
        }
        let recycled = recycledItems.filter { $0.documentID == documentID }
        let directory = pagesURL
        let destination = exportFileURL(for: document, extension: "pageflowbackup")
        isImporting = true; operationProgress = 0; operationMessage = "正在备份原图和文字"
        exportQueue.addOperation { [weak self] in
            let result: Result<URL, Error>
            do {
                try DocumentArchive.write(document: document, recycledItems: recycled, pagesURL: directory, to: destination)
                result = .success(destination)
            } catch { result = .failure(error) }
            DispatchQueue.main.sync {
                MainActor.assumeIsolated {
                    self?.isImporting = false; self?.operationProgress = 1; self?.operationMessage = "备份完成"
                    completion(result)
                }
            }
        }
    }

    func enqueueRestoreBackup(from source: URL, completion: @escaping (Result<UUID, Error>) -> Void) {
        guard !isImporting, pendingCaptureCount == 0, !persistenceLocked else {
            completion(.failure(ScanLibraryError.captureInProgress)); return
        }
        isImporting = true; operationProgress = 0; operationMessage = "正在验证和恢复备份"
        let root = rootURL, directory = pagesURL
        let staging = root.appendingPathComponent("restore-staging-\(UUID().uuidString)", isDirectory: true)
        let recoveryURL = root.appendingPathComponent("pending-capture-\(UUID().uuidString).json")
        exportQueue.addOperation { [weak self] in
            let result: Result<(ScanDocument, [RecycledScanItem]), Error>
            do {
                let package = try DocumentArchive.read(from: source, into: staging)
                let restored = try Self.remapBackup(package)
                try JSONEncoder().encode(CaptureRecovery(document: restored.document, pages: restored.document.pages,
                                                         recycledItems: restored.recycled,
                                                         stagingDirectory: staging.lastPathComponent,
                                                         assetMappings: restored.files))
                    .write(to: recoveryURL, options: .atomic)
                for (old, new) in restored.files {
                    try FileManager.default.copyItem(at: staging.appendingPathComponent(old), to: directory.appendingPathComponent(new))
                }
                result = .success((restored.document, restored.recycled))
            } catch {
                if !FileManager.default.fileExists(atPath: recoveryURL.path) { try? FileManager.default.removeItem(at: staging) }
                result = .failure(error)
            }
            DispatchQueue.main.sync {
                MainActor.assumeIsolated {
                    guard let self else { completion(.failure(ScanLibraryError.libraryUnavailable)); return }
                    defer { self.isImporting = false; self.operationProgress = 1 }
                    do {
                        let (document, recycled) = try result.get()
                        let previousDocuments = self.documents, previousRecycle = self.recycledItems
                        let previousActive = self.activeDocumentID
                        self.documents.insert(document, at: 0); self.recycledItems.append(contentsOf: recycled)
                        self.activeDocumentID = document.id
                        do { try self.saveIndex() } catch {
                            self.documents = previousDocuments; self.recycledItems = previousRecycle
                            self.activeDocumentID = previousActive; throw error
                        }
                        try? FileManager.default.removeItem(at: recoveryURL)
                        try? FileManager.default.removeItem(at: staging)
                        for page in document.pages where page.recognizedText == nil { self.scheduleOCR(for: page) }
                        self.operationMessage = "已恢复为新任务"
                        completion(.success(document.id))
                    } catch {
                        self.operationMessage = "恢复未完成，原任务未被覆盖"
                        completion(.failure(error))
                    }
                }
            }
        }
    }

    nonisolated private static func remapBackup(_ package: DocumentArchive.Package)
        throws -> (document: ScanDocument, recycled: [RecycledScanItem], files: [String: String]) {
        let manifest = package.manifest
        let allPages = manifest.document.pages + manifest.recycledItems.map(\.page)
        let pageIDs = Dictionary(uniqueKeysWithValues: allPages.map { ($0.id, UUID()) })
        var files = Dictionary(uniqueKeysWithValues: manifest.assets.map { ($0.name, "restored-\(UUID().uuidString).jpg") })
        for page in allPages {
            let thumbnail = (page.imageFileName as NSString).deletingPathExtension + "-thumb.jpg"
            if files[thumbnail] != nil, let newImage = files[page.imageFileName] {
                files[thumbnail] = (newImage as NSString).deletingPathExtension + "-thumb.jpg"
            }
        }
        func mapped(_ page: ScanPage) -> ScanPage {
            ScanPage(id: pageIDs[page.id]!, capturedAt: page.capturedAt, imageFileName: files[page.imageFileName]!,
                     recognizedText: page.recognizedText, analysis: page.analysis,
                     isTextManuallyEdited: page.isTextManuallyEdited, autoReviewPending: false,
                     sourceImageFileName: page.sourceImageFileName.flatMap { files[$0] }, cropCorners: page.cropCorners,
                     rotationQuarterTurns: page.rotationQuarterTurns, imageFilter: page.imageFilter,
                     layoutTextEdited: page.layoutTextEdited, enhancedOCR: page.enhancedOCR, oxrOCR: page.oxrOCR)
        }
        let id = UUID()
        var order = (manifest.document.pageOrder ?? allPages.map(\.id)).compactMap { pageIDs[$0] }
        for value in allPages.compactMap({ pageIDs[$0.id] }) where !order.contains(value) { order.append(value) }
        let document = ScanDocument(id: id, title: manifest.document.title + " · 恢复", createdAt: manifest.document.createdAt,
                                    pages: manifest.document.pages.map(mapped), watermarkText: manifest.document.watermarkText,
                                    pageOrder: order, tags: manifest.document.tags, workflow: manifest.document.workflow,
                                    isFavorite: manifest.document.isFavorite)
        let recycled = manifest.recycledItems.map { item in
            RecycledScanItem(id: UUID(), page: mapped(item.page), documentID: id, documentTitle: document.title,
                             originalIndex: item.originalIndex, deletedAt: item.deletedAt, reason: item.reason,
                             documentCreatedAt: document.createdAt, watermarkText: item.watermarkText,
                             documentPageOrder: order, documentTags: document.tags,
                             documentWorkflow: item.documentWorkflow, documentFavorite: item.documentFavorite)
        }
        return (document, recycled, files)
    }

    func updateRecognizedText(_ text: String, for pageID: UUID) {
        guard !persistenceLocked,
              let documentIndex = activeIndex,
              let pageIndex = documents[documentIndex].pages.firstIndex(where: { $0.id == pageID }),
              documents[documentIndex].pages[pageIndex].recognizedText != nil
        else { return }
        let oldPage = documents[documentIndex].pages[pageIndex]
        documents[documentIndex].pages[pageIndex].recognizedText = text
        documents[documentIndex].pages[pageIndex].isTextManuallyEdited = true
        documents[documentIndex].pages[pageIndex].layoutTextEdited = false
        documents[documentIndex].pages[pageIndex].autoReviewPending = false
        guard queueIndexSave() else {
            documents[documentIndex].pages[pageIndex] = oldPage
            return
        }
        ocrTokens.removeValue(forKey: pageID)
        failedOCRPageIDs.remove(pageID)
    }

    func retryOCR(for pageID: UUID, replacingManualText: Bool = false) {
        guard !persistenceLocked,
              let documentIndex = activeIndex,
              let pageIndex = documents[documentIndex].pages.firstIndex(where: { $0.id == pageID })
        else { return }
        guard replacingManualText || !documents[documentIndex].pages[pageIndex].isTextManuallyEdited else {
            lastError = "此页文字经过手动编辑，已保留编辑结果。"
            lastErrorIsOCR = true
            return
        }
        let oldPage = documents[documentIndex].pages[pageIndex]
        documents[documentIndex].pages[pageIndex].isTextManuallyEdited = false
        documents[documentIndex].pages[pageIndex].layoutTextEdited = false
        documents[documentIndex].pages[pageIndex].recognizedText = nil
        documents[documentIndex].pages[pageIndex].autoReviewPending = false
        guard queueIndexSave() else {
            documents[documentIndex].pages[pageIndex] = oldPage
            return
        }
        failedOCRPageIDs.remove(pageID)
        scheduleOCR(for: documents[documentIndex].pages[pageIndex])
    }

    func removeWatermarkText(_ phrase: String) {
        let watermark = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !persistenceLocked, !watermark.isEmpty, let documentIndex = activeIndex else { return }
        let oldDocument = documents[documentIndex]
        documents[documentIndex].watermarkText = watermark
        for pageIndex in documents[documentIndex].pages.indices {
            guard let text = documents[documentIndex].pages[pageIndex].recognizedText else { continue }
            documents[documentIndex].pages[pageIndex].recognizedText =
                Self.cleanedText(text, removing: watermark)
        }
        if !queueIndexSave() { documents[documentIndex] = oldDocument }
    }

    func clearWatermarkText() {
        guard !persistenceLocked, let documentIndex = activeIndex else { return }
        let oldDocument = documents[documentIndex]
        documents[documentIndex].watermarkText = nil
        reformatDocument(at: documentIndex)
        if !queueIndexSave() { documents[documentIndex] = oldDocument }
    }

    func movePages(fromOffsets offsets: IndexSet, toOffset destination: Int) throws {
        guard !persistenceLocked else { throw ScanLibraryError.libraryUnavailable }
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
        let oldDocument = documents[documentIndex]
        let activeIDs = Set(pages.map(\.id))
        var reordered = pages.makeIterator()
        let order = (oldDocument.pageOrder ?? oldDocument.pages.map(\.id)).map { id in
            activeIDs.contains(id) ? (reordered.next()?.id ?? id) : id
        }
        documents[documentIndex].pages = pages
        documents[documentIndex].pageOrder = order
        do { try saveIndex() }
        catch {
            documents[documentIndex] = oldDocument
            throw error
        }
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
            _ = try textForExport(in: document)
            try LayoutTextExporter.renderPDF(
                LayoutTextExporter.snapshot(document, pagesURL: pagesURL), paper: paper, to: destination
            )
        case .originalImage:
            try PDFExporter.renderImages(document, paper: paper, pagesURL: pagesURL, to: destination)
        }
        return destination
    }

    func exportSnapshot(range: ClosedRange<Int>?, name: String?) throws -> ScanDocument {
        guard var document = activeDocument else { throw ScanLibraryError.noActiveDocument }
        guard !document.pages.isEmpty else { throw ScanLibraryError.emptyDocument }
        if let range {
            guard range.lowerBound >= 1, range.upperBound <= document.pages.count else {
                throw ScanLibraryError.invalidPageSelection
            }
            document.pages = Array(document.pages[(range.lowerBound - 1)..<range.upperBound])
            document.pageOrder = document.pages.map(\.id)
        }
        if let title = name?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty { document.title = title }
        return document
    }

    func enqueuePDFExport(
        paper: PDFPaper,
        content: PDFContent = .text,
        range: ClosedRange<Int>? = nil, name: String? = nil,
        completion: @escaping (Result<URL, Error>) -> Void
    ) {
        guard pendingCaptureCount == 0 else {
            completion(.failure(ScanLibraryError.captureInProgress))
            return
        }
        let document: ScanDocument
        do { document = try exportSnapshot(range: range, name: name) }
        catch { completion(.failure(error)); return }
        let textLayout: [PageTextLayout]
        if content == .text {
            do {
                _ = try textForExport(in: document)
                textLayout = LayoutTextExporter.snapshot(document, pagesURL: pagesURL)
            }
            catch {
                completion(.failure(error))
                return
            }
        } else {
            textLayout = []
        }

        let pagesURL = pagesURL
        let destination = exportFileURL(for: document, extension: "pdf")
        exportQueue.addOperation {
            let result: Result<URL, Error>
            do {
                switch content {
                case .text:
                    try LayoutTextExporter.renderPDF(textLayout, paper: paper, to: destination)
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

    func enqueueImageWordExport(range: ClosedRange<Int>? = nil, name: String? = nil,
                                completion: @escaping (Result<URL, Error>) -> Void) {
        guard pendingCaptureCount == 0 else { completion(.failure(ScanLibraryError.captureInProgress)); return }
        let document: ScanDocument
        do { document = try exportSnapshot(range: range, name: name) }
        catch { completion(.failure(error)); return }
        let directory = pagesURL
        let destination = exportFileURL(for: document, extension: "docx")
        exportQueue.addOperation {
            let result: Result<URL, Error>
            do {
                try ImageWordExporter.write(document, pagesURL: directory, to: destination)
                result = .success(destination)
            } catch { result = .failure(error) }
            DispatchQueue.main.sync { MainActor.assumeIsolated { completion(result) } }
        }
    }

    func enqueueStitchedImageExport(completion: @escaping (Result<[URL], Error>) -> Void) {
        enqueueImagesExport(stitched: true, completion: completion)
    }

    func enqueuePageImagesExport(completion: @escaping (Result<[URL], Error>) -> Void) {
        enqueueImagesExport(stitched: false, completion: completion)
    }

    private func enqueueImagesExport(stitched: Bool, completion: @escaping (Result<[URL], Error>) -> Void) {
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
        let pagesURL = pagesURL
        let destination = exportFileURL(for: document, extension: "jpg")
        exportQueue.addOperation {
            let result: Result<[URL], Error>
            do {
                result = .success(try PageImageExporter.export(
                    document, pagesURL: pagesURL, stitched: stitched, destination: destination
                ))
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

        let body = LayoutTextExporter.plainText(LayoutTextExporter.snapshot(document, pagesURL: pagesURL))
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
        // Successfully recognized blank/fully filtered pages still have a place in
        // the scan's page sequence and must remain blank pages in layout exports.
        return text
    }

    private var activeIndex: Int? {
        documents.firstIndex { $0.id == activeDocumentID }
    }

    private func defaultTitle(at date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return "扫描 \(formatter.string(from: date))"
    }

    private func newDocument(id: UUID = UUID()) -> ScanDocument {
        let now = Date()
        return ScanDocument(
            id: id,
            title: defaultTitle(at: now),
            createdAt: now,
            pages: [],
            watermarkText: nil
        )
    }

    private func completeCapture<Value>(
        _ result: Result<Value, Error>,
        documentID: UUID,
        completion: (Result<Value, Error>) -> Void
    ) {
        pendingCaptureCount -= 1
        pendingCapturesByDocument[documentID] = max(0, (pendingCapturesByDocument[documentID] ?? 1) - 1)
        if case .failure(let error) = result {
            lastError = "保存扫描页失败：\(error.localizedDescription)"
            lastErrorIsOCR = false
        }
        completion(result)
    }

    private func insertPreparedPages(_ pages: [ScanPage], in documentIndex: Int, replacing pageID: UUID?) throws {
        let old = documents[documentIndex]
        var order = old.pageOrder ?? old.pages.map(\.id)
        if let pageID {
            guard pages.count == 1, let position = old.pages.firstIndex(where: { $0.id == pageID }) else {
                throw ScanLibraryError.invalidPageSelection
            }
            recycledItems.append(recycleItem(old.pages[position], in: old, at: position, reason: .replaced))
            documents[documentIndex].pages.replaceSubrange(position...position, with: pages)
            let slot = order.firstIndex(of: pageID) ?? min(position, order.count)
            order.insert(contentsOf: pages.map(\.id), at: min(slot + 1, order.count))
        } else {
            documents[documentIndex].pages.append(contentsOf: pages)
            order.append(contentsOf: pages.map(\.id))
        }
        documents[documentIndex].pageOrder = order
    }

    private func encodedIndex() throws -> Data {
        guard !persistenceLocked else { throw ScanLibraryError.libraryUnavailable }
        return try JSONEncoder().encode(
            LibraryIndex(documents: documents, activeDocumentID: activeDocumentID, recycledItems: recycledItems)
        )
    }

    private func saveIndex() throws {
        // All index commits occur on MainActor, including completed background captures.
        // This keeps each atomic snapshot ordered with edits, restores and deletions.
        try encodedIndex().write(to: indexURL, options: .atomic)
        let pageIDs = Set(documents.flatMap(\.pages).map(\.id) + recycledItems.map { $0.page.id })
        let pending = (try? FileManager.default.contentsOfDirectory(
            at: rootURL, includingPropertiesForKeys: nil
        ))?.filter { $0.lastPathComponent.hasPrefix("pending-capture-") && $0.pathExtension == "json" } ?? []
        for url in pending {
            guard let data = try? Data(contentsOf: url),
                  let manifest = try? JSONDecoder().decode(CaptureRecovery.self, from: data)
            else { continue }
            let expected = manifest.pages.map(\.id) + (manifest.recycledItems ?? []).map { $0.page.id }
            guard !expected.isEmpty ? expected.allSatisfy({ pageIDs.contains($0) }) :
                    (manifest.sourceFallback == nil && manifest.stagingDirectory != nil && documents.contains { $0.id == manifest.document.id })
            else { continue }
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func referencedFileNames() -> Set<String> {
        var names = Set((documents.flatMap(\.pages) + recycledItems.map(\.page))
            .flatMap { Array(DocumentArchive.files(for: $0)) })
        let journals = (try? FileManager.default.contentsOfDirectory(at: rootURL, includingPropertiesForKeys: nil)) ?? []
        for url in journals where url.lastPathComponent.hasPrefix("pending-capture-") && url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url),
                  let recovery = try? JSONDecoder().decode(CaptureRecovery.self, from: data) else { continue }
            let pages = recovery.pages + (recovery.sourceFallback.map { [$0] } ?? []) + (recovery.recycledItems ?? []).map(\.page)
            names.formUnion(pages.flatMap { Array(DocumentArchive.files(for: $0)) })
            names.formUnion(recovery.assetMappings?.values.map { $0 } ?? [])
        }
        return names
    }

    @discardableResult
    private func queueIndexSave() -> Bool {
        guard !persistenceLocked else { return false }
        do {
            try saveIndex()
            return true
        }
        catch {
            lastError = "无法保存扫描资料库：\(error.localizedDescription)"
            lastErrorIsOCR = false
            return false
        }
    }

    private func recycleItem(_ page: ScanPage, in document: ScanDocument, at index: Int,
                             reason: RecycleReason) -> RecycledScanItem {
        RecycledScanItem(
            id: UUID(), page: page, documentID: document.id, documentTitle: document.title,
            originalIndex: (document.pageOrder ?? document.pages.map(\.id)).firstIndex(of: page.id) ?? index,
            deletedAt: Date(), reason: reason,
            documentCreatedAt: document.createdAt, watermarkText: document.watermarkText,
            documentPageOrder: document.pageOrder ?? document.pages.map(\.id), documentTags: document.tags,
            documentWorkflow: document.workflow, documentFavorite: document.isFavorite
        )
    }

    var pendingCloudOCRCount: Int { cloudOCRStates.values.filter(\.isPending).count }

    func enhancePages(_ pageIDs: Set<UUID>, replacingResults: Bool = false) throws {
        let pages = activePages.filter { pageIDs.contains($0.id) }
        guard !pages.isEmpty, pages.count == pageIDs.count else { throw ScanLibraryError.invalidPageSelection }
        try enqueueCloudOCR(pages, replacingResults: replacingResults)
    }

    func cancelCloudOCR(pageIDs: Set<UUID>? = nil) {
        let ids = pageIDs ?? Set(cloudOCRStates.keys)
        cloudQueue.removeAll { ids.contains($0.pageID) }
        for id in ids { cloudTokens.removeValue(forKey: id); cloudOCRStates.removeValue(forKey: id) }
        if let activeCloudPageID, ids.contains(activeCloudPageID) { cloudRequest?.cancel() }
    }

    private func enqueueCloudOCR(_ pages: [ScanPage], replacingResults: Bool) throws {
        guard !persistenceLocked else { throw ScanLibraryError.libraryUnavailable }
        guard cloudSettings.uploadAuthorized else { throw MiniCPMError.consentRequired }
        guard cloudSettings.isReady else { throw MiniCPMError.missingKey }
        let candidates = pages.filter {
            cloudOCRStates[$0.id]?.isPending != true && (replacingResults || $0.enhancement(for: cloudSettings.region) == nil)
        }
        guard pendingCloudOCRCount + candidates.count <= 100 else { throw MiniCPMError.queueFull }
        for page in candidates {
            let token = UUID()
            cloudTokens[page.id] = token
            cloudOCRStates[page.id] = .queued
            cloudQueue.append(CloudOCRJob(pageID: page.id, imageFileName: page.imageFileName,
                                          region: cloudSettings.region, token: token))
        }
        startCloudWorker()
    }

    private func automaticallyEnhance(_ page: ScanPage) {
        guard cloudSettings.automaticallyEnhance, cloudSettings.uploadAuthorized,
              page.enhancement(for: cloudSettings.region) == nil else { return }
        do { try enqueueCloudOCR([page], replacingResults: false) }
        catch { cloudOCRStates[page.id] = .failed(error.localizedDescription) }
    }

    private func startCloudWorker() {
        guard cloudWorker == nil, !cloudQueue.isEmpty else { return }
        cloudWorker = Task { [weak self] in
            guard let self else { return }
            while !self.cloudQueue.isEmpty {
                let job = self.cloudQueue.removeFirst()
                guard self.cloudTokens[job.pageID] == job.token else { continue }
                guard self.cloudSettings.uploadAuthorized, job.region == self.cloudSettings.region,
                      let page = self.documents.lazy.flatMap(\.pages).first(where: { $0.id == job.pageID }),
                      page.imageFileName == job.imageFileName else {
                    self.cloudTokens.removeValue(forKey: job.pageID)
                    self.cloudOCRStates.removeValue(forKey: job.pageID)
                    continue
                }
                self.activeCloudPageID = job.pageID
                self.cloudOCRStates[job.pageID] = .recognizing
                let client = self.cloudClient
                let url = self.imageURL(for: page)
                let key = self.cloudSettings.apiKey(for: job.region) ?? ""
                let request = Task { try await client.recognize(imageURL: url, region: job.region, apiKey: key) }
                self.cloudRequest = request
                do {
                    let result = try await request.value
                    self.finishCloudOCR(result, job: job)
                } catch {
                    if self.cloudTokens[job.pageID] == job.token {
                        self.cloudTokens.removeValue(forKey: job.pageID)
                        self.cloudOCRStates[job.pageID] = .failed(error is CancellationError ? "增强识别已取消" : error.localizedDescription)
                    }
                }
                self.cloudRequest = nil
                self.activeCloudPageID = nil
            }
            self.cloudWorker = nil
        }
    }

    private func finishCloudOCR(_ result: MiniCPMResult, job: CloudOCRJob) {
        guard cloudTokens[job.pageID] == job.token else { return }
        cloudTokens.removeValue(forKey: job.pageID)
        cloudOCRStates.removeValue(forKey: job.pageID)
        guard cloudSettings.uploadAuthorized, job.region == cloudSettings.region,
              let doc = documents.firstIndex(where: { $0.pages.contains { $0.id == job.pageID } }),
              let page = documents[doc].pages.firstIndex(where: { $0.id == job.pageID }),
              documents[doc].pages[page].imageFileName == job.imageFileName else { return }
        let previous = documents[doc].pages[page].enhancement(for: job.region)
        documents[doc].pages[page].setEnhancement(result, for: job.region)
        do { try saveIndex() }
        catch {
            documents[doc].pages[page].setEnhancement(previous, for: job.region)
            cloudOCRStates[job.pageID] = .failed("无法保存增强结果，请检查手机存储空间。")
        }
    }

    func enqueueEnhancedExport(pageIDs: Set<UUID>? = nil, format: CloudOCRExportFormat,
                               completion: @escaping (Result<URL, Error>) -> Void) {
        guard let document = activeDocument else { completion(.failure(ScanLibraryError.noActiveDocument)); return }
        let selected = document.pages.enumerated().filter { pageIDs?.contains($0.element.id) ?? true }
        guard !selected.isEmpty else { completion(.failure(ScanLibraryError.emptyDocument)); return }
        if let pageIDs, selected.count != pageIDs.count {
            completion(.failure(ScanLibraryError.invalidPageSelection)); return
        }
        guard selected.allSatisfy({ $0.element.enhancement(for: cloudSettings.region) != nil }) else {
            completion(.failure(MiniCPMError.incompleteDocument)); return
        }
        let pages = selected.compactMap { item -> CloudOCRExportPage? in
            item.element.enhancement(for: cloudSettings.region).map { CloudOCRExportPage(pageNumber: item.offset + 1, result: $0) }
        }
        let destination = exportFileURL(for: document, extension: format.fileExtension)
        let title = document.title
        Task {
            let result: Result<URL, Error>
            do {
                try await CloudOCRExporter.write(pages, title: title, format: format, to: destination)
                result = .success(destination)
            } catch { result = .failure(error) }
            completion(result)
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
        guard documents.first(where: { $0.pages.contains(where: { $0.id == page.id }) })?.workflow != .documentScan else { return }
        let pageURL = imageURL(for: page)
        let pageID = page.id
        let engine = LocalOCREngine.current
        let token = UUID()
        ocrTokens[pageID] = token
        ocrQueue.addOperation { [weak self] in
            let result: OCRResult
            do {
                let analysis = try TextRecognition.analyze(at: pageURL, engine: engine)
                let obstructed = page.autoReviewPending && PageOcclusionDetector.hasCentralHand(at: pageURL, analysis: analysis)
                result = .success(analysis, obstructed: obstructed)
            } catch {
                result = .failure(error.localizedDescription)
            }
            Task { @MainActor [weak self] in
                self?.finishOCR(result, for: pageID, token: token)
            }
        }
    }

    private func finishOCR(_ result: OCRResult, for pageID: UUID, token: UUID) {
        guard ocrTokens[pageID] == token,
              let documentIndex = documents.firstIndex(where: { document in
            document.pages.contains { $0.id == pageID }
        }), let pageIndex = documents[documentIndex].pages.firstIndex(where: { $0.id == pageID }),
              documents[documentIndex].pages[pageIndex].recognizedText == nil,
              !documents[documentIndex].pages[pageIndex].isTextManuallyEdited
        else { return }
        ocrTokens.removeValue(forKey: pageID)

        switch result {
        case .success(let analysis, let obstructed):
            let shouldReview = documents[documentIndex].pages[pageIndex].autoReviewPending
            documents[documentIndex].pages[pageIndex].analysis = analysis
            documents[documentIndex].pages[pageIndex].autoReviewPending = false
            documents[documentIndex].pages[pageIndex].recognizedText = Self.cleanedText(
                analysis.text, removing: documents[documentIndex].watermarkText
            )
            failedOCRPageIDs.remove(pageID)
            let previous = documents[documentIndex].pages.prefix(pageIndex).suffix(2).compactMap(\.analysis)
            let duplicate = shouldReview && previous.contains {
                PageDuplicateDetector.isRecentDuplicate(analysis, of: $0) ||
                PageDuplicateDetector.isDuplicate(analysis, of: $0)
            }
            if shouldReview && (duplicate || obstructed) {
                let document = documents[documentIndex]
                let page = document.pages[pageIndex]
                recycledItems.append(recycleItem(page, in: document, at: pageIndex,
                                                reason: obstructed ? .obstructed : .duplicate))
                documents[documentIndex].pages.remove(at: pageIndex)
                cancelCloudOCR(pageIDs: [pageID])
            }
            reformatDocument(at: documentIndex)
            queueIndexSave()
            if let page = documents[documentIndex].pages.first(where: { $0.id == pageID }) {
                automaticallyEnhance(page)
            }
        case .failure(let message):
            failedOCRPageIDs.insert(pageID)
            lastError = "第 \(pageIndex + 1) 页文字识别失败：\(message)"
            lastErrorIsOCR = true
            if let page = documents[documentIndex].pages.first(where: { $0.id == pageID }) {
                automaticallyEnhance(page)
            }
        }
        ocrRevision &+= 1
    }

    private func reformatDocument(at documentIndex: Int) {
        let repeated = MarginalTextDetector.repeatedTexts(in: documents[documentIndex].pages.compactMap(\.analysis))
        for index in documents[documentIndex].pages.indices {
            let page = documents[documentIndex].pages[index]
            guard !page.isTextManuallyEdited, page.recognizedText != nil, let analysis = page.analysis else { continue }
            documents[documentIndex].pages[index].recognizedText = Self.cleanedText(
                OCRParagraphFormatter.format(analysis.lines, repeatedMarginalTexts: repeated),
                removing: documents[documentIndex].watermarkText
            )
        }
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
    let recycledItems: [RecycledScanItem]

    init(documents: [ScanDocument], activeDocumentID: UUID?, recycledItems: [RecycledScanItem]) {
        self.documents = documents
        self.activeDocumentID = activeDocumentID
        self.recycledItems = recycledItems
    }

    private enum CodingKeys: String, CodingKey { case documents, activeDocumentID, recycledItems }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        documents = try values.decode([ScanDocument].self, forKey: .documents)
        activeDocumentID = try values.decodeIfPresent(UUID.self, forKey: .activeDocumentID)
        recycledItems = try values.decodeIfPresent([RecycledScanItem].self, forKey: .recycledItems) ?? []
    }
}

private enum OCRResult: Sendable {
    case success(OCRPageAnalysis, obstructed: Bool)
    case failure(String)
}

private struct CaptureRecovery: Codable {
    let document: ScanDocument
    let pages: [ScanPage]
    let replacementPageID: UUID?
    let sourceFallback: ScanPage?
    let recycledItems: [RecycledScanItem]?
    let stagingDirectory: String?
    let assetMappings: [String: String]?

    init(document: ScanDocument, pages: [ScanPage], replacementPageID: UUID? = nil,
         sourceFallback: ScanPage? = nil, recycledItems: [RecycledScanItem]? = nil,
         stagingDirectory: String? = nil, assetMappings: [String: String]? = nil) {
        var metadata = document
        metadata.pages = []
        self.document = metadata
        self.pages = pages
        self.replacementPageID = replacementPageID
        self.sourceFallback = sourceFallback
        self.recycledItems = recycledItems
        self.stagingDirectory = stagingDirectory
        self.assetMappings = assetMappings
    }
}

// Hand pose is only a conservative quality hint. Edge fingers holding a book,
// low OCR confidence and blank pages alone are never treated as obstruction.
private enum PageOcclusionDetector {
    static func hasCentralHand(at url: URL, analysis: OCRPageAnalysis) -> Bool {
        guard analysis.lines.count >= 4 else { return false }
        let request = VNDetectHumanHandPoseRequest()
        request.maximumHandCount = 2
        guard (try? VNImageRequestHandler(url: url, options: [:]).perform([request])) != nil else { return false }
        let central = CGRect(x: 0.2, y: 0.18, width: 0.6, height: 0.64)
        for hand in request.results ?? [] {
            guard let points = try? hand.recognizedPoints(.all) else { continue }
            let confident = points.values.filter { $0.confidence >= 0.65 }.map(\.location)
            let inside = confident.filter { central.contains($0) }
            guard inside.count >= 7, confident.count >= 10,
                  let minX = inside.map(\.x).min(), let maxX = inside.map(\.x).max(),
                  let minY = inside.map(\.y).min(), let maxY = inside.map(\.y).max()
            else { continue }
            let handBox = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            guard handBox.width * handBox.height > 0.035 else { continue }
            let overlapping = analysis.lines.filter { $0.box.intersects(handBox) }
            if overlapping.count >= 3 { return true }
        }
        return false
    }
}

private struct PreparedCapture {
    let pages: [ScanPage]
    let warning: String?
}

private enum CaptureStorage {
    static func write(_ image: UIImage, as page: ScanPage, in directory: URL) throws {
        guard let data = image.jpegData(compressionQuality: 0.93),
              let thumbnail = makeThumbnail(image)?.jpegData(compressionQuality: 0.78) else {
            throw ScanLibraryError.invalidImage
        }
        try data.write(to: directory.appendingPathComponent(page.imageFileName), options: .atomic)
        let name = (page.imageFileName as NSString).deletingPathExtension + "-thumb.jpg"
        try thumbnail.write(to: directory.appendingPathComponent(name), options: .atomic)
    }
    static func prepare(_ payload: ScanCapturePayload, in directory: URL,
                        document: ScanDocument, recoveryURL: URL, replacing: UUID? = nil,
                        automaticReview: Bool = true) throws -> PreparedCapture {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let sourceName = "source-\(UUID().uuidString).jpg"
        let fallback = ScanPage(id: UUID(), capturedAt: Date(), imageFileName: sourceName, recognizedText: nil,
                                sourceImageFileName: sourceName, cropCorners: PagePoint.fullPage)
        try JSONEncoder().encode(CaptureRecovery(document: document, pages: [], replacementPageID: replacing,
                                                 sourceFallback: fallback))
            .write(to: recoveryURL, options: .atomic)
        try payload.originalData.write(to: directory.appendingPathComponent(sourceName), options: .atomic)
        if document.workflow == .documentScan {
            // File scans retain the selected camera region without OCR-driven trimming or splitting.
            let id = UUID()
            let page = ScanPage(id: id, capturedAt: Date(), imageFileName: "\(id.uuidString).jpg",
                                recognizedText: nil, sourceImageFileName: sourceName,
                                cropCorners: payload.greenCorners, imageFilter: .enhanced)
            try JSONEncoder().encode(CaptureRecovery(document: document, pages: [page], replacementPageID: replacing,
                                                     sourceFallback: fallback))
                .write(to: recoveryURL, options: .atomic)
            let image = try ImageEditProcessing.render(sourceURL: directory.appendingPathComponent(sourceName),
                                                       corners: payload.greenCorners, quarterTurns: 0, filter: .enhanced)
            try write(image, as: page, in: directory)
            return PreparedCapture(pages: [page], warning: nil)
        }
        let images = try PageImageProcessor.prepareWithRegions(payload.croppedImage, splitSpread: replacing == nil && payload.splitSpread)
        var pages: [ScanPage] = []

        do {
            for prepared in images {
                try autoreleasepool {
                    let image = prepared.image
                    guard let imageData = image.jpegData(compressionQuality: 0.93),
                          let thumbnailData = makeThumbnail(image)?.jpegData(compressionQuality: 0.78)
                    else { throw ScanLibraryError.invalidImage }

                    let id = UUID()
                    let page = ScanPage(
                        id: id, capturedAt: Date(),
                        imageFileName: "\(id.uuidString).jpg", recognizedText: nil,
                        autoReviewPending: automaticReview && replacing == nil,
                        sourceImageFileName: sourceName,
                        cropCorners: PageImageProcessor.sourceCorners(for: prepared.cornersInInput, in: payload.greenCorners)
                    )
                    let fullURL = directory.appendingPathComponent(page.imageFileName)
                    let smallURL = directory.appendingPathComponent("\(id.uuidString)-thumb.jpg")
                    // Record the intended page before its first durable image write.
                    // Startup ignores not-yet-written images and recovers all completed
                    // originals after interruption, even if a later thumbnail fails.
                    let recovery = CaptureRecovery(document: document, pages: pages + [page],
                                                   replacementPageID: replacing, sourceFallback: fallback)
                    try JSONEncoder().encode(recovery).write(to: recoveryURL, options: .atomic)
                    try imageData.write(to: fullURL, options: .atomic)
                    pages.append(page)
                    try thumbnailData.write(to: smallURL, options: .atomic)
                }
            }
        } catch {
            guard !pages.isEmpty else { throw error }
            // Keep successfully written pages in the active task and report partial
            // failure. Never delete page one because saving page two failed.
            return PreparedCapture(pages: pages, warning: error.localizedDescription)
        }
        return PreparedCapture(pages: pages, warning: nil)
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

private enum PageImageExporter {
    private struct Placement {
        let page: ScanPage
        let width: CGFloat
        let height: CGFloat
    }

    static func export(_ document: ScanDocument, pagesURL: URL, stitched: Bool,
                       destination: URL) throws -> [URL] {
        let directory = destination.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let stem = destination.deletingPathExtension().lastPathComponent
        var outputs: [URL] = []
        do {
            if !stitched {
                for (index, page) in document.pages.enumerated() {
                    let output = directory.appendingPathComponent("\(stem)-\(String(format: "%03d", index + 1)).jpg")
                    let source = pagesURL.appendingPathComponent(page.imageFileName)
                    guard FileManager.default.fileExists(atPath: source.path) else { throw ScanLibraryError.missingImage }
                    try FileManager.default.copyItem(at: source, to: output)
                    outputs.append(output)
                }
                return outputs
            }

            // At most 17.4 megapixels per segment; dozens of pages never require one
            // unbounded bitmap. Decode each source only at its final output resolution.
            let width: CGFloat = 1242
            let maximumHeight: CGFloat = 14000
            let gap: CGFloat = 16
            var groups: [[Placement]] = []
            var group: [Placement] = []
            var groupHeight: CGFloat = 0
            for page in document.pages {
                let sourceURL = pagesURL.appendingPathComponent(page.imageFileName)
                guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil),
                      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                      let pixelWidth = properties[kCGImagePropertyPixelWidth] as? NSNumber,
                      let pixelHeight = properties[kCGImagePropertyPixelHeight] as? NSNumber,
                      pixelWidth.doubleValue > 0, pixelHeight.doubleValue > 0
                else { throw ScanLibraryError.missingImage }
                let scale = min(width / CGFloat(pixelWidth.doubleValue), maximumHeight / CGFloat(pixelHeight.doubleValue))
                let placement = Placement(page: page,
                                          width: floor(CGFloat(pixelWidth.doubleValue) * scale),
                                          height: max(1, floor(CGFloat(pixelHeight.doubleValue) * scale)))
                let spacing = group.isEmpty ? 0 : gap
                if groupHeight + spacing + placement.height > maximumHeight && !group.isEmpty {
                    groups.append(group)
                    group = []
                    groupHeight = 0
                }
                groupHeight += (group.isEmpty ? 0 : gap) + placement.height
                group.append(placement)
            }
            if !group.isEmpty { groups.append(group) }
            for (index, placements) in groups.enumerated() {
                let output = directory.appendingPathComponent("\(stem)-\(String(format: "%03d", index + 1)).jpg")
                try autoreleasepool {
                    let height = placements.reduce(CGFloat(0)) { $0 + $1.height } + gap * CGFloat(placements.count - 1)
                    let format = UIGraphicsImageRendererFormat()
                    format.scale = 1
                    format.opaque = true
                    var missing = false
                    let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
                        UIColor.white.setFill()
                        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
                        var y: CGFloat = 0
                        for placement in placements {
                            autoreleasepool {
                                let url = pagesURL.appendingPathComponent(placement.page.imageFileName)
                                let options: [CFString: Any] = [
                                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                                    kCGImageSourceCreateThumbnailWithTransform: true,
                                    kCGImageSourceThumbnailMaxPixelSize: Int(max(placement.width, placement.height)),
                                    kCGImageSourceShouldCacheImmediately: true
                                ]
                                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                                      let bitmap = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
                                else { missing = true; return }
                                UIImage(cgImage: bitmap).draw(in: CGRect(
                                    x: (width - placement.width) / 2, y: y,
                                    width: placement.width, height: placement.height
                                ))
                            }
                            y += placement.height + gap
                        }
                    }
                    guard !missing, let data = image.jpegData(compressionQuality: 0.93) else { throw ScanLibraryError.missingImage }
                    try data.write(to: output, options: .atomic)
                }
                outputs.append(output)
            }
            return outputs
        } catch {
            for url in outputs { try? FileManager.default.removeItem(at: url) }
            throw error
        }
    }
}
