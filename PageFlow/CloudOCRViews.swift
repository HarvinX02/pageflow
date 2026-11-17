import SwiftUI
import PDFKit
import WebKit

struct CloudOCRSettingsView: View {
    @EnvironmentObject private var library: ScanLibrary
    @EnvironmentObject private var settings: CloudOCRSettings
    @Environment(\.dismiss) private var dismiss
    @State private var keyDraft = ""
    @State private var showingConsent = false
    @State private var showingDeleteKey = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("识别服务") {
                    Picker("模型与站点", selection: $settings.region) {
                        ForEach(MiniCPMRegion.allCases) { Text($0.title).tag($0) }
                    }
                    .onChange(of: settings.region) { _, _ in
                        library.cancelCloudOCR()
                        keyDraft = ""
                    }
                    if !settings.region.isOXR {
                        LabeledContent("API Key", value: settings.apiKey() == nil ? "未配置" : "已保存")
                        SecureField("输入当前站点的 API Key", text: $keyDraft)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button("保存 API Key", systemImage: "key") {
                            do { try settings.saveAPIKey(keyDraft); keyDraft = ""; message = "API Key 已保存。" }
                            catch { message = error.localizedDescription }
                        }
                        .disabled(keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        Link(destination: settings.region.keysURL) { Label("获取 API Key", systemImage: "arrow.up.right.square") }
                        if settings.apiKey() != nil {
                            Button("移除 API Key", systemImage: "trash", role: .destructive) { showingDeleteKey = true }
                        }
                    }
                    LabeledContent("识别模型", value: settings.region.modelName)
                }
                Section {
                    Toggle("允许上传扫描页", isOn: Binding(
                        get: { settings.uploadAuthorized },
                        set: { enabled in
                            if enabled { showingConsent = true }
                            else { library.cancelCloudOCR(); settings.revokeUploads() }
                        }))
                    Toggle("新页面自动增强", isOn: $settings.automaticallyEnhance)
                        .disabled(!settings.uploadAuthorized || !settings.isReady)
                } footer: {
                    Text("开启后，所选扫描图片将发送至 \(settings.region.provider) 云端处理。切换服务须重新授权。")
                }
                Section {
                    Link(settings.region.isOXR ? "OXR 服务说明" : "价格与额度", destination: settings.region.documentationURL)
                } footer: {
                    Text(settings.region.isOXR ? "OXR 官方免费体验无需 API Key，可能排队、限流或停止服务，无稳定性保证。" : "API Key 仅保存在本机钥匙串。价格、额度及数据处理规则以服务提供方条款为准。")
                }
                Section {
                    NavigationLink("隐私说明") { CloudOCRPrivacyView() }
                }
            }
            .navigationTitle("增强识别设置").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() } } }
            .alert("允许发送扫描图片？", isPresented: $showingConsent) {
                Button("允许") { settings.authorizeUploads() }
                Button("取消", role: .cancel) {}
            } message: { Text("增强识别会把扫描图片发送至 \(settings.region.title)（\(settings.region.apiURL.host ?? "")），文档内容将离开本机。") }
            .confirmationDialog("移除当前站点的 API Key？", isPresented: $showingDeleteKey) {
                Button("移除", role: .destructive) {
                    do { library.cancelCloudOCR(); try settings.saveAPIKey(""); settings.automaticallyEnhance = false }
                    catch { message = error.localizedDescription }
                }
            }
            .alert("增强识别", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("好", role: .cancel) { message = nil }
            } message: { Text(message ?? "") }
        }
    }
}

struct CloudOCRRequestButton: View {
    @EnvironmentObject private var library: ScanLibrary
    @EnvironmentObject private var settings: CloudOCRSettings
    let pageIDs: Set<UUID>
    var title = "增强识别"
    var replacingResults = false
    @State private var showingConsent = false
    @State private var showingSettings = false
    @State private var errorMessage: String?

