import UIKit
import PDFKit
import WebKit
import XCTest
@testable import PageFlow

final class MiniCPMOCRTests: XCTestCase {
    private static func response(markdown: String = "# Test\n\n$$x^2$$", width: Int = 1200) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "choices": [["message": ["content": markdown]]],
            "ocr": ["image_width": width, "image_height": 600,
                    "rotation": ["total_angle": 0],
                    "blocks": [["order": 0, "label": "text", "content": markdown,
                                "bbox": [10, 10, 1000, 500], "status": "ok"]]],
            "usage": ["total_tokens": 1144],
        ])
    }

    private func client(_ handler: @escaping (URLRequest) throws -> (Int, Data)) -> MiniCPMClient {
        CloudOCRMockProtocol.handler = handler
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CloudOCRMockProtocol.self]
        return MiniCPMClient(session: URLSession(configuration: configuration))
    }

    func testDocumentParseRequestAndStructuredResponse() async throws {
        let client = client { request in
            XCTAssertEqual(request.url?.absoluteString, "https://api.modelbest.cn/v1/document-parse")
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer unit-test-key")
            let body = try XCTUnwrap(request.httpBody ?? Self.body(from: request.httpBodyStream))
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            XCTAssertEqual(json["model"] as? String, "MiniCPM-OCR-1.0")
            XCTAssertEqual(json["image"] as? String, Data([1, 2, 3]).base64EncodedString())
            XCTAssertEqual(json["upright"] as? Bool, false)
            XCTAssertNil(json["messages"])
            return (200, try Self.response())
        }
        let result = try await client.recognize(image: Data([1, 2, 3]), region: .china, apiKey: "unit-test-key")
        XCTAssertTrue(result.isValid)
        XCTAssertEqual(result.blocks.first?.bbox, [10, 10, 1000, 500])
        XCTAssertEqual(result.totalTokens, 1144)
        XCTAssertTrue(result.markdown.contains("$$x^2$$"))
    }

    func testAuthenticationQuotaAndRateLimitRemainDistinct() async throws {
        for (status, expected) in [(401, MiniCPMError.unauthorized), (402, .quota), (429, .rateLimited)] {
            let client = client { _ in (status, Data("{}".utf8)) }
            do {
                _ = try await client.recognize(image: Data([1]), region: .global, apiKey: "unit-test-key")
                XCTFail("Expected rejection for \(status)")
            } catch { XCTAssertEqual(error.localizedDescription, expected.localizedDescription) }
        }
    }

    func testMalformedLayoutIsRejectedAndLargeImageNeverUploads() async throws {
        let invalid = client { _ in (200, try Self.response(width: 10)) }
        do {
            _ = try await invalid.recognize(image: Data([1]), region: .china, apiKey: "unit-test-key")
            XCTFail("Invalid coordinates must not enter storage")
        } catch { XCTAssertEqual(error.localizedDescription, MiniCPMError.invalidResponse.localizedDescription) }
        let neverCalled = client { _ in XCTFail("Oversized image must stay local"); return (200, Data()) }
        do {
            _ = try await neverCalled.recognize(image: Data(count: MiniCPMClient.maximumImageBytes + 1), region: .china, apiKey: "unit-test-key")
            XCTFail("Expected image size limit")
        } catch { XCTAssertEqual(error.localizedDescription, MiniCPMError.imageTooLarge.localizedDescription) }
    }

    @MainActor
    func testDefaultSettingsAndMissingConsentPreventUploads() throws {
        let fixture = try makeLibrary(client { _ in XCTFail("Upload without consent"); return (200, Data()) })
        defer { fixture.clean() }
        XCTAssertFalse(fixture.settings.uploadAuthorized)
        XCTAssertFalse(fixture.settings.automaticallyEnhance)
        XCTAssertThrowsError(try fixture.library.enhancePages([fixture.page.id]))
        XCTAssertEqual(fixture.library.pendingCloudOCRCount, 0)
    }

    @MainActor
    func testChangingRegionRequiresNewConsentAndKeepsKeysSeparate() throws {
        let name = "PageFlow-region-test-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        let settings = CloudOCRSettings(defaults: defaults, keychainService: name)
        defer {
            try? settings.saveAPIKey("", for: .china)
            try? settings.saveAPIKey("", for: .global)
            defaults.removePersistentDomain(forName: name)
        }
        try settings.saveAPIKey("china-test-key", for: .china)
        try settings.saveAPIKey("global-test-key", for: .global)
        settings.authorizeUploads()
        settings.automaticallyEnhance = true
        settings.region = .global
        XCTAssertFalse(settings.uploadAuthorized)
        XCTAssertFalse(settings.automaticallyEnhance)
        XCTAssertEqual(settings.apiKey(), "global-test-key")
        let reloaded = CloudOCRSettings(defaults: defaults, keychainService: name)
        XCTAssertEqual(reloaded.region, .global)
        XCTAssertFalse(reloaded.uploadAuthorized)
        XCTAssertFalse(reloaded.automaticallyEnhance)
        settings.authorizeUploads()
        settings.region = .global
        XCTAssertTrue(settings.uploadAuthorized)
        settings.region = .china
        XCTAssertFalse(settings.uploadAuthorized)
        XCTAssertEqual(settings.apiKey(), "china-test-key")
    }

    @MainActor
    func testEnhancedResultPreservesManualEditsAndSurvivesBackupRestore() async throws {
        let started = expectation(description: "request started")
        let fixture = try makeLibrary(client { _ in
            started.fulfill()
            Thread.sleep(forTimeInterval: 0.2)
            return (200, try Self.response())
        })
        defer { fixture.clean() }
        fixture.settings.authorizeUploads()
        try fixture.library.enhancePages([fixture.page.id])
        await fulfillment(of: [started], timeout: 5)
        fixture.library.updateRecognizedText("My manual correction", for: fixture.page.id)
        try await waitForCloud(fixture.library)
        let page = try XCTUnwrap(fixture.library.activePages.first)
        XCTAssertEqual(page.recognizedText, "My manual correction")
        XCTAssertTrue(page.isTextManuallyEdited)
        XCTAssertNotNil(page.enhancedOCR)
        let persisted = ScanLibrary(baseURL: fixture.base)
        XCTAssertEqual(persisted.activePages.first?.enhancedOCR, page.enhancedOCR)
        let index = try String(contentsOf: fixture.base.appendingPathComponent("PageFlow/library.json"), encoding: .utf8)
        XCTAssertFalse(index.contains("unit-test-key"))
        let documentID = try XCTUnwrap(fixture.library.activeDocumentID)
        let backup = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
            fixture.library.enqueueDocumentBackup(documentID: documentID) {
                continuation.resume(with: $0)
            }
        }
        defer { try? FileManager.default.removeItem(at: backup) }
        let restoredID = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UUID, Error>) in
            fixture.library.enqueueRestoreBackup(from: backup) { continuation.resume(with: $0) }
        }
        let restored = try XCTUnwrap(fixture.library.documents.first { $0.id == restoredID })
        XCTAssertEqual(restored.pages.first?.enhancedOCR, page.enhancedOCR)
        XCTAssertEqual(restored.pages.first?.recognizedText, "My manual correction")
    }

    @MainActor
    func testDeletedPageCannotReceiveLateCloudResult() async throws {
        let started = expectation(description: "request started")
        let fixture = try makeLibrary(client { _ in
            started.fulfill()
            Thread.sleep(forTimeInterval: 0.3)
            return (200, try Self.response())
        })
        defer { fixture.clean() }
        fixture.settings.authorizeUploads()
        try fixture.library.enhancePages([fixture.page.id])
        await fulfillment(of: [started], timeout: 5)
        try fixture.library.removePage(fixture.page.id)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertTrue(fixture.library.activePages.isEmpty)
        XCTAssertNil(fixture.library.recycledItems.first?.page.enhancedOCR)
        XCTAssertEqual(fixture.library.pendingCloudOCRCount, 0)
    }

    func testOlderPageMetadataStillDecodes() throws {
        let data = Data("{\"id\":\"00000000-0000-0000-0000-000000000001\",\"capturedAt\":0,\"imageFileName\":\"page.jpg\"}".utf8)
        let page = try JSONDecoder().decode(ScanPage.self, from: data)
        XCTAssertNil(page.enhancedOCR)
    }

    func testMarkdownExportMatchesSourceWithoutAddingSinglePageHeading() async throws {
        let source = "# Original heading\n\n<table><tr><td>123</td></tr></table>\n\n$$x^2$$"
        let result = Self.exportResult(source)
        let pages = [CloudOCRExportPage(pageNumber: 3, result: result)]
        XCTAssertEqual(CloudOCRExporter.markdown(pages), source)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).md")
        defer { if FileManager.default.fileExists(atPath: url.path) { try? FileManager.default.removeItem(at: url) } }
        try await CloudOCRExporter.write(pages, title: "Markdown", format: .markdown, to: url)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), CloudOCRExporter.markdown(pages))
        let combined = CloudOCRExporter.markdown(pages + [CloudOCRExportPage(pageNumber: 4, result: result)])
        XCTAssertTrue(combined.hasPrefix("## 第 3 页\n\n# Original heading"))
        XCTAssertTrue(combined.contains("\n\n---\n\n## 第 4 页"))
    }

    @MainActor
    func testExportedHTMLFileHasVisibleContentWithJavaScriptDisabled() async throws {
        let result = Self.exportResult("# Static export\n\n<table><tr><th>Item</th><th>Value</th></tr><tr><td>Test</td><td>123</td></tr></table>\n\n$$\\frac{1}{2}+x^2$$\n\n<script>window.injected=true</script>")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).html")
        defer { if FileManager.default.fileExists(atPath: url.path) { try? FileManager.default.removeItem(at: url) } }
        try await CloudOCRExporter.write([CloudOCRExportPage(pageNumber: 1, result: result)], title: "Static", format: .html, to: url)
        let html = try String(contentsOf: url, encoding: .utf8)
        XCTAssertFalse(html.contains("<script"))
        XCTAssertTrue(html.contains("script-src 'none'"))
        XCTAssertTrue(html.contains("<table>"))
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 760), configuration: configuration)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previousWindow = scene.windows.first { $0.isKeyWindow }
        let window = UIWindow(windowScene: scene)
        window.frame = view.frame
        let controller = UIViewController()
        controller.view.addSubview(view)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previousWindow?.makeKey() }
        view.loadFileURL(url, allowingReadAccessTo: url)
        var loaded = false
        for _ in 0..<160 {
            if (try? await view.evaluateJavaScript("document.readyState === 'complete' && document.querySelectorAll('.katex').length === 1")) as? Bool == true {
                loaded = true; break
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(loaded)
        let tableCount = try await view.evaluateJavaScript("document.querySelectorAll('table').length") as? Int
        XCTAssertEqual(tableCount, 1)
        var snapshot = try await view.takeSnapshot(configuration: nil)
        for _ in 0..<30 {
            if Self.hasVisiblePreview(snapshot) { break }
            try await Task.sleep(for: .milliseconds(100))
            snapshot = try await view.takeSnapshot(configuration: nil)
        }
        XCTAssertTrue(Self.hasVisiblePreview(snapshot))
        let attachment = XCTAttachment(image: snapshot)
        attachment.name = "MiniCPM-static-HTML-no-JavaScript"
        attachment.lifetime = .keepAlways
        add(attachment)
        let exported = XCTAttachment(data: Data(html.utf8), uniformTypeIdentifier: "public.html")
        exported.name = "MiniCPM-static-export.html"
        exported.lifetime = .keepAlways
        add(exported)
    }

    @MainActor
    func testEnhancedPDFPaginatesTablesAndRetainsLastSourcePage() async throws {
        let rows = (1...80).map { "<tr><td>ROW_\($0)</td><td>Table value \($0)</td><td>123.45</td></tr>" }.joined()
        let first = Self.exportResult("# 增强样本\n\n$$\\frac{1}{2}+x^2$$\n\n<table><thead><tr><th>Item</th><th>Description</th><th>Amount</th></tr></thead><tbody>\(rows)</tbody></table>")
        let last = Self.exportResult("# Second source page\n\nEND_OF_DOCUMENT")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).pdf")
        defer { if FileManager.default.fileExists(atPath: url.path) { try? FileManager.default.removeItem(at: url) } }
        try await CloudOCRExporter.write([CloudOCRExportPage(pageNumber: 1, result: first), CloudOCRExportPage(pageNumber: 2, result: last)],
                                        title: "Enhanced PDF", format: .pdf, to: url)
        let document = try XCTUnwrap(PDFDocument(url: url))
        XCTAssertGreaterThanOrEqual(document.pageCount, 3)
        XCTAssertLessThan(document.pageCount, 12)
        var extractedPages: [String] = []
        for index in 0..<document.pageCount {
            let page = try XCTUnwrap(document.page(at: index))
            XCTAssertEqual(page.bounds(for: .mediaBox).width, 595, accuracy: 1)
            let image = page.thumbnail(of: CGSize(width: 595, height: 842), for: .mediaBox)
            XCTAssertTrue(Self.hasVisiblePreview(image), "PDF page \(index + 1) must not be blank")
            extractedPages.append(page.string ?? "")
            let attachment = XCTAttachment(image: image)
            attachment.name = "MiniCPM-enhanced-PDF-page-\(index + 1)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        let extracted = extractedPages.joined(separator: "\n")
        let textAttachment = XCTAttachment(string: String(reflecting: extracted))
        textAttachment.name = "MiniCPM-enhanced-PDF-extracted-text"
        textAttachment.lifetime = .keepAlways
        add(textAttachment)
        // PDFKit can reorder low-baseline underscores into separate text runs.
        let compactPages = extractedPages.map { $0.filter { !$0.isWhitespace && $0 != "_" } }
        XCTAssertTrue(compactPages.dropLast().contains { $0.contains("ROW80") && $0.contains("Tablevalue80") },
                      "PDFKit extracted: \(String(reflecting: extracted.suffix(1200)))")
        XCTAssertTrue(compactPages.last?.contains("ENDOFDOCUMENT") == true,
                      "PDFKit extracted: \(String(reflecting: extracted.suffix(1200)))")
        let attachment = XCTAttachment(data: try Data(contentsOf: url), uniformTypeIdentifier: "com.adobe.pdf")
        attachment.name = "MiniCPM-enhanced-export.pdf"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private static func exportResult(_ markdown: String) -> MiniCPMResult {
        MiniCPMResult(recognizedAt: Date(), region: .china, markdown: markdown, imageWidth: 1200,
                      imageHeight: 600, rotationAngle: 0, blocks: [], totalTokens: nil)
    }

    @MainActor
    func testPortablePreviewRendersTableFormulaAndBlocksScriptInjection() async throws {
        let malicious = "# Preview\n\n<table><tr><th>Item</th><th>Value</th></tr><tr><td>Test</td><td>123</td></tr></table>\n\n$$\\frac{1}{2} + x^2$$\n\n<script>window.pageflowInjected=true</script><img src='https://invalid.example/leak' onerror='window.pageflowInjected=true'>"
        let result = MiniCPMResult(recognizedAt: Date(), region: .china, markdown: malicious, imageWidth: 1200,
                                   imageHeight: 600, rotationAngle: 0, blocks: [], totalTokens: nil)
        let html = try CloudOCRExporter.html([CloudOCRExportPage(pageNumber: 3, result: result)], title: "Preview")
        XCTAssertTrue(html.contains("\\u003cscript"))
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 760))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previousWindow = scene.windows.first { $0.isKeyWindow }
        let window = UIWindow(windowScene: scene)
        window.frame = view.frame
        window.overrideUserInterfaceStyle = .light
        let controller = UIViewController()
        controller.view.backgroundColor = .white
        controller.view.addSubview(view)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        defer { window.isHidden = true; previousWindow?.makeKey() }
        view.loadHTMLString(html, baseURL: nil)
        var ready = false
        for _ in 0..<160 {
            if (try? await view.evaluateJavaScript("window.pageflowPreviewReady === true")) as? Bool == true {
                ready = true; break
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(ready, "Bundled preview must load without network assets")
        let tableCount = try await view.evaluateJavaScript("document.querySelectorAll('table').length") as? Int
        let formulaCount = try await view.evaluateJavaScript("document.querySelectorAll('.katex').length") as? Int
        let injected = try await view.evaluateJavaScript("window.pageflowInjected === true") as? Bool
        XCTAssertEqual(tableCount, 1)
        XCTAssertEqual(formulaCount, 1)
        XCTAssertEqual(injected, false)
        var image = try await view.takeSnapshot(configuration: nil)
        for _ in 0..<30 {
            if Self.hasVisiblePreview(image) { break }
            try await Task.sleep(for: .milliseconds(100))
            image = try await view.takeSnapshot(configuration: nil)
        }
        XCTAssertTrue(Self.hasVisiblePreview(image), "Preview must contain opaque paper and visible content")
        let attachment = XCTAttachment(image: image)
        attachment.name = "MiniCPM-table-formula-preview"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private static func hasVisiblePreview(_ image: UIImage) -> Bool {
        guard let image = image.cgImage else { return false }
        var pixels = [UInt8](repeating: 0, count: 100 * 200 * 4)
        let rendered = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: 100, height: 200,
                bitsPerComponent: 8, bytesPerRow: 400, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: 100, height: 200))
            return true
        }
        guard rendered else { return false }
        let opaque = stride(from: 0, to: pixels.count, by: 4).filter { pixels[$0 + 3] > 200 }
        let ink = opaque.filter { pixels[$0] < 180 && pixels[$0 + 1] < 180 && pixels[$0 + 2] < 180 }
        return opaque.count > 1000 && ink.count > 30
    }

    private static func body(from stream: InputStream?) -> Data? {
        guard let stream else { return nil }
        stream.open(); defer { stream.close() }
        var result = Data(), buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            result.append(contentsOf: buffer.prefix(count))
        }
        return result
    }

    @MainActor
    private struct Fixture {
        let library: ScanLibrary
        let settings: CloudOCRSettings
        let defaultsName: String
        let base: URL
        let page: ScanPage
        func clean() {
            library.cancelCloudOCR()
            try? settings.saveAPIKey("")
            UserDefaults.standard.removePersistentDomain(forName: defaultsName)
            try? FileManager.default.removeItem(at: base)
        }
    }

    @MainActor
    private func makeLibrary(_ client: MiniCPMClient) throws -> Fixture {
        struct Index: Encodable { let documents: [ScanDocument]; let activeDocumentID: UUID; let recycledItems: [RecycledScanItem] }
        let name = "PageFlow-cloud-test-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        let settings = CloudOCRSettings(defaults: defaults, keychainService: name)
        try settings.saveAPIKey("unit-test-key")
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        let pages = base.appendingPathComponent("PageFlow/Pages")
        try FileManager.default.createDirectory(at: pages, withIntermediateDirectories: true)
        let page = ScanPage(id: UUID(), capturedAt: Date(), imageFileName: "test.jpg", recognizedText: "Original text")
        let image = UIGraphicsImageRenderer(size: CGSize(width: 120, height: 160)).image { context in
            UIColor.white.setFill(); context.fill(CGRect(x: 0, y: 0, width: 120, height: 160))
        }
        try XCTUnwrap(image.jpegData(compressionQuality: 0.9)).write(to: pages.appendingPathComponent(page.imageFileName))
        let document = ScanDocument(id: UUID(), title: "Cloud test", createdAt: Date(), pages: [page], watermarkText: nil)
        try JSONEncoder().encode(Index(documents: [document], activeDocumentID: document.id, recycledItems: []))
            .write(to: base.appendingPathComponent("PageFlow/library.json"))
        return Fixture(library: ScanLibrary(baseURL: base, cloudSettings: settings, cloudClient: client),
                       settings: settings, defaultsName: name, base: base, page: page)
    }

    @MainActor
    private func waitForCloud(_ library: ScanLibrary) async throws {
        for _ in 0..<100 {
            if library.pendingCloudOCRCount == 0 { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTFail("Cloud queue did not finish")
    }
}

private final class CloudOCRMockProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (Int, Data))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let (status, data) = try Self.handler!(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil,
                                           headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}
