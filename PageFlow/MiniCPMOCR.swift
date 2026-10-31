import Combine
import Foundation
import ImageIO
import Security
import UIKit

enum MiniCPMRegion: String, Codable, CaseIterable, Identifiable, Sendable {
    case china, global, oxrChina, oxrGlobal

    var id: String { rawValue }
    var isOXR: Bool { self == .oxrChina || self == .oxrGlobal }
    var modelName: String { isOXR ? "SoMark OXR 1.0" : "MiniCPM-OCR 1.0" }
    var modelID: String { isOXR ? "OXR-1.0" : "MiniCPM-OCR-1.0" }
    var provider: String { isOXR ? "SoMark OXR" : "ModelBest" }
    var title: String {
        let location = self == .china || self == .oxrChina ? "国内站" : "国际站"
        return "\(isOXR ? "OXR 免费体验" : "MiniCPM") · \(location)"
    }
    var apiURL: URL {
        switch self {
        case .china: URL(string: "https://api.modelbest.cn/v1/document-parse")!
        case .global: URL(string: "https://api.modelbest.ai/v1/document-parse")!
        case .oxrChina: URL(string: "https://free-oxr.somark.cn/api/v1/parse/sync")!
        case .oxrGlobal: URL(string: "https://free-oxr.somark.ai/api/v1/parse/sync")!
        }
    }
    var keysURL: URL {
        URL(string: self == .china ? "https://platform.modelbest.cn/console/keys" :
            "https://platform.modelbest.ai/console/keys")!
    }
    var documentationURL: URL {
        isOXR ? URL(string: "https://github.com/SoMarkAI/OXR/blob/main/README_CN.md#free-api")! :
            URL(string: "https://platform.modelbest.cn/console/docs/token-usage")!
    }
}

@MainActor
final class CloudOCRSettings: ObservableObject {
    @Published var region: MiniCPMRegion {
        didSet {
            defaults.set(region.rawValue, forKey: "cloudOCR.region")
            if region != oldValue { revokeUploads() }
        }
    }
    @Published var automaticallyEnhance: Bool {
        didSet { defaults.set(automaticallyEnhance, forKey: "cloudOCR.automatic") }
    }
    @Published private(set) var uploadAuthorized: Bool
    @Published private(set) var credentialRevision = 0
    var isReady: Bool { region.isOXR || apiKey() != nil }
    private let defaults: UserDefaults
    private let keychainService: String

    init(defaults: UserDefaults = .standard, keychainService: String = "cn.juanye.pageflow.minicpm") {
        self.defaults = defaults
        self.keychainService = keychainService
        region = MiniCPMRegion(rawValue: defaults.string(forKey: "cloudOCR.region") ?? "") ?? .china
        let authorized = defaults.integer(forKey: "cloudOCR.consentVersion") == 1
        uploadAuthorized = authorized
        automaticallyEnhance = authorized && defaults.bool(forKey: "cloudOCR.automatic")
    }

    func authorizeUploads() {
        defaults.set(1, forKey: "cloudOCR.consentVersion")
        uploadAuthorized = true
    }

    func revokeUploads() {
        automaticallyEnhance = false
        defaults.removeObject(forKey: "cloudOCR.consentVersion")
        uploadAuthorized = false
    }

    func apiKey(for region: MiniCPMRegion? = nil) -> String? {
        var query = keychainQuery(for: region ?? self.region)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func saveAPIKey(_ value: String, for region: MiniCPMRegion? = nil) throws {
        let key = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key.utf8.count <= 4096, !key.contains(where: { $0.isWhitespace }) else {
            throw MiniCPMError.invalidKey
        }
        let query = keychainQuery(for: region ?? self.region)
        if key.isEmpty {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw MiniCPMError.keychain }
        } else {
            let attributes: [String: Any] = [kSecValueData as String: Data(key.utf8),
                kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
            let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
            if status == errSecItemNotFound {
                guard SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil) == errSecSuccess
                else { throw MiniCPMError.keychain }
            } else if status != errSecSuccess { throw MiniCPMError.keychain }
        }
        credentialRevision &+= 1
    }

