import Combine
import Foundation
import Security

enum MiniCPMRegion: String, Codable, CaseIterable, Identifiable, Sendable {
    case china, global

    var id: String { rawValue }
    var title: String { self == .china ? "国内站" : "国际站" }
    var apiURL: URL {
        URL(string: self == .china ? "https://api.modelbest.cn/v1/document-parse" :
            "https://api.modelbest.ai/v1/document-parse")!
    }
    var keysURL: URL {
        URL(string: self == .china ? "https://platform.modelbest.cn/console/keys" :
            "https://platform.modelbest.ai/console/keys")!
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

    var failedBlockCount: Int { blocks.filter { $0.status == "failed" }.count }
    var hasContent: Bool { !markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var isValid: Bool {
        guard markdown.utf8.count <= 2_000_000, blocks.count <= 5000,
              (1...100000).contains(imageWidth), (1...100000).contains(imageHeight),
              rotationAngle.isFinite, abs(rotationAngle) <= 360,
              totalTokens.map({ (0...100_000_000).contains($0) }) ?? true,
              blocks.reduce(0, { $0 + $1.content.utf8.count }) <= 4_000_000 else { return false }
        return blocks.allSatisfy { block in
            block.order >= 0 && block.label.utf8.count <= 100 && block.content.utf8.count <= 1_000_000 &&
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
        case .consentRequired: "请先允许将所选扫描页发送至 ModelBest。"
        case .missingKey: "请先在增强识别设置中保存当前站点的 API Key。"
        case .invalidKey: "API Key 格式不正确。"
        case .keychain: "无法保存 API Key，请解锁手机后重试。"
        case .imageTooLarge: "此页图片超过 20 MiB，请缩小图片后重试。"
        case .invalidResponse: "云端返回的文档结果不完整或格式无效，请重试。"
        case .unauthorized: "API Key 无效或无模型权限，请检查所选站点与密钥。"
        case .quota: "云端额度不可用，请检查 ModelBest 账号。"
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
        guard !apiKey.isEmpty else { throw MiniCPMError.missingKey }
        guard !image.isEmpty, image.count <= Self.maximumImageBytes else { throw MiniCPMError.imageTooLarge }
        try Task.checkCancellation()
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
