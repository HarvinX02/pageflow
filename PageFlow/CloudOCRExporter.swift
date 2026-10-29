import Foundation

enum CloudOCRExportFormat: String, CaseIterable, Identifiable {
    case html, markdown, json
    var id: String { rawValue }
    var title: String {
        switch self { case .html: "网页文档 · HTML"; case .markdown: "Markdown"; case .json: "结构化数据 · JSON" }
    }
    var fileExtension: String { self == .markdown ? "md" : rawValue }
}

struct CloudOCRExportPage: Codable, Sendable {
    let pageNumber: Int
    let result: MiniCPMResult
}

enum CloudOCRExporter {
    private struct Document: Encodable {
        let model = "MiniCPM-OCR-1.0"
        let title: String
        let pages: [CloudOCRExportPage]
    }

    static func write(_ pages: [CloudOCRExportPage], title: String,
                      format: CloudOCRExportFormat, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        switch format {
        case .html:
            try html(pages, title: title).write(to: url, atomically: true, encoding: .utf8)
        case .markdown:
            let body = pages.map { page in
                let warning = page.result.failedBlockCount > 0 ? "> 部分区域识别失败，请对照原图。\n\n" : ""
                return "# 第 \(page.pageNumber) 页\n\n" + warning + page.result.markdown
            }.joined(separator: "\n\n---\n\n")
            try body.write(to: url, atomically: true, encoding: .utf8)
        case .json:
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(Document(title: title, pages: pages)).write(to: url, options: .atomic)
        }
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
        @media print{body{padding:0}section:last-child{break-after:auto}}
        </style></head><body><main id="content"></main>
        <script type="application/json" id="ocr-data">\(payload)</script><script>\(script)</script>
        </body></html>
        """
    }
}