    private func keychainQuery(for region: MiniCPMRegion) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: keychainService,
         kSecAttrAccount as String: region.rawValue]
    }
}

struct MiniCPMBlock: Codable, Equatable, Sendable {
    let order: Int
    let label: String
    let content: String
    let bbox: [Double]
    let status: String
    var format: String? = nil
}

struct MiniCPMResult: Codable, Equatable, Sendable {
    let recognizedAt: Date
    let region: MiniCPMRegion
    let markdown: String
    let imageWidth: Int
    let imageHeight: Int
    let rotationAngle: Double
    let blocks: [MiniCPMBlock]
    let totalTokens: Int?
    var warnings: [String]? = nil

    var failedBlockCount: Int { blocks.filter { $0.status == "failed" }.count }
    var hasContent: Bool { !markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var isValid: Bool {
        guard markdown.utf8.count <= 2_000_000, blocks.count <= 5000,
              (warnings?.count ?? 0) <= 100, warnings?.allSatisfy({ $0.utf8.count <= 2000 }) ?? true,
              (1...100000).contains(imageWidth), (1...100000).contains(imageHeight),
              rotationAngle.isFinite, abs(rotationAngle) <= 360,
              totalTokens.map({ (0...100_000_000).contains($0) }) ?? true,
              blocks.reduce(0, { $0 + $1.content.utf8.count }) <= 4_000_000 else { return false }
        return blocks.allSatisfy { block in
            block.order >= 0 && block.label.utf8.count <= 100 && block.content.utf8.count <= 1_000_000 &&
                (block.format?.utf8.count ?? 0) <= 100 &&
                ["ok", "failed", "skipped_no_vlm", "skipped_seal"].contains(block.status) &&
                block.bbox.count == 4 && block.bbox.allSatisfy(\.isFinite) &&
                block.bbox[0] >= -1 && block.bbox[1] >= -1 &&
                block.bbox[2] >= block.bbox[0] && block.bbox[3] >= block.bbox[1] &&
                block.bbox[2] <= Double(imageWidth) + 1 && block.bbox[3] <= Double(imageHeight) + 1
        }
    }
}

enum CloudOCRState: Equatable {
    case queued, recognizing, failed(String)

    var isPending: Bool {
        switch self { case .queued, .recognizing: true; case .failed: false }
    }
    var title: String {
        switch self {
        case .queued: "增强识别排队中"
        case .recognizing: "增强识别中"
        case .failed(let message): message
        }
    }
}

enum MiniCPMError: LocalizedError {
    case consentRequired, missingKey, invalidKey, keychain, imageTooLarge, invalidResponse
    case unauthorized, quota, rateLimited, server, queueFull, incompleteDocument

    var errorDescription: String? {
        switch self {
        case .consentRequired: "请先允许将所选扫描页发送至当前识别服务。"
        case .missingKey: "请先在增强识别设置中保存当前站点的 API Key。"
        case .invalidKey: "API Key 格式不正确。"
        case .keychain: "无法保存 API Key，请解锁手机后重试。"
        case .imageTooLarge: "此页图片超过 20 MiB，请缩小图片后重试。"
        case .invalidResponse: "云端返回的文档结果不完整或格式无效，请重试。"
        case .unauthorized: "API Key 无效或无模型权限，请检查所选站点与密钥。"
        case .quota: "云端额度不可用，请检查当前识别服务。"
        case .rateLimited: "云端请求受限，请稍后重试。"
        case .server: "云端服务暂不可用，请稍后重试。"
        case .queueFull: "增强识别最多排队 100 页，请等待或分批提交。"
        case .incompleteDocument: "部分页面尚未完成增强识别，请完成后再导出整个任务。"
        }
    }
}

struct MiniCPMClient: Sendable {
    private let session: URLSession
    static let maximumImageBytes = 20 * 1024 * 1024

    init(session: URLSession? = nil) {
        if let session { self.session = session }
        else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 120
            configuration.timeoutIntervalForResource = 180
            configuration.httpShouldSetCookies = false
            configuration.urlCache = nil
            self.session = URLSession(configuration: configuration, delegate: MiniCPMRedirectGuard(), delegateQueue: nil)
        }
    }

