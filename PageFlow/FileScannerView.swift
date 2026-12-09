import SwiftUI
import UIKit
import QuickLook

struct FileScannerView: View {
    @EnvironmentObject private var library: ScanLibrary
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var scanner = CameraScanner()
    @State private var showingPages = false
    @State private var showingTasks = false
    @State private var errorMessage: String?

    private var busy: Bool { scanner.isCapturing || library.pendingCaptureCount > 0 }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            CameraPreview(session: scanner.session, outline: scanner.pageOutline,
                          orientation: scanner.frameOrientation).ignoresSafeArea()
            VStack(spacing: 16) {
                Text(scanner.permissionDenied ? "请在系统设置中允许相机访问" : scanner.statusText)
                    .font(.subheadline.weight(.medium)).padding(12)
                    .background(.black.opacity(0.5), in: Capsule())
                Spacer()
                Text("让整张纸进入画面，绿框会在纸张四周保留余量")
                    .font(.caption).padding(10).background(.black.opacity(0.5), in: Capsule())
                HStack(spacing: 32) {
                    Button("补扫", systemImage: "camera") { scanner.captureManually() }
                        .disabled(busy || !scanner.isRunning)
                    Button {
                        scanner.autoEnabled.toggle()
                    } label: {
                        VStack(spacing: 8) {
                            Image(systemName: scanner.autoEnabled ? "pause.fill" : "play.fill")
                                .font(.system(size: 30)).frame(width: 80, height: 80)
                                .background(.green, in: Circle())
                            Text(scanner.autoEnabled ? "暂停" : "开始")
                        }
                    }
                    .disabled(busy || scanner.permissionDenied)
                    Button("已扫描", systemImage: "square.stack") { showingPages = true }
                        .disabled(busy || library.activePages.isEmpty)
                }
                .padding(.bottom, 24)
            }
            .padding(.horizontal, 16).foregroundStyle(.white)
        }
        .navigationTitle("文件扫描")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(busy)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                HStack {
                    Button { showingTasks = true } label: { Image(systemName: "folder") }
                        .accessibilityLabel("文件扫描任务").disabled(busy)
                    Button { showingPages = true } label: {
                        Label("\(library.activePages.count)", systemImage: "square.stack")
                    }
                    .accessibilityLabel("查看已扫描的 \(library.activePages.count) 页").disabled(busy)
                }
            }
        }
        .onAppear {
            library.openWorkflow(.documentScan)
            scanner.documentScanEnabled = true
            scanner.scansSpread = false
            scanner.storageBusy = busy
            scanner.onCapture = { payload in
                library.enqueueCapture(payload) { result in
                    switch result {
                    case .success: UINotificationFeedbackGenerator().notificationOccurred(.success)
                    case .failure(let error): errorMessage = error.localizedDescription
                    }
                }
            }
            updateCamera()
        }
        .onDisappear { scanner.autoEnabled = false; scanner.stop() }
        .onChange(of: scenePhase) { _, _ in updateCamera() }
        .onChange(of: showingPages) { _, _ in updateCamera() }
        .onChange(of: showingTasks) { _, _ in updateCamera() }
        .onChange(of: library.pendingCaptureCount) { _, count in scanner.storageBusy = count > 0 }
        .sheet(isPresented: $showingPages) { FilePagesView() }
        .sheet(isPresented: $showingTasks) { FileTasksView() }
        .alert("操作未完成", isPresented: Binding(get: { errorMessage != nil },
                                               set: { if !$0 { errorMessage = nil } })) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
    }

    private func updateCamera() {
        if scenePhase == .active && !showingPages && !showingTasks { scanner.start() }
        else { scanner.autoEnabled = false; scanner.stop() }
    }
}

private struct FileTasksView: View {
    @EnvironmentObject private var library: ScanLibrary
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List(library.documents.filter { $0.workflow == .documentScan }) { document in
                Button {
                    library.selectDocument(document.id)
                    dismiss()
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(document.title)
                            Text("\(document.pages.count) 页").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if document.id == library.activeDocumentID { Image(systemName: "checkmark") }
                    }
                }
            }
            .navigationTitle("文件扫描任务")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button("新建", systemImage: "plus") {
                        library.createDocument(workflow: .documentScan)
                        dismiss()
                    }
                }
            }
        }
    }
}

private struct FileShare: Identifiable {
    let id = UUID()
    let url: URL
}

