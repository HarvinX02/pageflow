import Foundation
import UIKit
import WebKit

enum CloudOCRExportFormat: String, CaseIterable, Identifiable {
    case pdf, html, markdown, json
    var id: String { rawValue }
    var title: String {
        switch self {
        case .pdf: "查看 PDF"
        case .html: "网页文档 · HTML"
        case .markdown: "Markdown"
        case .json: "结构化数据 · JSON"
        }
    }
    var fileExtension: String { self == .markdown ? "md" : rawValue }
}

struct CloudOCRExportPage: Codable, Equatable, Sendable {
    let pageNumber: Int
    let result: MiniCPMResult
}

enum CloudOCRExporter {
    private struct Document: Encodable {
        let model: String
        let title: String
        let pages: [CloudOCRExportPage]

        init(title: String, pages: [CloudOCRExportPage]) {
            self.title = title
            self.pages = pages
            let models = Set(pages.map { $0.result.region.modelID })
            model = models.count == 1 ? (models.first ?? "unknown") : "mixed"
        }
    }

    static func write(_ pages: [CloudOCRExportPage], title: String,
                      format: CloudOCRExportFormat, to url: URL) async throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        switch format {
        case .pdf:
            let data = try await CloudOCRRenderer.pdf(source: html(pages, title: title))
            try Task.checkCancellation()
            try data.write(to: url, options: .atomic)
        case .html:
            let document = try await CloudOCRRenderer.staticHTML(source: html(pages, title: title))
            try Task.checkCancellation()
            try document.write(to: url, atomically: true, encoding: .utf8)
        case .markdown:
            try markdown(pages).write(to: url, atomically: true, encoding: .utf8)
        case .json:
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(Document(title: title, pages: pages)).write(to: url, options: .atomic)
        }
    }

    static func markdown(_ pages: [CloudOCRExportPage]) -> String {
        pages.map { page in
            let heading = pages.count > 1 ? "## 第 \(page.pageNumber) 页\n\n" : ""
            let warning = page.result.failedBlockCount > 0 ? "> 部分区域识别失败，请对照原图。\n\n" : ""
            let notices = (page.result.warnings ?? []).map { "> " + $0.replacingOccurrences(of: "\n", with: " ") + "\n\n" }.joined()
            return heading + warning + notices + page.result.markdown
        }.joined(separator: "\n\n---\n\n")
    }

    static func html(_ pages: [CloudOCRExportPage], title: String) throws -> String {
        guard let resources = Bundle.main.url(forResource: "CloudOCRWeb", withExtension: nil) else {
            throw MiniCPMError.invalidResponse
        }
        let script = try String(contentsOf: resources.appendingPathComponent("preview.js"), encoding: .utf8)
            .replacingOccurrences(of: "</script", with: "<\\/script", options: .caseInsensitive)
        let css = try String(contentsOf: resources.appendingPathComponent("katex.css"), encoding: .utf8)
        let encoded = try JSONEncoder().encode(Document(title: title, pages: pages))
        let payload = String(decoding: encoded, as: UTF8.self)
            .replacingOccurrences(of: "<", with: "\\u003c")
            .replacingOccurrences(of: ">", with: "\\u003e")
            .replacingOccurrences(of: "&", with: "\\u0026")
        return """
        <!doctype html><html lang="zh-CN"><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; font-src data:; img-src data:; connect-src 'none'; base-uri 'none'; form-action 'none'">
        <style>\(css)
        *{box-sizing:border-box}html{color-scheme:light}body{margin:0;padding:18px;color:#202428;background:#fff;font:16px/1.65 -apple-system,BlinkMacSystemFont,sans-serif;letter-spacing:0}
        section{max-width:900px;margin:0 auto 32px;break-after:page}h2{font-size:16px;color:#59616a;margin:0 0 18px}p{overflow-wrap:anywhere}
        .document-body{overflow-x:auto}table{border-collapse:collapse;max-width:100%;margin:12px 0}td,th{border:1px solid #b9c0c8;padding:6px 10px;overflow-wrap:anywhere}
        th{background:#eef3f0}pre{white-space:pre-wrap;overflow-wrap:anywhere}img,svg{max-width:100%}.katex-display{overflow-x:auto;overflow-y:hidden;padding:6px 0}.warning{color:#a53a26;font-size:14px}
        @media print{body{padding:0}section{max-width:none;margin:0;break-after:page}.document-body{overflow:visible}thead{display:table-header-group}tr,pre,.katex-display{break-inside:avoid}img{max-height:770px;object-fit:contain;break-inside:avoid}section:last-child{break-after:auto}}
        </style></head><body><main id="content"></main>
        <script type="application/json" id="ocr-data">\(payload)</script><script>\(script)</script>
        </body></html>
        """
    }
}