    var body: some View {
        Button(title, systemImage: "cloud") {
            if !settings.isReady { showingSettings = true }
            else if !settings.uploadAuthorized { showingConsent = true }
            else { submit() }
        }
        .disabled(pageIDs.isEmpty)
        .sheet(isPresented: $showingSettings) { CloudOCRSettingsView() }
        .alert("将 \(pageIDs.count) 页发送至 \(settings.region.provider)？", isPresented: $showingConsent) {
            Button("允许并识别") { settings.authorizeUploads(); submit() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("所选扫描图片将发送至\(settings.region.title)进行云端识别。文档内容会离开本机，现有校对文字会保留。")
        }
        .alert("增强识别未开始", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("好", role: .cancel) { errorMessage = nil }
            } message: { Text(errorMessage ?? "") }
    }

    private func submit() {
        do { try library.enhancePages(pageIDs, replacingResults: replacingResults) }
        catch { errorMessage = error.localizedDescription }
    }
}

struct CloudOCRDocumentView: View {
    @EnvironmentObject private var library: ScanLibrary
    @EnvironmentObject private var settings: CloudOCRSettings
    @Environment(\.dismiss) private var dismiss
    @State private var showingSettings = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("识别服务", selection: $settings.region) {
                        ForEach(MiniCPMRegion.allCases) { Text($0.title).tag($0) }
                    }
                    CloudOCRRequestButton(pageIDs: Set(library.activePages.filter {
                        $0.enhancement(for: settings.region) == nil && library.cloudOCRStates[$0.id]?.isPending != true
                    }.map(\.id)), title: "识别未完成的页面")
                    if library.pendingCloudOCRCount > 0 {
                        Button("取消增强识别", systemImage: "xmark.circle", role: .destructive) { library.cancelCloudOCR() }
                    }
                }
                Section {
                    ForEach(Array(library.activePages.enumerated()), id: \.element.id) { index, page in
                        NavigationLink {
                            CloudOCRPagePanel(pageID: page.id)
                                .navigationTitle("第 \(index + 1) 页 · 增强识别").navigationBarTitleDisplayMode(.inline)
                        } label: {
                            HStack(spacing: 12) {
                                PageThumbnail(page: page, size: CGSize(width: 44, height: 58))
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("第 \(index + 1) 页")
                                    Text(library.cloudOCRStates[page.id]?.title ?? (page.enhancement(for: settings.region) == nil ? "未增强" : "\(settings.region.modelName) · 已保存"))
                                        .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                }
                                if library.cloudOCRStates[page.id]?.isPending == true { ProgressView() }
                            }
                        }
                    }
                }
            }
            .navigationTitle("增强识别").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("完成") { dismiss() } }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    CloudOCRExportMenu()
                    Button { showingSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("增强识别设置")
                }
            }
            .sheet(isPresented: $showingSettings) { CloudOCRSettingsView() }
        }
    }
}

struct CloudOCRPagePanel: View {
    @EnvironmentObject private var library: ScanLibrary
    @EnvironmentObject private var settings: CloudOCRSettings
    let pageID: UUID
    @State private var displayMode = 0
    @State private var html: String?
    @State private var previewError: String?
    @State private var pdfFile: CloudOCRSharedFile?
    @State private var pdfError: String?
    private var page: ScanPage? { library.activePages.first { $0.id == pageID } }
    private var state: CloudOCRState? { library.cloudOCRStates[pageID] }
    private var result: MiniCPMResult? { page?.enhancement(for: settings.region) }