struct FilePagesView: View {
    @EnvironmentObject private var library: ScanLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var enhanced = false
    @State private var exporting = false
    @State private var previewFile: FileShare?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("查看内容", selection: $enhanced) {
                    Text("原图预览").tag(false)
                    Text("画面增强").tag(true)
                }
                .pickerStyle(.segmented).padding()
                if library.activePages.isEmpty {
                    ContentUnavailableView("还没有扫描文件", systemImage: "doc.viewfinder",
                                           description: Text("返回扫描页，点击开始。"))
                } else {
                    ScrollView {
                        LazyVStack(spacing: 24) {
                            ForEach(Array(library.activePages.enumerated()), id: \.element.id) { index, page in
                                FilePageCard(page: page, number: index + 1, enhanced: enhanced)
                            }
                        }.padding()
                    }
                }
                if exporting { ProgressView("正在准备导出预览…").padding() }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("已扫描文件")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() }.disabled(exporting) }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("预览并导出 PDF", systemImage: "doc") { export(word: false) }
                        Button("预览并导出 Word · 扫描图片", systemImage: "doc.richtext") { export(word: true) }
                    } label: { Label("导出", systemImage: "square.and.arrow.up") }
                    .disabled(exporting || library.activePages.isEmpty || library.pendingCaptureCount > 0)
                }
            }
            .environment(\.isEnabled, !exporting)
            .interactiveDismissDisabled(exporting || library.pendingCaptureCount > 0)
            .fullScreenCover(item: $previewFile) { FileExportPreview(url: $0.url) }
            .alert("导出未完成", isPresented: Binding(get: { errorMessage != nil },
                                                  set: { if !$0 { errorMessage = nil } })) {
                Button("好", role: .cancel) { errorMessage = nil }
            } message: { Text(errorMessage ?? "") }
        }
    }

    private func export(word: Bool) {
        exporting = true
        let completion: (Result<URL, Error>) -> Void = { result in
            exporting = false
            switch result {
            case .success(let url): previewFile = FileShare(url: url)
            case .failure(let error): errorMessage = error.localizedDescription
            }
        }
        if word { library.enqueueImageWordExport(completion: completion) }
        else { library.enqueuePDFExport(paper: .a4, content: .originalImage, completion: completion) }
    }
}

private struct FilePreviewAssets: @unchecked Sendable {
    let image: UIImage?
}

private struct FilePageCard: View {
    @EnvironmentObject private var library: ScanLibrary
    let page: ScanPage
    let number: Int
    let enhanced: Bool
    @State private var image: UIImage?
    @State private var showingCrop = false
    @State private var showingPreview = false
    @State private var loaded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("第 \(number) 页").font(.headline)
            if let image {
                Button { showingPreview = true } label: {
                    Image(uiImage: image).resizable().scaledToFit()
                }
                .buttonStyle(.plain)
                .accessibilityLabel("全屏预览第 \(number) 页\(enhanced ? "增强图" : "原图")")
                Text("点击图片全屏查看，可双指缩放或双击放大")
                    .font(.caption).foregroundStyle(.secondary)
            } else if loaded {
                ContentUnavailableView("无法读取图像", systemImage: "photo.badge.exclamationmark")
            } else { ProgressView().frame(maxWidth: .infinity, minHeight: 200) }
            if !enhanced {
                Button("手动裁剪", systemImage: "crop") { showingCrop = true }
                    .buttonStyle(.bordered)
                    .disabled(library.previewURLs(for: page).source == nil || library.pendingCaptureCount > 0)
                Text("裁剪保存后，画面增强与导出文件会同步更新。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding().background(.background, in: RoundedRectangle(cornerRadius: 16))
        .task(id: "\(page.id)-\(enhanced)") { await loadPreview() }
        .sheet(isPresented: $showingCrop) { FileCropSheet(page: page) }
        .fullScreenCover(isPresented: $showingPreview) {
            FileImagePreview(page: page, number: number, enhanced: enhanced, initialImage: image)
        }
    }

    @MainActor private func loadPreview() async {
        image = nil
        loaded = false
        let urls = library.previewURLs(for: page)
        let isEnhanced = enhanced
        let corners = page.cropCorners ?? PagePoint.fullPage
        let turns = page.rotationQuarterTurns ?? 0
        let loaded = await Task.detached(priority: .userInitiated) {
            let preview: UIImage?
            if !isEnhanced, let sourceURL = urls.source {
                preview = try? ImageEditProcessing.render(sourceURL: sourceURL, corners: corners,
                                                          quarterTurns: turns, filter: .original, maximumPixels: 2_000_000)
            } else {
                preview = ImageEditProcessing.sourcePreview(at: urls.image, maximumSide: 2400)
            }
            return FilePreviewAssets(image: preview)
        }.value
        guard !Task.isCancelled else { return }
        image = loaded.image
        self.loaded = true
    }
}

private struct FileImagePreview: View {
    @EnvironmentObject private var library: ScanLibrary
    @Environment(\.dismiss) private var dismiss
    let page: ScanPage
    let number: Int
    let enhanced: Bool
    let initialImage: UIImage?
    @State private var fullImage: UIImage?

    var body: some View {
        NavigationStack {
            Group {
                if let image = fullImage ?? initialImage {
                    FileZoomableImage(image: image).ignoresSafeArea(edges: .bottom)
                } else { ContentUnavailableView("无法读取图像", systemImage: "photo") }
            }
            .background(.black)
            .navigationTitle("第 \(number) 页 · \(enhanced ? "画面增强" : "原图预览")")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } }
            }
        }
        .task {
            let urls = library.previewURLs(for: page)
            let corners = page.cropCorners ?? PagePoint.fullPage
            let turns = page.rotationQuarterTurns ?? 0
            let result = await Task.detached(priority: .userInitiated) {
                let image: UIImage?
                if !enhanced, let source = urls.source {
                    image = try? ImageEditProcessing.render(sourceURL: source, corners: corners,
                        quarterTurns: turns, filter: .original, maximumPixels: 12_000_000)
                } else {
                    image = ImageEditProcessing.sourcePreview(at: urls.image, maximumSide: 6000)
                }
                return FilePreviewAssets(image: image)
            }.value
            guard !Task.isCancelled else { return }
            fullImage = result.image
        }
    }
}