@MainActor
private enum CloudOCRRenderer {
    static func staticHTML(source: String) async throws -> String {
        try await withDocument(source) { webView in
            let value = try await webView.callAsyncJavaScript("""
                const copy = document.documentElement.cloneNode(true);
                copy.querySelectorAll('script').forEach(node => node.remove());
                copy.querySelector('meta[http-equiv="Content-Security-Policy"]').content =
                    "default-src 'none'; script-src 'none'; style-src 'unsafe-inline'; font-src data:; img-src data:; connect-src 'none'; base-uri 'none'; form-action 'none'";
                return '<!doctype html>' + copy.outerHTML;
                """, arguments: [:], in: nil, contentWorld: .page)
            guard let html = value as? String, !html.isEmpty else { throw MiniCPMError.invalidResponse }
            return html
        }
    }

    static func pdf(source: String) async throws -> Data {
        try await withDocument(source) { webView in
            _ = try await webView.callAsyncJavaScript("""
                document.body.style.padding = '0';
                document.querySelectorAll('table, .katex-display').forEach(element => {
                    if (element.scrollWidth > 539) element.style.zoom = String(539 / element.scrollWidth);
                });
                return true;
                """, arguments: [:], in: nil, contentWorld: .page)
            let renderer = EnhancedPDFPageRenderer()
            renderer.addPrintFormatter(webView.viewPrintFormatter(), startingAtPageAt: 0)
            renderer.prepare(forDrawingPages: NSRange(location: 0, length: renderer.numberOfPages))
            guard (1...2000).contains(renderer.numberOfPages) else { throw CloudOCRRenderError.tooManyPages }
            try Task.checkCancellation()
            return UIGraphicsPDFRenderer(bounds: renderer.paperRect).pdfData { context in
                for index in 0..<renderer.numberOfPages {
                    context.beginPage()
                    renderer.drawPage(at: index, in: context.pdfContextBounds)
                }
            }
        }
    }

    private static func withDocument<T>(_ source: String,
                                         output: (WKWebView) async throws -> T) async throws -> T {
        guard let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .filter({ $0.activationState == .foregroundActive || $0.activationState == .foregroundInactive })
            .flatMap(\.windows).first(where: { $0.isKeyWindow }) else { throw CloudOCRRenderError.foregroundRequired }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 539, height: 770), configuration: configuration)
        // Attach behind the app so WebKit paints fonts and print content without interrupting the user.
        window.insertSubview(view, at: 0)
        defer { view.stopLoading(); view.removeFromSuperview() }
        view.loadHTMLString(source, baseURL: nil)
        let deadline = Date().addingTimeInterval(60)
        var ready = false
        while Date() < deadline {
            try Task.checkCancellation()
            guard let state = window.windowScene?.activationState,
                  state == .foregroundActive || state == .foregroundInactive else {
                throw CloudOCRRenderError.foregroundRequired
            }
            if (try? await view.evaluateJavaScript("window.pageflowPreviewReady === true")) as? Bool == true {
                ready = true
                break
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        guard ready else { throw CloudOCRRenderError.timedOut }
        _ = try await view.callAsyncJavaScript("""
            await Promise.race([
                (async () => {
                    document.body.getBoundingClientRect();
                    await document.fonts.ready;
                    await Promise.all(Array.from(document.images, image => image.decode()));
                    document.body.getBoundingClientRect();
                })(),
                new Promise((_, reject) => setTimeout(() => reject(new Error('Layout timeout')), 15000))
            ]);
            return true;
            """, arguments: [:], in: nil, contentWorld: .page)
        try Task.checkCancellation()
        return try await output(view)
    }
}

@MainActor
private final class EnhancedPDFPageRenderer: UIPrintPageRenderer {
    override var paperRect: CGRect { CGRect(x: 0, y: 0, width: 595, height: 842) }
    override var printableRect: CGRect { paperRect.insetBy(dx: 28, dy: 36) }
}

private enum CloudOCRRenderError: LocalizedError {
    case foregroundRequired, timedOut, tooManyPages
    var errorDescription: String? {
        switch self {
        case .foregroundRequired: "请返回应用前台后重试导出。"
        case .timedOut: "增强文档排版超时，请分批导出后重试。"
        case .tooManyPages: "增强 PDF 页数超出限制，请分批导出。"
        }
    }
}