    var body: some View {
        VStack(spacing: 0) {
            Picker("识别服务", selection: $settings.region) {
                ForEach(MiniCPMRegion.allCases) { Text($0.title).tag($0) }
            }.padding(.horizontal, 16)
            HStack {
                CloudOCRRequestButton(pageIDs: [pageID], title: result == nil ? "增强识别" : "重新增强",
                                      replacingResults: true)
                    .disabled(state?.isPending == true || page == nil)
                Spacer()
                if state?.isPending == true {
                    Button { library.cancelCloudOCR(pageIDs: [pageID]) } label: { Image(systemName: "xmark.circle") }
                        .accessibilityLabel("取消此页增强识别")
                }
                CloudOCRExportMenu(pageIDs: [pageID])
            }.padding(.horizontal, 16).padding(.vertical, 12)
            if let state {
                HStack {
                    if state.isPending { ProgressView() }
                    Text(state.title).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                }.padding(.horizontal, 16).padding(.bottom, 10)
            }
            if let result {
                Picker("增强结果", selection: $displayMode) {
                    Text("文档").tag(0); Text("PDF").tag(1); Text("源码").tag(2)
                }.pickerStyle(.segmented).padding(.horizontal, 16).padding(.bottom, 10)
                if result.failedBlockCount > 0 {
                    Label("\(result.failedBlockCount) 个区域识别失败，请对照原图。", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.red).padding(.horizontal, 16)
                }
                ForEach(Array((result.warnings ?? []).prefix(3).enumerated()), id: \.offset) { _, warning in
                    Text(warning).font(.caption).foregroundStyle(.secondary).lineLimit(3).padding(.horizontal, 16)
                }
                if !result.hasContent {
                    ContentUnavailableView("未识别到文字", systemImage: "doc.text")
                } else if displayMode == 2 {
                    let number = (library.activePages.firstIndex { $0.id == pageID } ?? 0) + 1
                    ScrollView { Text(CloudOCRExporter.markdown([CloudOCRExportPage(pageNumber: number, result: result)]))
                        .font(.system(size: 14, design: .monospaced))
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(16) }
                } else if displayMode == 1 {
                    if let pdfFile {
                        CloudOCRPDFView(url: pdfFile.url)
                    } else if let pdfError {
                        ContentUnavailableView(pdfError, systemImage: "doc.richtext")
                    } else {
                        ProgressView("正在生成 PDF").frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                } else if let html { CloudOCRWebView(html: html) }
                else if let previewError { ContentUnavailableView(previewError, systemImage: "doc.text") }
                else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
            } else {
                ContentUnavailableView(state?.isPending == true ? "等待增强结果" : "暂无增强结果", systemImage: "doc.text.magnifyingglass")
            }
        }
        .task(id: result) {
            html = nil; previewError = nil
            guard let result else { return }
            let number = (library.activePages.firstIndex { $0.id == pageID } ?? 0) + 1
            do {
                let generated = try await Task.detached(priority: .userInitiated) {
                    try CloudOCRExporter.html([CloudOCRExportPage(pageNumber: number, result: result)], title: "增强识别")
                }.value
                guard !Task.isCancelled else { return }
                html = generated
            } catch { previewError = error.localizedDescription }
        }
        .task(id: displayMode == 1 ? result : nil) {
            guard displayMode == 1, result != nil else { return }
            pdfFile = nil; pdfError = nil
            let exportResult = await withCheckedContinuation { continuation in
                library.enqueueEnhancedExport(pageIDs: [pageID], format: .pdf) {
                    continuation.resume(returning: $0)
                }
            }
            guard !Task.isCancelled else { return }
            switch exportResult {
            case .success(let url): pdfFile = CloudOCRSharedFile(url: url)
            case .failure(let error): pdfError = error.localizedDescription
            }
        }
    }
}

struct CloudOCRExportMenu: View {
    @EnvironmentObject private var library: ScanLibrary
    @EnvironmentObject private var settings: CloudOCRSettings
    var pageIDs: Set<UUID>? = nil
    @State private var exporting = false
    @State private var sharedFile: CloudOCRSharedFile?
    @State private var pdfFile: CloudOCRSharedFile?
    @State private var errorMessage: String?
    private var available: Bool {
        let selected = library.activePages.filter { pageIDs?.contains($0.id) ?? true }
        return !selected.isEmpty && selected.allSatisfy { $0.enhancement(for: settings.region) != nil }
    }