    func recognize(imageURL: URL, region: MiniCPMRegion, apiKey: String) async throws -> MiniCPMResult {
        let data = try await Task.detached(priority: .utility) {
            let size = try imageURL.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size > 0, size <= Self.maximumImageBytes else { throw MiniCPMError.imageTooLarge }
            return try Data(contentsOf: imageURL)
        }.value
        return try await recognize(image: data, region: region, apiKey: apiKey)
    }

    func recognize(image: Data, region: MiniCPMRegion, apiKey: String) async throws -> MiniCPMResult {
        guard region.isOXR || !apiKey.isEmpty else { throw MiniCPMError.missingKey }
        guard !image.isEmpty, image.count <= Self.maximumImageBytes else { throw MiniCPMError.imageTooLarge }
        try Task.checkCancellation()
        if region.isOXR { return try await recognizeOXR(image: image, region: region) }
        var request = URLRequest(url: region.apiURL)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(Request(image: image.base64EncodedString()))
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw MiniCPMError.invalidResponse }
        switch http.statusCode {
        case 200: break
        case 401, 403: throw MiniCPMError.unauthorized
        case 402: throw MiniCPMError.quota
        case 429: throw MiniCPMError.rateLimited
        default: throw MiniCPMError.server
        }
        guard data.count <= 12 * 1024 * 1024 else { throw MiniCPMError.invalidResponse }
        let responseBody: Response
        do { responseBody = try JSONDecoder().decode(Response.self, from: data) }
        catch { throw MiniCPMError.invalidResponse }
        guard let markdown = responseBody.choices.first?.message.content else { throw MiniCPMError.invalidResponse }
        let result = MiniCPMResult(recognizedAt: Date(), region: region, markdown: markdown,
            imageWidth: responseBody.ocr.image_width, imageHeight: responseBody.ocr.image_height,
            rotationAngle: responseBody.ocr.rotation?.total_angle ?? 0,
            blocks: responseBody.ocr.blocks, totalTokens: responseBody.usage?.total_tokens)
        guard result.isValid else { throw MiniCPMError.invalidResponse }
        return result
    }

    private func recognizeOXR(image: Data, region: MiniCPMRegion) async throws -> MiniCPMResult {
        let boundary = "PageFlow-\(UUID().uuidString)"
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        field("api_key", "dummy")
        field("output_formats", "markdown")
        field("output_formats", "json")
        field("feature_config", "{\"keep_header_footer\":true}")
        field("element_formats", "{\"image\":\"base64\",\"formula\":\"latex\",\"table\":\"html\",\"cs\":\"image\"}")
        let png = image.starts(with: [0x89, 0x50, 0x4E, 0x47])
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"page.\(png ? "png" : "jpg")\"\r\nContent-Type: image/\(png ? "png" : "jpeg")\r\n\r\n".utf8))
        body.append(image)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        var request = URLRequest(url: region.apiURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw MiniCPMError.invalidResponse }
        switch http.statusCode {
        case 200: break
        case 401, 403: throw MiniCPMError.unauthorized
        case 402: throw MiniCPMError.quota
        case 429: throw MiniCPMError.rateLimited
        default: throw MiniCPMError.server
        }
        guard data.count <= 12 * 1024 * 1024 else { throw MiniCPMError.invalidResponse }
        let envelope: OXRResponse
        do { envelope = try JSONDecoder().decode(OXRResponse.self, from: data) }
        catch { throw MiniCPMError.invalidResponse }
        guard envelope.code == 0 else { throw MiniCPMError.server }
        guard envelope.data?.error == nil, let outputs = envelope.data?.result?.outputs,
              outputs.json.pages.count == 1, let page = outputs.json.pages.first else {
            throw MiniCPMError.invalidResponse
        }
        let blocks = page.blocks.map { block in
            MiniCPMBlock(order: block.idx, label: block.type, content: block.content,
                         bbox: block.bbox, status: "ok", format: block.format)
        }
        let result = MiniCPMResult(recognizedAt: Date(), region: region, markdown: outputs.markdown,
                                  imageWidth: page.page_size.w, imageHeight: page.page_size.h,
                                  rotationAngle: 0, blocks: blocks, totalTokens: nil, warnings: envelope.warnings)
        guard result.isValid else { throw MiniCPMError.invalidResponse }
        let portable = try await Task.detached(priority: .utility) {
            try Self.embedOXRPictures(in: result, image: image)
        }.value
        try Task.checkCancellation()
        return portable
    }

    private static func embedOXRPictures(in result: MiniCPMResult, image: Data) throws -> MiniCPMResult {
        guard result.blocks.contains(where: { ["Picture", "Chemical Structure"].contains($0.label) }) else { return result }
        guard let source = CGImageSourceCreateWithData(image as CFData, nil),
              let preview = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1600,
              ] as CFDictionary) else { throw MiniCPMError.invalidResponse }
        var markdown = result.markdown
        var blocks = result.blocks
        // Some OXR servers return local asset paths; embed crops from the retained input instead.
        for index in blocks.indices where ["Picture", "Chemical Structure"].contains(blocks[index].label) {
            try Task.checkCancellation()
            let block = blocks[index]
            let sx = Double(preview.width) / Double(result.imageWidth)
            let sy = Double(preview.height) / Double(result.imageHeight)
            let box = CGRect(x: block.bbox[0] * sx, y: block.bbox[1] * sy,
                             width: (block.bbox[2] - block.bbox[0]) * sx,
                             height: (block.bbox[3] - block.bbox[1]) * sy).integral
                .intersection(CGRect(x: 0, y: 0, width: preview.width, height: preview.height))
            let original = block.content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !box.isNull, box.width > 0, box.height > 0, !original.isEmpty,
                  markdown.contains(original), let crop = preview.cropping(to: box),
                  let data = UIImage(cgImage: crop).jpegData(compressionQuality: 0.8) else {
                throw MiniCPMError.invalidResponse
            }
            let content = "![](data:image/jpeg;base64,\(data.base64EncodedString()))"
            markdown = markdown.replacingOccurrences(of: original, with: content)
            blocks[index] = MiniCPMBlock(order: block.order, label: block.label, content: content,
                                        bbox: block.bbox, status: block.status, format: "markdown")
        }
        let portable = MiniCPMResult(recognizedAt: result.recognizedAt, region: result.region, markdown: markdown,
                                    imageWidth: result.imageWidth, imageHeight: result.imageHeight,
                                    rotationAngle: result.rotationAngle, blocks: blocks,
                                    totalTokens: result.totalTokens, warnings: result.warnings)
        guard portable.isValid else { throw MiniCPMError.invalidResponse }
        return portable
    }

    private struct OXRResponse: Decodable {
        struct Payload: Decodable {
            struct Result: Decodable {
                struct Outputs: Decodable {
                    struct Layout: Decodable {
                        struct Page: Decodable {
                            struct Size: Decodable { let w: Int; let h: Int }
                            struct Block: Decodable {
                                let idx: Int
                                let type: String
                                let bbox: [Double]
                                let content: String
                                let format: String
                            }
                            let page_size: Size
                            let blocks: [Block]
                        }
                        let pages: [Page]
                    }
                    let markdown: String
                    let json: Layout
                }
                let outputs: Outputs
            }
            let error: String?
            let result: Result?
        }
        let code: Int
        let data: Payload?
        let warnings: [String]?
    }

    private struct Request: Encodable {
        let model = "MiniCPM-OCR-1.0"
        let image: String
        let upright = false
        let recognize_seal = true
    }
    private struct Response: Decodable {
        struct Choice: Decodable {
            struct Message: Decodable { let content: String }
            let message: Message
        }
        struct Layout: Decodable {
            struct Rotation: Decodable { let total_angle: Double? }
            let image_width: Int
            let image_height: Int
            let blocks: [MiniCPMBlock]
            let rotation: Rotation?
        }
        struct Usage: Decodable { let total_tokens: Int? }
        let choices: [Choice]
        let ocr: Layout
        let usage: Usage?
    }
}

private final class MiniCPMRedirectGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        // Never forward page contents or credentials to a redirected host.
        completionHandler(nil)
    }
}

struct CloudOCRJob {
    let pageID: UUID
    let imageFileName: String
    let region: MiniCPMRegion
    let token: UUID
}