struct FileZoomableImage: UIViewRepresentable {
    let image: UIImage
    func makeUIView(context: Context) -> FileZoomScrollView { FileZoomScrollView() }
    func updateUIView(_ view: FileZoomScrollView, context: Context) { view.display(image) }
}

final class FileZoomScrollView: UIScrollView, UIScrollViewDelegate {
    private let imageView = UIImageView()
    private var previousSize = CGSize.zero
    private var needsFit = true

    init() {
        super.init(frame: .zero)
        delegate = self
        backgroundColor = .black
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        addSubview(imageView)
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(toggleZoom(_:)))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)
        accessibilityLabel = "扫描图片，双指缩放，放大后拖动查看，双击切换缩放"
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func display(_ image: UIImage) {
        guard imageView.image !== image else { return }
        zoomScale = 1
        imageView.image = image
        imageView.frame = CGRect(origin: .zero, size: image.size)
        contentSize = image.size
        needsFit = true
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let image = imageView.image, image.size.width > 0, image.size.height > 0,
              bounds.width > 0, bounds.height > 0 else { return }
        if needsFit || previousSize != bounds.size {
            previousSize = bounds.size
            needsFit = false
            minimumZoomScale = min(bounds.width / image.size.width, bounds.height / image.size.height)
            maximumZoomScale = max(minimumZoomScale * 8, 1)
            zoomScale = minimumZoomScale
        }
        centerImage()
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { centerImage() }
    private func centerImage() {
        contentInset = UIEdgeInsets(top: max(0, (bounds.height - imageView.frame.height) / 2),
            left: max(0, (bounds.width - imageView.frame.width) / 2),
            bottom: max(0, (bounds.height - imageView.frame.height) / 2),
            right: max(0, (bounds.width - imageView.frame.width) / 2))
    }
    @objc private func toggleZoom(_ gesture: UITapGestureRecognizer) {
        if zoomScale > minimumZoomScale * 1.05 { setZoomScale(minimumZoomScale, animated: true) }
        else {
            let scale = min(maximumZoomScale, minimumZoomScale * 3)
            let point = gesture.location(in: imageView)
            zoom(to: CGRect(x: point.x - bounds.width / scale / 2,
                            y: point.y - bounds.height / scale / 2,
                            width: bounds.width / scale, height: bounds.height / scale), animated: true)
        }
    }
}

private struct FileExportPreview: View {
    @Environment(\.dismiss) private var dismiss
    let url: URL
    @State private var sharing = false
    var body: some View {
        NavigationStack {
            FileDocumentPreview(url: url)
                .navigationTitle("导出预览")
                .navigationBarTitleDisplayMode(.inline)
                .safeAreaInset(edge: .bottom) {
                    Text("请先检查全部页面，确认后点击右上角导出。")
                        .font(.footnote).frame(maxWidth: .infinity).padding().background(.bar)
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("返回") { dismiss() } }
                    ToolbarItem(placement: .primaryAction) {
                        Button("确认导出", systemImage: "square.and.arrow.up") { sharing = true }
                    }
                }
                .sheet(isPresented: $sharing) { ShareSheet(url: url) }
        }
    }
}

private struct FileDocumentPreview: UIViewControllerRepresentable {
    let url: URL
    func makeCoordinator() -> Coordinator { Coordinator(url: url) }
    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }
    func updateUIViewController(_ controller: QLPreviewController, context: Context) {}
    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            url as NSURL
        }
    }
}

private struct FileCropSheet: View {
    @EnvironmentObject private var library: ScanLibrary
    @Environment(\.dismiss) private var dismiss
    let page: ScanPage
    @State private var source: UIImage?
    @State private var loaded = false

    var body: some View {
        Group {
            if let source {
                CropEditorView(image: source, initialCorners: page.cropCorners) { corners, completion in
                    library.enqueueCrop(pageID: page.id, corners: corners) { completion($0.map { _ in () }) }
                }
            } else {
                NavigationStack {
                    Group {
                        if loaded { ContentUnavailableView("无法读取裁剪原图", systemImage: "photo.badge.exclamationmark") }
                        else { ProgressView("正在读取原图…") }
                    }
                    .navigationTitle("手动裁剪")
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
                }
            }
        }
        .interactiveDismissDisabled(library.pendingCaptureCount > 0)
        .task {
            let url = library.previewURLs(for: page).source
            let result = await Task.detached(priority: .userInitiated) {
                FilePreviewAssets(image: url.flatMap { ImageEditProcessing.sourcePreview(at: $0, maximumSide: 2400) })
            }.value
            guard !Task.isCancelled else { return }
            source = result.image
            loaded = true
        }
    }
}
