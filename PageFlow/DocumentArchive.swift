import CryptoKit
import Foundation

enum DocumentArchiveError: LocalizedError {
    case invalid(String)
    var errorDescription: String? {
        switch self { case .invalid(let reason): "备份文件无效：\(reason)" }
    }
}

/// Versioned JSON Lines. Assets are chunked, never encoded as one book-sized Data.
enum DocumentArchive {
    struct Asset: Codable {
        let name: String
        let byteCount: UInt64
        let sha256: String
    }
    struct Manifest: Codable {
        let format: String
        let version: Int
        let document: ScanDocument
        let recycledItems: [RecycledScanItem]
        let assets: [Asset]
    }
    struct Package {
        let manifest: Manifest
        let directory: URL
    }
    private struct Chunk: Codable { let name: String; let offset: UInt64; let data: Data }
    private struct End: Codable { let complete: Bool }
    private static let chunkSize = 256 * 1024
    private static let maximumManifestSize = 64 * 1024 * 1024

    static func isSafeAssetName(_ name: String) -> Bool {
        !name.isEmpty && name.count <= 180 && name != "." && name != ".." &&
        name.unicodeScalars.allSatisfy {
            CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-").contains($0)
        }
    }

    static func files(for page: ScanPage) -> Set<String> {
        var names: Set<String> = [page.imageFileName,
                                 (page.imageFileName as NSString).deletingPathExtension + "-thumb.jpg"]
        if let source = page.sourceImageFileName { names.insert(source) }
        return names
    }

