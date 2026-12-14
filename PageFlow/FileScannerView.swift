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
    @AppStorage("pageflow.feedback") private var feedback = true
    @AppStorage("pageflow.manual") private var manual = false
    @State private var position = 0
    @State private var firstStart = true
    @State private var fromHome: Bool
    @Environment(\.dismiss) private var dismiss

    init(reviewFirst: Bool = false) {
        _showingPages = State(initialValue: reviewFirst)
        _fromHome = State(initialValue: reviewFirst)
    }

    private var replacing: Bool { library.replacementTargetPageID != nil }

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
                Text(replacing ? "重扫第 \(position + 1) 页 · 保存前保留原页" : "让整张纸进入画面，绿框会在纸张四周保留余量")
                    .font(.caption).padding(10).background(.black.opacity(0.5), in: Capsule())
                HStack {
                    Button { scanner.autoEnabled.toggle() } label: {
                        VStack(spacing: 8) {
                            Image(systemName: scanner.autoEnabled ? "pause.circle" : "viewfinder")
                            Text(scanner.autoEnabled ? "暂停自动" : "开启自动").font(.caption)
                        }.frame(maxWidth: .infinity, minHeight: 54)
                    }.disabled(busy || replacing || scanner.permissionDenied)
                    Button { scanner.captureManually() } label: {
                        VStack(spacing: 8) {
                            Circle().fill(.white).frame(width: 64, height: 64).padding(4)
                                .overlay(Circle().stroke(.white, lineWidth: 2))
                            Text(replacing ? "重扫此页" : (scanner.autoEnabled ? "手动补扫" : "手动拍摄")).font(.caption)
                        }
                    }.disabled(busy || !scanner.isRunning)
                    Button {
                        if replacing { library.cancelReplacement() }
                        else { position = max(0, library.activePages.count - 1) }
                        showingPages = true
                    } label: {
                        VStack(spacing: 8) {
                            Image(systemName: replacing ? "xmark.circle" : "square.stack")
                            Text(replacing ? "取消重扫" : "已扫描 \(library.activePages.count) 页").font(.caption)
                        }.frame(maxWidth: .infinity, minHeight: 54)
                    }.disabled(busy || library.activePages.isEmpty)
                }
                .padding(.vertical, 16).background(.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 18))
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
                }.disabled(replacing)
            }
        }
        .onAppear {
            library.openWorkflow(.documentScan)
            scanner.documentScanEnabled = true
            scanner.scansSpread = false
            scanner.storageBusy = busy
            scanner.onCapture = { payload in
                let replacement = replacing
                library.enqueueCapture(payload) { result in
                    switch result {
                    case .success:
                        if feedback { UINotificationFeedbackGenerator().notificationOccurred(.success) }
                        if replacement { showingPages = true }
                    case .failure(let error): errorMessage = error.localizedDescription
                    }
                }
            }
            updateCamera()
        }
        .onDisappear { scanner.autoEnabled = false; scanner.stop(); library.cancelReplacement() }
        .onChange(of: scenePhase) { _, _ in updateCamera() }
        .onChange(of: showingPages) { _, visible in
            if !visible && fromHome && !replacing { dismiss() } else { updateCamera() }
        }
        .onChange(of: showingTasks) { _, _ in updateCamera() }
        .onChange(of: library.pendingCaptureCount) { _, count in scanner.storageBusy = count > 0 }
        .sheet(isPresented: $showingPages) { FilePagesView(position: $position, addPage: { fromHome = false; showingPages = false }) }
        .sheet(isPresented: $showingTasks) { FileTasksView() }
        .alert("操作未完成", isPresented: Binding(get: { errorMessage != nil },
                                               set: { if !$0 { errorMessage = nil } })) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
    }

    private func updateCamera() {
        if scenePhase == .active && !showingPages && !showingTasks {
            scanner.start()
            if firstStart { scanner.autoEnabled = !manual && !replacing; firstStart = false }
        }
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
    @Binding var position: Int
    let addPage: () -> Void
    @State private var enhanced = true
    @State private var cropPage: ScanPage?
    @State private var deleting = false
    @State private var arranging = false
    @State private var options = false
    @State private var word = false
    @State private var paper = PDFPaper.a4
    @State private var name = ""
    @State private var first = 1
    @State private var last = 1
    @State private var exporting = false
    @State private var previewFile: FileShare?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !arranging { Picker("查看内容", selection: $enhanced) {
                    Text("原图预览").tag(false)
                    Text("画面增强").tag(true)
                }
                .pickerStyle(.segmented).padding(12) }
                if library.activePages.isEmpty {
                    ContentUnavailableView("还没有扫描文件", systemImage: "doc.viewfinder",
                                           description: Text("点击下方按钮拍摄第一页。"))
                    Button("添加页面", systemImage: "plus", action: addPage).buttonStyle(.borderedProminent).padding()
                } else {
                    if arranging { grid }
                    else {
                        FilePageCard(page: library.activePages[index], number: index + 1, enhanced: enhanced)
                            .id(library.activePages[index].id).frame(maxWidth: .infinity, maxHeight: .infinity)
                        strip
                    }
                    tools.disabled(library.pendingCaptureCount > 0)
                }
                if exporting { ProgressView("正在准备导出预览…").padding() }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(arranging ? "整理页面" : (library.activeDocument?.title ?? "已扫描文件"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(arranging ? "完成" : "返回") {
                    if arranging { arranging = false } else { dismiss() }
                }.disabled(exporting) }
                ToolbarItem(placement: .primaryAction) {
                    Button("导出") {
                        name = library.activeDocument?.title ?? "扫描文档"
                        first = 1; last = library.activePages.count; options = true
                    }
                    .disabled(exporting || library.activePages.isEmpty || library.pendingCaptureCount > 0)
                }
            }
            .disabled(exporting)
            .sheet(item: $cropPage) { FileCropSheet(page: $0) }
            .navigationDestination(isPresented: $options) { exportSettings }
            .confirmationDialog("将第 \(index + 1) 页移到回收站？", isPresented: $deleting, titleVisibility: .visible) {
                Button("移到回收站", role: .destructive) {
                    guard !library.activePages.isEmpty else { return }
                    perform { try library.removePage(library.activePages[index].id); position = index }
                }
            }
            .interactiveDismissDisabled(exporting || library.pendingCaptureCount > 0)
            .fullScreenCover(item: $previewFile) { FileExportPreview(url: $0.url) }
            .alert("操作未完成", isPresented: Binding(get: { errorMessage != nil },
                                                  set: { if !$0 { errorMessage = nil } })) {
                Button("好", role: .cancel) { errorMessage = nil }
            } message: { Text(errorMessage ?? "") }
        }
    }

    private var index: Int { max(0, min(position, library.activePages.count - 1)) }

    private func perform(_ action: () throws -> Void) {
        do { try action() } catch { errorMessage = error.localizedDescription }
    }

    private func thumbnail(_ number: Int, _ page: ScanPage, size: CGSize) -> some View {
        Button { position = number } label: {
            VStack(spacing: 4) {
                PageThumbnail(page: page, size: size).clipShape(RoundedRectangle(cornerRadius: 4))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(number == index ? Color.accentColor : Color.secondary.opacity(0.2), lineWidth: number == index ? 2 : 1))
                Text("\(number + 1)").font(.caption)
            }
        }.accessibilityLabel("第 \(number + 1) 页").id(number)
    }

    private var strip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(Array(library.activePages.enumerated()), id: \.element.id) { number, page in
                        thumbnail(number, page, size: CGSize(width: 38, height: 52))
                    }
                    Button("加页", systemImage: "plus", action: addPage).labelStyle(.iconOnly).frame(width: 44, height: 52).buttonStyle(.bordered)
                }.padding(.horizontal, 16)
            }.frame(height: 84).onAppear { proxy.scrollTo(index, anchor: .center) }
            .onChange(of: index) { _, value in proxy.scrollTo(value, anchor: .center) }
        }
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 134))], spacing: 18) {
                ForEach(Array(library.activePages.enumerated()), id: \.element.id) { number, page in
                    thumbnail(number, page, size: CGSize(width: 128, height: 176))
                }
                Button("添加页面", systemImage: "plus", action: addPage).frame(height: 176)
            }.padding()
        }
    }

    private var tools: some View {
        HStack(spacing: 0) {
            if arranging {
                tool("前移", "arrow.left") { move(-1) }.disabled(index == 0)
                tool("后移", "arrow.right") { move(1) }.disabled(index + 1 >= library.activePages.count)
            } else {
                tool("裁剪", "crop") { cropPage = library.activePages[index] }
            }
            tool("旋转", "rotate.right") {
                let page = library.activePages[index]
                library.enqueueImageAdjustment(pageID: page.id, quarterTurns: ((page.rotationQuarterTurns ?? 0) + 1) % 4, filter: .enhanced) {
                    if case .failure(let error) = $0 { errorMessage = error.localizedDescription }
                }
            }
            tool("重扫", "camera") { perform { try library.requestReplacement(pageID: library.activePages[index].id); dismiss() } }
            if !arranging { tool("整理", "square.grid.2x2") { arranging = true } }
            tool("删除", "trash") { deleting = true }
        }.padding(.vertical, 8).background(.bar)
    }

    private func tool(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) { Image(systemName: icon); Text(title).font(.caption) }
                .frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func move(_ delta: Int) {
        let next = index + delta
        guard library.activePages.indices.contains(next) else { return }
        perform {
            try library.movePages(fromOffsets: IndexSet(integer: index), toOffset: next + (delta > 0 ? 1 : 0))
            position = next
        }
    }

    private var exportSettings: some View {
        Form {
            Section("文件名称") { TextField("文档名称", text: $name) }
            Section("格式") {
                Picker("导出格式", selection: $word) { Text("PDF").tag(false); Text("Word").tag(true) }.pickerStyle(.segmented)
                if word { Text("每页嵌入增强后的扫描图片，保留版式，文字不可编辑。").font(.footnote).foregroundStyle(.secondary) }
                else { Picker("纸张", selection: $paper) { ForEach(PDFPaper.allCases) { Text($0.rawValue).tag($0) } } }
            }
            Section("范围 · 共 \(library.activePages.count) 页") {
                Stepper("从第 \(first) 页", value: $first, in: 1...max(1, last))
                Stepper("至第 \(last) 页", value: $last, in: first...max(first, library.activePages.count))
                Button("只导出当前页") { first = index + 1; last = first }
                Button("全部页面") { first = 1; last = library.activePages.count }
            }
            Button("预览文件", systemImage: "eye") { options = false; export(word: word) }
                .frame(maxWidth: .infinity).buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(exporting || first > last || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }.navigationTitle("导出设置")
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
        if word { library.enqueueImageWordExport(range: first...last, name: name, completion: completion) }
        else { library.enqueuePDFExport(paper: paper, content: .originalImage, range: first...last, name: name, completion: completion) }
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
        }
        .padding().background(.background, in: RoundedRectangle(cornerRadius: 16))
        .task(id: "\(page.id)-\(enhanced)") { await loadPreview() }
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