    var body: some View {
        Menu {
            ForEach(CloudOCRExportFormat.allCases) { format in
                Button(format.title, systemImage: "doc") {
                    exporting = true
                    library.enqueueEnhancedExport(pageIDs: pageIDs, format: format) { result in
                        exporting = false
                        switch result {
                        case .success(let url):
                            if format == .pdf { pdfFile = CloudOCRSharedFile(url: url) }
                            else { sharedFile = CloudOCRSharedFile(url: url) }
                        case .failure(let error): errorMessage = error.localizedDescription
                        }
                    }
                }
            }
        } label: {
            if exporting { ProgressView() }
            else { Image(systemName: "square.and.arrow.up") }
        }
        .accessibilityLabel("导出增强结果")
        .frame(width: 32, height: 32)
        .disabled(exporting || !available)
        .sheet(item: $sharedFile) { ShareSheet(url: $0.url) }
        .sheet(item: $pdfFile) { CloudOCRPDFSheet(url: $0.url) }
        .alert("导出未完成", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("好", role: .cancel) { errorMessage = nil }
            } message: { Text(errorMessage ?? "") }
    }
}

private struct CloudOCRPDFSheet: View {
    @Environment(\.dismiss) private var dismiss
    let url: URL
    var body: some View {
        NavigationStack {
            CloudOCRPDFView(url: url)
                .navigationTitle("增强 PDF").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { dismiss() } label: { Image(systemName: "xmark") }
                            .accessibilityLabel("关闭 PDF")
                    }
                }
                .safeAreaInset(edge: .bottom) {
                    ShareLink(item: url) {
                        Label("导出 PDF", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent).padding(16).background(.regularMaterial)
                }
        }
    }
}

private struct CloudOCRPDFView: UIViewRepresentable {
    let url: URL
    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.backgroundColor = .secondarySystemBackground
        return view
    }
    func updateUIView(_ view: PDFView, context: Context) {
        if view.document?.documentURL != url { view.document = PDFDocument(url: url) }
    }
}

private struct CloudOCRSharedFile: Identifiable {
    let id = UUID()
    let url: URL
}

private struct CloudOCRPrivacyView: View {
    var body: some View {
        List {
            Section("本地扫描") {
                Text("相机采集、本地 OCR 和页面判重在设备上执行。默认不上传扫描内容。")
            }
            Section("云端增强识别") {
                Text("经你允许后，提交增强识别的扫描图片会通过 HTTPS 发送至所选服务。图片可能包含个人或机密信息。切换服务会停止原队列并要求重新授权。")
                Text("MiniCPM 使用 api.modelbest.cn / api.modelbest.ai；SoMark OXR 免费体验使用 free-oxr.somark.cn / free-oxr.somark.ai，无需密钥。云端数据保存和处理规则以各服务条款为准。")
                Text("启用新页面自动增强后，新保存的扫描页或导入页将自动提交。关闭允许上传会取消本机待处理请求；已经送达云端的数据无法通过取消请求撤回。")
            }
            Section("密钥与结果") {
                Text("API Key 仅保存在本机钥匙串，并用于向所选站点鉴权，不包含在任务备份或导出文件中。")
                Text("MiniCPM 与 OXR 结果分别保存在本机，随任务备份和恢复。现有校对文字独立保留；分享或导出由你主动发起。")
            }
        }
        .navigationTitle("隐私说明").navigationBarTitleDisplayMode(.inline)
    }
}

private struct CloudOCRWebView: UIViewRepresentable {
    let html: String
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.loadHTMLString(html, baseURL: nil)
        context.coordinator.loadedHTML = html
        return view
    }
    func updateUIView(_ view: WKWebView, context: Context) {
        if context.coordinator.loadedHTML != html {
            context.coordinator.loadedHTML = html
            view.loadHTMLString(html, baseURL: nil)
        }
    }
    final class Coordinator: NSObject, WKNavigationDelegate {
        var loadedHTML = ""
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            decisionHandler(navigationAction.request.url?.scheme == "about" ? .allow : .cancel)
        }
    }
}