    static func write(document: ScanDocument, recycledItems: [RecycledScanItem],
                      pagesURL: URL, to destination: URL) throws {
        let pages = document.pages + recycledItems.map(\.page)
        let required = Set(pages.flatMap { [$0.imageFileName, $0.sourceImageFileName].compactMap { $0 } })
        let names = Set(pages.flatMap { Array(files(for: $0)) }).sorted()
        var assets: [Asset] = []
        for name in names {
            guard isSafeAssetName(name) else { throw DocumentArchiveError.invalid("资源文件名不合法") }
            let url = pagesURL.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: url.path) else {
                if required.contains(name) { throw ScanLibraryError.missingImage }
                continue
            }
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true, let count = values.fileSize, count > 0 else {
                throw DocumentArchiveError.invalid("资源不是普通文件")
            }
            assets.append(Asset(name: name, byteCount: UInt64(count), sha256: try hashFile(url)))
        }
        let manifest = Manifest(format: "PageFlowBackup", version: 1, document: document,
                                recycledItems: recycledItems, assets: assets)
        let encoder = JSONEncoder()
        let header = try encoder.encode(manifest)
        guard header.count <= maximumManifestSize else { throw DocumentArchiveError.invalid("这本书的元数据过大，请分任务备份") }
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: destination.path, contents: nil)
        let output = try FileHandle(forWritingTo: destination)
        do {
            try output.write(contentsOf: header + Data([10]))
            for asset in assets {
                let input = try FileHandle(forReadingFrom: pagesURL.appendingPathComponent(asset.name))
                defer { try? input.close() }
                var offset: UInt64 = 0
                while let data = try input.read(upToCount: chunkSize), !data.isEmpty {
                    let record = try encoder.encode(Chunk(name: asset.name, offset: offset, data: data))
                    try output.write(contentsOf: record + Data([10]))
                    offset += UInt64(data.count)
                }
                guard offset == asset.byteCount else { throw DocumentArchiveError.invalid("资源在备份中发生变化") }
            }
            try output.write(contentsOf: try encoder.encode(End(complete: true)) + Data([10]))
            try output.synchronize()
            try output.close()
        } catch {
            try? output.close()
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    static func read(from source: URL, into directory: URL) throws -> Package {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let reader = Lines(input: input)
        let decoder = JSONDecoder()
        guard let first = try reader.next(maximum: maximumManifestSize) else { throw DocumentArchiveError.invalid("文件为空") }
        let manifest = try decoder.decode(Manifest.self, from: first)
        guard manifest.format == "PageFlowBackup", manifest.version == 1 else { throw DocumentArchiveError.invalid("格式或版本不受支持") }
        guard manifest.assets.count <= 40000, manifest.document.pages.count + manifest.recycledItems.count <= 10000 else {
            throw DocumentArchiveError.invalid("页数或资源数超出限制")
        }
        let names = manifest.assets.map(\.name)
        let nameSet = Set(names)
        guard nameSet.count == names.count, names.allSatisfy(isSafeAssetName),
              manifest.assets.allSatisfy({ $0.byteCount > 0 && $0.byteCount <= 512 * 1024 * 1024 && $0.sha256.count == 64 })
        else { throw DocumentArchiveError.invalid("重复资源、非法名称或文件长度") }
        let allPages = manifest.document.pages + manifest.recycledItems.map(\.page)
        guard Set(allPages.map(\.id)).count == allPages.count,
              Set(manifest.recycledItems.map(\.id)).count == manifest.recycledItems.count,
              manifest.recycledItems.allSatisfy({ $0.documentID == manifest.document.id }),
              allPages.allSatisfy({ page in
                  isSafeAssetName(page.imageFileName) && nameSet.contains(page.imageFileName) &&
                  (page.sourceImageFileName.map { isSafeAssetName($0) && nameSet.contains($0) } ?? true) &&
                  (page.cropCorners.map(ImageEditProcessing.validCorners) ?? true) && validTextMetadata(page)
              }) else { throw DocumentArchiveError.invalid("页面引用或裁剪信息不完整") }
        let total = manifest.assets.reduce(UInt64(0)) { $0 + $1.byteCount }
        guard total <= 32 * 1024 * 1024 * 1024 else { throw DocumentArchiveError.invalid("备份内容超出32GB限制") }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            for asset in manifest.assets {
                let destination = directory.appendingPathComponent(asset.name)
                guard !FileManager.default.fileExists(atPath: destination.path) else { throw DocumentArchiveError.invalid("暂存目录冲突") }
                FileManager.default.createFile(atPath: destination.path, contents: nil)
                let output = try FileHandle(forWritingTo: destination)
                defer { try? output.close() }
                var offset: UInt64 = 0
                var hash = SHA256()
                while offset < asset.byteCount {
                    guard let line = try reader.next(maximum: chunkSize * 2) else { throw DocumentArchiveError.invalid("资源意外截断") }
                    let chunk = try decoder.decode(Chunk.self, from: line)
                    guard chunk.name == asset.name, chunk.offset == offset, !chunk.data.isEmpty,
                          chunk.data.count <= chunkSize, offset + UInt64(chunk.data.count) <= asset.byteCount
                    else { throw DocumentArchiveError.invalid("资源顺序或长度不正确") }
                    try output.write(contentsOf: chunk.data)
                    hash.update(data: chunk.data)
                    offset += UInt64(chunk.data.count)
                }
                try output.close()
                guard hex(hash.finalize()) == asset.sha256.lowercased() else { throw DocumentArchiveError.invalid("文件校验失败") }
            }
            guard let end = try reader.next(maximum: 1024), try decoder.decode(End.self, from: end).complete,
                  try reader.next(maximum: 1024) == nil else { throw DocumentArchiveError.invalid("备份结束标记不正确") }
            return Package(manifest: manifest, directory: directory)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    private static func hashFile(_ url: URL) throws -> String {
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        var hash = SHA256()
        while let data = try input.read(upToCount: chunkSize), !data.isEmpty { hash.update(data: data) }
        return hex(hash.finalize())
    }

    private static func validTextMetadata(_ page: ScanPage) -> Bool {
        guard (page.recognizedText?.utf8.count ?? 0) <= 2_000_000,
              (-4...4).contains(page.rotationQuarterTurns ?? 0),
              page.enhancedOCR?.isValid != false, page.oxrOCR?.isValid != false else { return false }
        guard let analysis = page.analysis else { return true }
        guard analysis.lines.count <= 20000, analysis.text.utf8.count <= 2_000_000,
              analysis.rawText.utf8.count <= 2_000_000, analysis.visualFingerprint.count <= 65536 else { return false }
        if let size = analysis.imageSize {
            guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
                  size.width <= 100000, size.height <= 100000 else { return false }
        }
        return analysis.lines.allSatisfy { line in
            let box = line.box
            return line.text.utf8.count <= 100000 && line.alternatives.count <= 10 &&
                line.alternatives.allSatisfy { $0.utf8.count <= 100000 } &&
                line.confidence.isFinite && (0...1).contains(line.confidence) &&
                box.origin.x.isFinite && box.origin.y.isFinite && box.width.isFinite && box.height.isFinite &&
                (-1...2).contains(box.origin.x) && (-1...2).contains(box.origin.y) &&
                box.width > 0 && box.height > 0 && box.width <= 2 && box.height <= 2
        }
    }
    private static func hex(_ digest: SHA256.Digest) -> String { digest.map { String(format: "%02x", $0) }.joined() }

    private final class Lines {
        let input: FileHandle
        var buffer = Data()
        var atEnd = false
        init(input: FileHandle) { self.input = input }
        func next(maximum: Int) throws -> Data? {
            while true {
                if let newline = buffer.firstIndex(of: 10) {
                    let length = buffer.distance(from: buffer.startIndex, to: newline)
                    guard length <= maximum else { throw DocumentArchiveError.invalid("记录过长") }
                    let line = Data(buffer[..<newline])
                    buffer.removeSubrange(...newline)
                    return line
                }
                guard buffer.count <= maximum else { throw DocumentArchiveError.invalid("记录过长") }
                if atEnd {
                    guard buffer.isEmpty else { throw DocumentArchiveError.invalid("记录缺少结束换行") }
                    return nil
                }
                let data = try input.read(upToCount: 64 * 1024) ?? Data()
                if data.isEmpty { atEnd = true } else { buffer.append(data) }
            }
        }
    }
}
