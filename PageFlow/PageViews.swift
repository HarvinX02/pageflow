import SwiftUI

struct PageThumbnail: View {
    @EnvironmentObject private var library: ScanLibrary
    let page: ScanPage
    let size: CGSize
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Rectangle()
                    .fill(Color(.secondarySystemBackground))
                    .overlay { Image(systemName: "doc.text").foregroundStyle(.secondary) }
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .overlay { Rectangle().strokeBorder(.white.opacity(0.24), lineWidth: 1) }
        .task(id: page.id) { image = library.thumbnail(for: page) }
    }
}

struct DocumentLibraryView: View {
    var workflow: ScanWorkflow? = .textRecognition
    var focusSearch = false
    var onOpen: ((ScanDocument) -> Void)? = nil
    @State private var filter = 0
    @State private var searchPresented = false
    @EnvironmentObject private var library: ScanLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var renaming = false
    @State private var titleDraft = ""
    @State private var documentPendingDeletion: ScanDocument?
    @State private var documentEditingTags: ScanDocument?
    @State private var errorMessage: String?
    @State private var showingRecycleBin = false
    @State private var showingTransfer = false
    @State private var searchText = ""
    @State private var searchRevision = 0
    @State private var searchResultIDs = Set<UUID>()
    @State private var searching = false

    private var filteredDocuments: [ScanDocument] {
        library.documents.filter {
            (workflow == nil || $0.workflow == workflow) &&
            (filter == 0 || (filter == 1 && $0.workflow == .documentScan) ||
             (filter == 2 && $0.workflow == .textRecognition) || (filter == 3 && $0.isFavorite)) &&
            (searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || searchResultIDs.contains($0.id))
        }.sorted { $0.recentDate > $1.recentDate }
    }

    var body: some View {
        NavigationStack { presentedLibrary }
    }

    private var presentedLibrary: some View {
        confirmedLibrary
            .sheet(isPresented: $showingRecycleBin) { RecycleBinView().environmentObject(library) }
            .sheet(isPresented: $showingTransfer) { LibraryTransferView().environmentObject(library) }
            .sheet(item: $documentEditingTags) { document in
                DocumentTagsEditorView(documentID: document.id, tags: document.tags).environmentObject(library)
            }
            .alert("操作未完成", isPresented: Binding(
                get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
            )) {
                Button("好", role: .cancel) { errorMessage = nil }
            } message: { Text(errorMessage ?? "") }
    }

    private var confirmedLibrary: some View {
        libraryList
            .navigationTitle(workflow == nil ? "我的文档" : "扫描任务")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, isPresented: $searchPresented, prompt: "搜索标题、标签或识别文字")
            .task { if focusSearch { searchPresented = true } }
            .onChange(of: library.documents) { _, _ in searchRevision &+= 1 }
            .task(id: DocumentSearchKey(query: searchText, revision: searchRevision)) {
                await updateSearchResults()
            }
            .toolbar { libraryToolbar }
            .alert("任务名称", isPresented: $renaming) {
                TextField("名称", text: $titleDraft)
                Button("保存") { library.renameActiveDocument(titleDraft) }
                Button("取消", role: .cancel) {}
            }
            .confirmationDialog("删除“\(documentPendingDeletion?.title ?? "")”？", isPresented: Binding(
                get: { documentPendingDeletion != nil }, set: { if !$0 { documentPendingDeletion = nil } }
            ), titleVisibility: .visible) {
                Button("删除任务", role: .destructive, action: deletePendingDocument)
                Button("取消", role: .cancel) { documentPendingDeletion = nil }
            } message: {
                Text("任务中的扫描页和文字将移入回收站，可以恢复。")
            }
    }

    private var libraryList: some View {
        List {
            if workflow == nil {
                Picker("筛选", selection: $filter) {
                    Text("全部").tag(0)
                    Text("文件扫描").tag(1)
                    Text("文字识别").tag(2)
                    Text("收藏").tag(3)
                }.pickerStyle(.segmented).listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            }
            if filteredDocuments.isEmpty && !searching && searchText.isEmpty {
                Text(filter == 3 ? "还没有收藏的文档" : "还没有此类文档").foregroundStyle(.secondary)
            }
            ForEach(filteredDocuments) { document in
                documentButton(document)
            }
        }
        .overlay {
            if searching { ProgressView("正在搜索") }
            else if !searchText.isEmpty && filteredDocuments.isEmpty {
                ContentUnavailableView.search(text: searchText)
            }
        }
    }

    private func documentButton(_ document: ScanDocument) -> some View {
        Button {
            library.selectDocument(document.id)
            guard library.activeDocumentID == document.id else { return }
            onOpen?(document)
            dismiss()
        } label: {
            DocumentLibraryRow(document: document, selected: workflow != nil && document.id == library.activeDocumentID)
        }
        .contextMenu {
            Button(document.isFavorite ? "取消收藏" : "收藏", systemImage: document.isFavorite ? "star.slash" : "star") {
                library.toggleFavorite(document.id)
            }
            Button("重命名", systemImage: "pencil") {
                library.selectDocument(document.id)
                titleDraft = document.title
                renaming = true
            }
            Button("编辑标签", systemImage: "tag") { documentEditingTags = document }
            Button("备份此任务", systemImage: "square.and.arrow.up") {
                library.selectDocument(document.id)
                showingTransfer = true
            }
            Button("删除任务", systemImage: "trash", role: .destructive) { documentPendingDeletion = document }
        }
        .swipeActions {
            Button(role: .destructive) { documentPendingDeletion = document } label: {
                Label("删除", systemImage: "trash")
            }
            Button { documentEditingTags = document } label: { Label("标签", systemImage: "tag") }
                .tint(.blue)
        }
        .swipeActions(edge: .leading) {
            Button { library.toggleFavorite(document.id) } label: {
                Label(document.isFavorite ? "取消收藏" : "收藏", systemImage: "star")
            }.tint(.orange)
        }
    }

    @ToolbarContentBuilder private var libraryToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) { Button("完成") { dismiss() } }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Menu {
                Button("导入与备份", systemImage: "square.and.arrow.down") { showingTransfer = true }
                Button("回收站 · \(library.recycledItems.count) 页", systemImage: "arrow.uturn.backward.circle") {
                    showingRecycleBin = true
                }
                if let document = library.activeDocument {
                    Button("编辑当前任务标签", systemImage: "tag") { documentEditingTags = document }
                }
            } label: { Image(systemName: "ellipsis.circle") }
            .accessibilityLabel("任务管理")
            if let workflow {
            Button { documentPendingDeletion = library.activeDocument } label: { Image(systemName: "trash") }
                .accessibilityLabel("删除当前扫描任务")
                .disabled(library.activeDocument == nil || library.pendingCaptureCount > 0 || library.isImporting)
            Button {
                library.createDocument(workflow: workflow)
                dismiss()
            } label: { Image(systemName: "plus") }
            .accessibilityLabel("新建扫描任务")
            }
        }
    }

    private func deletePendingDocument() {
        guard let document = documentPendingDeletion else { return }
        do { try library.removeDocument(document.id) }
        catch { errorMessage = error.localizedDescription }
        documentPendingDeletion = nil
    }

    @MainActor private func updateSearchResults() async {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { searchResultIDs = []; searching = false; return }
        searching = true
        do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
        let snapshot = library.documents
        let matches = await Task.detached(priority: .userInitiated) {
            let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
            return Set(snapshot.filter { document in
                let parts = [document.title] + document.tags + document.pages.compactMap(\.recognizedText)
                return terms.allSatisfy { term in
                    parts.contains { $0.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
                }
            }.map(\.id))
        }.value
        guard !Task.isCancelled, query == searchText.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
        searchResultIDs = matches
        searching = false
    }
}

private struct DocumentSearchKey: Equatable {
    let query: String
    let revision: Int
}

struct DocumentLibraryRow: View {
    let document: ScanDocument
    let selected: Bool

    var body: some View {
        HStack(spacing: 12) {
            if let first = document.pages.first {
                PageThumbnail(page: first, size: CGSize(width: 42, height: 56))
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.2)))
            } else { Image(systemName: "doc").foregroundStyle(.secondary).frame(width: 42, height: 56) }
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Text(document.title).font(.headline).foregroundStyle(.primary).lineLimit(1)
                    if document.isFavorite { Image(systemName: "star.fill").font(.caption).foregroundStyle(.orange).accessibilityLabel("已收藏") }
                }
                Text("\(document.workflow.title) · \(document.pages.count) 页 · \(document.recentDate.formatted(date: .abbreviated, time: .omitted))")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                if !document.tags.isEmpty {
                    Text(document.tags.map { "#" + $0 }.joined(separator: "  "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Spacer()
            if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
        }
        .padding(.vertical, 5)
    }
}
struct PageListView: View {
    @EnvironmentObject private var library: ScanLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var errorMessage: String?
    @State private var showingWatermarkRemoval = false
    @State private var watermarkPhrase = ""
    @State private var selectingPages = false
    @State private var selectedPageIDs = Set<UUID>()
    @State private var showingDeleteConfirmation = false
    @State private var editMode: EditMode = .inactive
    @State private var showingRecycleBin = false
    @State private var showingReprocessConfirmation = false
    @State private var showingCloudOCR = false

    private var allPagesSelected: Bool {
        !library.activePages.isEmpty && library.activePages.allSatisfy {
            selectedPageIDs.contains($0.id)
        }
    }

    var body: some View {
        NavigationStack {
            listWithAlerts
            .onChange(of: library.activeDocumentID) { _, _ in endSelection() }
            .onChange(of: library.activePages.map(\.id)) { _, pageIDs in
                selectedPageIDs.formIntersection(Set(pageIDs))
            }
        }
    }

    private var pageList: some View {
        List {
            ForEach(library.activePages) { page in
                pageEntry(for: page)
            }
            .onDelete { offsets in
                guard !selectingPages else { return }
                do { try library.removePages(Set(offsets.map { library.activePages[$0].id })) }
                catch { errorMessage = error.localizedDescription }
            }
            .onMove { source, destination in
                guard !selectingPages else { return }
                do { try library.movePages(fromOffsets: source, toOffset: destination) }
                catch { errorMessage = error.localizedDescription }
            }
        }
    }

    @ViewBuilder
    private func pageEntry(for page: ScanPage) -> some View {
        if selectingPages {
            Button {
                if selectedPageIDs.contains(page.id) {
                    selectedPageIDs.remove(page.id)
                } else {
                    selectedPageIDs.insert(page.id)
                }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: selectedPageIDs.contains(page.id)
                          ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 22))
                        .foregroundStyle(selectedPageIDs.contains(page.id)
                                         ? Color.accentColor : Color.secondary)
                    pageRow(for: page)
                }
            }
            .buttonStyle(.plain)
            .deleteDisabled(true)
            .accessibilityLabel("第 \((library.activePages.firstIndex(of: page) ?? 0) + 1) 页，\(selectedPageIDs.contains(page.id) ? "已选择" : "未选择")")
        } else {
            NavigationLink {
                PageDetailView(pageID: page.id)
            } label: {
                pageRow(for: page)
            }
        }
    }

    private var configuredList: some View {
        pageList
        .environment(\.editMode, $editMode)
        .overlay {
            if library.activePages.isEmpty {
                ContentUnavailableView("暂无扫描页", systemImage: "doc.viewfinder")
            }
        }
        .navigationTitle(library.activeDocument?.title ?? "扫描页面")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { pageToolbar }
    }

    @ToolbarContentBuilder
    private var pageToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button(selectingPages ? "取消" : "完成") {
                if selectingPages { endSelection() }
                else if editMode == .active { editMode = .inactive }
                else { dismiss() }
            }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            if selectingPages {
                Button(allPagesSelected ? "取消全选" : "全选") {
                    if allPagesSelected {
                        selectedPageIDs.removeAll()
                    } else {
                        selectedPageIDs = Set(library.activePages.map(\.id))
                    }
                }
                .disabled(library.activePages.isEmpty)
            } else {
                Menu {
                    LocalOCREngineMenu()
                    Button("增强识别", systemImage: "cloud") { showingCloudOCR = true }
                    Button("回收站 · \(library.recycledItems.count) 页", systemImage: "arrow.uturn.backward.circle") {
                        showingRecycleBin = true
                    }
                    Button("重新整理本任务文字", systemImage: "text.viewfinder") {
                        showingReprocessConfirmation = true
                    }
                    .disabled(library.activePages.isEmpty || library.pendingCaptureCount > 0 || library.runningOCRCount > 0)
                    Divider()
                    Button("批量去除水印文字", systemImage: "minus.circle") {
                        watermarkPhrase = library.activeDocument?.watermarkText ?? ""
                        showingWatermarkRemoval = true
                    }
                    if library.activeDocument?.watermarkText != nil {
                        Button("停止水印过滤", systemImage: "xmark.circle") {
                            library.clearWatermarkText()
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("扫描文字操作")
                Button("选择") {
                    editMode = .inactive
                    selectingPages = true
                }
                    .disabled(library.activePages.isEmpty)
                Button {
                    editMode = editMode == .active ? .inactive : .active
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                }
                .accessibilityLabel(editMode == .active ? "结束排序" : "排序页面")
                .tint(editMode == .active ? .green : .primary)
                .disabled(library.activePages.isEmpty)
            }
        }
        ToolbarItem(placement: .bottomBar) {
            if selectingPages {
                Button(role: .destructive) {
                    showingDeleteConfirmation = true
                } label: {
                    Label("删除 \(selectedPageIDs.count) 页", systemImage: "trash")
                }
                .disabled(selectedPageIDs.isEmpty)
            }
        }
    }

    private var listWithConfirmations: some View {
        configuredList
        .sheet(isPresented: $showingCloudOCR) { CloudOCRDocumentView() }
        .confirmationDialog("删除所选的 \(selectedPageIDs.count) 页？",
                            isPresented: $showingDeleteConfirmation) {
            Button("删除 \(selectedPageIDs.count) 页", role: .destructive) {
                do {
                    try library.removePages(selectedPageIDs)
                    endSelection()
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("所选页面会移入回收站，可以恢复。")
        }
        .sheet(isPresented: $showingRecycleBin) {
            RecycleBinView().environmentObject(library)
        }
        .confirmationDialog("重新识别并整理本任务文字？", isPresented: $showingReprocessConfirmation,
                            titleVisibility: .visible) {
            Button("重新整理") { library.reprocessActiveDocumentOCR() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将按页面阅读顺序重新识别，整理段落并过滤重复页眉页脚。自动识别的文字会更新，手动校对过的文字会保留。")
        }
    }

    private var listWithAlerts: some View {
        listWithConfirmations
        .alert("批量去除水印文字", isPresented: $showingWatermarkRemoval) {
            TextField("输入水印文字", text: $watermarkPhrase)
            Button("去除") { library.removeWatermarkText(watermarkPhrase) }
            Button("取消", role: .cancel) {}
        }
        .alert("操作未完成", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func endSelection() {
        selectingPages = false
        editMode = .inactive
        selectedPageIDs.removeAll()
        showingDeleteConfirmation = false
    }

    private func pageRow(for page: ScanPage) -> some View {
        let failedOCR = library.isOCRFailed(pageID: page.id)
        let recognitionStatus = failedOCR ? "识别失败 · 可重新识别" :
            (page.recognizedText == nil ? "识别中" : (page.isTextManuallyEdited ? "文字已校对" : "文字已识别"))
        let recognitionColor: Color = failedOCR ? .red : (page.recognizedText == nil ? .orange : .green)
        return HStack(spacing: 14) {
            PageThumbnail(page: page, size: CGSize(width: 62, height: 78))
                .environmentObject(library)
            VStack(alignment: .leading, spacing: 5) {
                Text("第 \((library.activePages.firstIndex(of: page) ?? 0) + 1) 页")
                    .font(.system(size: 15, weight: .semibold))
                Text(page.capturedAt.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Text(recognitionStatus)
                    .font(.system(size: 11))
                    .foregroundStyle(recognitionColor)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct OCRReviewEntry: Identifiable {
    let index: Int
    let line: OCRTextLine
    var id: Int { index }
}

private struct PageDetailAssets: @unchecked Sendable {
    let image: UIImage?
    let source: UIImage?
    let quality: PageQualityReading?
}

private struct PageDetailView: View {
    @EnvironmentObject private var library: ScanLibrary
    @Environment(\.dismiss) private var dismiss
    let pageID: UUID
    @State private var editedPageID: UUID?
    @State private var selectedTab = 1
    @State private var image: UIImage?
    @State private var sourceImage: UIImage?
    @State private var initialCropCorners: [PagePoint]?
    @State private var quality: PageQualityReading?
    @State private var showingTextEditor = false
    @State private var showingAllLineEditor = false
    @State private var textDraft = ""
    @State private var showingRetryConfirmation = false
    @State private var showingCropEditor = false
    @State private var editingLine: OCRReviewEntry?
    @State private var errorMessage: String?
    @State private var adjustingImage = false

    private var currentPageID: UUID { editedPageID ?? pageID }
    private var page: ScanPage? { library.activePages.first { $0.id == currentPageID } }
    private var pageNumber: Int { (library.activePages.firstIndex { $0.id == currentPageID } ?? 0) + 1 }
    private var editingBusy: Bool { adjustingImage || library.pendingCaptureCount > 0 || library.isImporting }
    private var lowConfidenceLines: [OCRReviewEntry] {
        guard let page, (!page.isTextManuallyEdited || page.layoutTextEdited == true),
              page.recognizedText != nil else { return [] }
        return (page.analysis?.lines ?? []).enumerated().compactMap {
            $0.element.confidence < 0.75 ? OCRReviewEntry(index: $0.offset, line: $0.element) : nil
        }
    }
    private var displayedText: String {
        if let text = page?.recognizedText { return text }
        return library.isOCRFailed(pageID: currentPageID)
            ? "文字识别失败，可在菜单中重新识别；扫描图片仍可导出。" : "文字识别中"
    }

    var body: some View {
        presentedDetail
            .navigationTitle("第 \(pageNumber) 页")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { detailToolbar }
            .task(id: currentPageID) { await loadImages() }
            .interactiveDismissDisabled(adjustingImage)
    }

    private var presentedDetail: some View {
        detailWithEditors
            .sheet(isPresented: $showingAllLineEditor) {
                OCRLinesCorrectionView(pageID: currentPageID).environmentObject(library)
            }
            .sheet(item: $editingLine) { entry in
                OCRSingleLineEditor(pageID: currentPageID, entry: entry).environmentObject(library)
            }
            .confirmationDialog("重新识别此页？", isPresented: $showingRetryConfirmation,
                                titleVisibility: .visible) {
                Button("重新识别") { library.retryOCR(for: currentPageID, replacingManualText: true) }
                Button("取消", role: .cancel) {}
            } message: {
                Text("此页现有文字（包括手动修改）会被新的识别结果替换，扫描图片会保留。")
            }
            .alert("操作未完成", isPresented: Binding(
                get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
            )) {
                Button("好", role: .cancel) { errorMessage = nil }
            } message: { Text(errorMessage ?? "") }
    }

    private var detailWithEditors: some View {
        detailContent
            .sheet(isPresented: $showingTextEditor) { fullTextEditor }
            .sheet(isPresented: $showingCropEditor) {
                if let sourceImage {
                    CropEditorView(image: sourceImage, initialCorners: initialCropCorners) { corners, completion in
                        library.enqueueCrop(pageID: currentPageID, corners: corners) { result in
                            switch result {
                            case .success(let newID): editedPageID = newID; completion(.success(()))
                            case .failure(let error): completion(.failure(error))
                            }
                        }
                    }
                }
            }
    }

    private var detailContent: some View {
        VStack(spacing: 0) {
            Picker("查看内容", selection: $selectedTab) {
                Text("图像").tag(0)
                Text("文字").tag(1)
                Text("对照").tag(2)
                Text("云端识别").tag(3)
            }
            .pickerStyle(.segmented)
            .padding(14)
            if selectedTab == 0 { imageTab }
            else if selectedTab == 1 { recognizedTextView }
            else if selectedTab == 2 { comparisonView }
            else { CloudOCRPagePanel(pageID: currentPageID) }
        }
    }

    private var imageTab: some View {
        VStack(spacing: 0) {
            if let quality { PageQualityView(reading: quality).padding(.horizontal, 14).padding(.bottom, 10) }
            scanImageView
            HStack {
                Button("手动裁剪", systemImage: "crop") { beginCrop() }
                    .disabled(editingBusy || sourceImage == nil)
                Spacer()
                Button("重扫替换", systemImage: "camera") { requestReplacement() }
                    .disabled(editingBusy)
            }
            .buttonStyle(.bordered)
            .padding(14)
            if adjustingImage {
                ProgressView("正在调整图像…").padding(.bottom, 10)
            }
            if page?.isTextManuallyEdited == true {
                Text("图像调整会保留已校对文字；调整后请再次核对文字与图像的位置。")
                    .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 14).padding(.bottom, 10)
            }
        }
    }

    private var scanImageView: some View {
        GeometryReader { proxy in
            ScrollView([.vertical, .horizontal]) {
                if let image {
                    Image(uiImage: image).resizable().scaledToFit().frame(width: proxy.size.width)
                } else {
                    ContentUnavailableView("暂无图像", systemImage: "photo")
                        .frame(width: proxy.size.width, height: proxy.size.height)
                }
            }
            .background(Color(.secondarySystemBackground))
        }
    }

    private var comparisonView: some View {
        GeometryReader { geometry in
            if geometry.size.width > geometry.size.height {
                HStack(spacing: 1) { scanImageView; recognizedTextView }
            } else {
                VStack(spacing: 1) {
                    scanImageView.frame(height: geometry.size.height * 0.45)
                    Divider()
                    recognizedTextView
                }
            }
        }
    }

    private var recognizedTextView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if !lowConfidenceLines.isEmpty {
                    OCRLineReviewHint(lines: lowConfidenceLines, onEdit: beginTextEditing) { editingLine = $0 }
                }
                Text(displayedText)
                    .font(.system(size: 15)).lineSpacing(5).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(20)
        }
    }

    @ToolbarContentBuilder private var detailToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button("手动四角裁剪", systemImage: "crop") { beginCrop() }
                    .disabled(sourceImage == nil)
                Button("重扫替换此页", systemImage: "camera") { requestReplacement() }
                Button("顺时针旋转 90°", systemImage: "rotate.right") {
                    adjustImage(quarterTurns: (page?.rotationQuarterTurns ?? 0) + 1)
                }
                Menu("图像颜色", systemImage: "camera.filters") {
                    ForEach(PageImageFilter.allCases) { filter in
                        Button {
                            adjustImage(filter: filter)
                        } label: {
                            Label(filter.title, systemImage: (page?.imageFilter ?? .original) == filter ? "checkmark" : "circle")
                        }
                    }
                }
                Divider()
                Button("逐行校对 · 保留原位置", systemImage: "text.badge.checkmark") { showingAllLineEditor = true }
                    .disabled(page?.analysis == nil || page?.recognizedText == nil ||
                              (page?.isTextManuallyEdited == true && page?.layoutTextEdited != true))
                Button("编辑全文", systemImage: "pencil", action: beginTextEditing)
                    .disabled(page?.recognizedText == nil)
                Button("重新识别", systemImage: "text.viewfinder") { showingRetryConfirmation = true }
            } label: { Image(systemName: "ellipsis.circle") }
            .accessibilityLabel("扫描页操作")
            .disabled(editingBusy || page == nil)
        }
    }

    private var fullTextEditor: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Text("全文编辑按换行重新排版。需要保留原行位置时，请返回使用“逐行校对”。")
                    .font(.caption).foregroundStyle(.secondary).padding(12)
                TextEditor(text: $textDraft).font(.system(size: 16)).padding(12)
            }
            .navigationTitle("校对全文")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("取消") { showingTextEditor = false } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        library.updateRecognizedText(textDraft, for: currentPageID)
                        showingTextEditor = false
                    }
                }
            }
        }
    }

    @MainActor private func loadImages() async {
        image = nil
        sourceImage = nil
        initialCropCorners = nil
        quality = nil
        guard let page else { return }
        let requestedID = currentPageID
        let urls = library.previewURLs(for: page)
        let loaded = await Task.detached(priority: .userInitiated) {
            let preview = ImageEditProcessing.sourcePreview(at: urls.image, maximumSide: 2400)
            let original = urls.source.flatMap { ImageEditProcessing.sourcePreview(at: $0, maximumSide: 2400) }
            return PageDetailAssets(image: preview, source: original,
                                    quality: preview.flatMap { PageQualityReading.measure($0) })
        }.value
        guard !Task.isCancelled, currentPageID == requestedID else { return }
        image = loaded.image
        if let original = loaded.source {
            sourceImage = original
            initialCropCorners = page.cropCorners
        } else {
            sourceImage = loaded.image
        }
        quality = loaded.quality
    }

    private func beginTextEditing() {
        textDraft = page?.recognizedText ?? ""
        showingTextEditor = true
    }

    private func beginCrop() {
        guard !editingBusy else { return }
        guard sourceImage != nil else { errorMessage = "无法读取裁剪原图，请尝试重扫此页。"; return }
        showingCropEditor = true
    }

    private func adjustImage(quarterTurns: Int? = nil, filter: PageImageFilter? = nil) {
        guard !editingBusy, let page else { return }
        adjustingImage = true
        library.enqueueImageAdjustment(pageID: currentPageID,
                                       quarterTurns: quarterTurns ?? page.rotationQuarterTurns ?? 0,
                                       filter: filter ?? page.imageFilter ?? .original) { result in
            adjustingImage = false
            switch result {
            case .success(let newID): editedPageID = newID
            case .failure(let error): errorMessage = error.localizedDescription
            }
        }
    }

    private func requestReplacement() {
        guard !editingBusy else { return }
        do { try library.requestReplacement(pageID: currentPageID); dismiss() }
        catch { errorMessage = error.localizedDescription }
    }
}

private struct OCRLineReviewHint: View {
    let lines: [OCRReviewEntry]
    let onEdit: () -> Void
    let onEditLine: (OCRReviewEntry) -> Void
    @State private var expanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 14) {
                Text("建议对照原图核对。逐行修改会保留原位置，候选内容不会自动替换正文。")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(lines) { entry in
                    OCRReviewLineRow(entry: entry) { onEditLine(entry) }
                }
                Button("编辑全文", systemImage: "pencil", action: onEdit).buttonStyle(.bordered)
            }
            .padding(.top, 10)
        } label: {
            Label("有 \(lines.count) 行建议核对", systemImage: "text.badge.checkmark")
                .font(.subheadline.weight(.medium))
        }
        .padding(14)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct OCRReviewLineRow: View {
    let entry: OCRReviewEntry
    let onEdit: () -> Void
    private var alternatives: [String] {
        Array(entry.line.alternatives.filter { !$0.isEmpty && $0 != entry.line.text }.prefix(3))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("识别行 \(entry.index + 1)").font(.caption).foregroundStyle(.secondary)
            Text(entry.line.text).font(.subheadline).textSelection(.enabled)
            if !alternatives.isEmpty { alternativeRows }
            Button("修改这一行", systemImage: "pencil", action: onEdit).font(.subheadline)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 4)
    }

    private var alternativeRows: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("其他候选").font(.caption).foregroundStyle(.secondary)
            ForEach(Array(alternatives.enumerated()), id: \.offset) { entry in
                Text("\(entry.offset + 1). \(entry.element)").font(.subheadline).textSelection(.enabled)
            }
        }
    }
}

private struct OCRLinesCorrectionView: View {
    @EnvironmentObject private var library: ScanLibrary
    @Environment(\.dismiss) private var dismiss
    let pageID: UUID
    @State private var editingLine: OCRReviewEntry?
    private var entries: [OCRReviewEntry] {
        let lines = library.activePages.first { $0.id == pageID }?.analysis?.lines ?? []
        return lines.enumerated().map { OCRReviewEntry(index: $0.offset, line: $0.element) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("逐行校对保留行框的位置与原页面顺序。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(entries) { entry in
                    OCRReviewLineRow(entry: entry) { editingLine = entry }
                }
            }
            .navigationTitle("逐行校对")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("完成") { dismiss() } } }
            .sheet(item: $editingLine) { entry in
                OCRSingleLineEditor(pageID: pageID, entry: entry).environmentObject(library)
            }
        }
    }
}

private struct OCRSingleLineEditor: View {
    @EnvironmentObject private var library: ScanLibrary
    @Environment(\.dismiss) private var dismiss
    let pageID: UUID
    let entry: OCRReviewEntry
    @State private var textDraft: String
    @State private var errorMessage: String?

    init(pageID: UUID, entry: OCRReviewEntry) {
        self.pageID = pageID
        self.entry = entry
        _textDraft = State(initialValue: entry.line.text)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("识别行 \(entry.index + 1)") {
                    TextField("校对文字", text: $textDraft, axis: .vertical)
                    Text("修改只作用于本行，PDF 继续使用原行的位置。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("修改这一行")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) { Button("保存", action: saveLine) }
            }
            .alert("校对未保存", isPresented: Binding(
                get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
            )) {
                Button("好", role: .cancel) { errorMessage = nil }
            } message: { Text(errorMessage ?? "") }
        }
    }

    private func saveLine() {
        do {
            try library.updateOCRLine(pageID: pageID, index: entry.index, text: textDraft)
            dismiss()
        } catch { errorMessage = error.localizedDescription }
    }
}
struct RecycleBinView: View {
    @EnvironmentObject private var library: ScanLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var selectedIDs = Set<UUID>()
    @State private var selecting = false
    @State private var showingPermanentDelete = false
    @State private var errorMessage: String?

    private var allSelected: Bool {
        !library.recycledItems.isEmpty && library.recycledItems.allSatisfy { selectedIDs.contains($0.id) }
    }

    var body: some View {
        NavigationStack {
            recycleList
                .navigationTitle("回收站")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { recycleToolbar }
                .safeAreaInset(edge: .bottom) {
                    if selecting { selectionActions }
                }
                .confirmationDialog("彻底删除所选的 \(selectedIDs.count) 页？",
                                    isPresented: $showingPermanentDelete, titleVisibility: .visible) {
                    Button("彻底删除", role: .destructive) { permanentlyDeleteSelection() }
                    Button("取消", role: .cancel) {}
                } message: {
                    Text("扫描图片和文字将从设备上永久移除，此操作无法撤销。")
                }
                .alert("操作未完成", isPresented: Binding(
                    get: { errorMessage != nil },
                    set: { if !$0 { errorMessage = nil } }
                )) {
                    Button("好", role: .cancel) { errorMessage = nil }
                } message: {
                    Text(errorMessage ?? "")
                }
                .onChange(of: library.recycledItems.map(\.id)) { _, ids in
                    selectedIDs.formIntersection(Set(ids))
                    if ids.isEmpty { selecting = false }
                }
        }
    }

    private var recycleList: some View {
        List {
            if !library.recycledItems.isEmpty {
                Section {
                    Text("手动删除和自动判为疑似重复、遮挡的页面会保留在这里。点开页面检查后可恢复；只有“彻底删除”才会移除文件。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            ForEach(library.recycledItems.sorted { $0.deletedAt > $1.deletedAt }) { item in
                if selecting {
                    Button { toggleSelection(item.id) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: selectedIDs.contains(item.id) ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selectedIDs.contains(item.id) ? Color.accentColor : Color.secondary)
                            RecycleItemRow(item: item)
                        }
                    }
                    .buttonStyle(.plain)
                } else {
                    NavigationLink {
                        RecycledPageDetailView(item: item)
                    } label: {
                        RecycleItemRow(item: item)
                    }
                }
            }
        }
        .overlay {
            if library.recycledItems.isEmpty {
                ContentUnavailableView("回收站为空", systemImage: "trash",
                                       description: Text("删除或自动排除的扫描页会显示在这里。"))
            }
        }
    }

    @ToolbarContentBuilder private var recycleToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button(selecting ? "取消" : "完成") {
                if selecting { selecting = false; selectedIDs.removeAll() }
                else { dismiss() }
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            if selecting {
                Button(allSelected ? "取消全选" : "全选") {
                    selectedIDs = allSelected ? [] : Set(library.recycledItems.map(\.id))
                }
            } else {
                Button("选择") { selecting = true }
                    .disabled(library.recycledItems.isEmpty)
            }
        }
    }

    private var selectionActions: some View {
        HStack {
            Button { restoreSelection() } label: {
                Label("恢复 \(selectedIDs.count) 页", systemImage: "arrow.uturn.backward")
            }
            Spacer()
            Button(role: .destructive) { showingPermanentDelete = true } label: {
                Label("彻底删除", systemImage: "trash")
            }
        }
        .disabled(selectedIDs.isEmpty || library.pendingCaptureCount > 0)
        .padding(16)
        .background(.regularMaterial)
    }

    private func toggleSelection(_ id: UUID) {
        if selectedIDs.contains(id) { selectedIDs.remove(id) }
        else { selectedIDs.insert(id) }
    }

    private func restoreSelection() {
        do {
            try library.restoreItems(selectedIDs)
            selectedIDs.removeAll()
            selecting = false
        } catch { errorMessage = error.localizedDescription }
    }

    private func permanentlyDeleteSelection() {
        do {
            try library.permanentlyDeleteItems(selectedIDs)
            selectedIDs.removeAll()
            selecting = false
        } catch { errorMessage = error.localizedDescription }
    }
}

private struct RecycleItemRow: View {
    let item: RecycledScanItem

    var body: some View {
        HStack(spacing: 12) {
            PageThumbnail(page: item.page, size: CGSize(width: 52, height: 70))
            VStack(alignment: .leading, spacing: 5) {
                Text(item.documentTitle).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text("原第 \(item.originalIndex + 1) 页 · \(item.reason.title)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(item.deletedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct RecycledPageDetailView: View {
    @EnvironmentObject private var library: ScanLibrary
    @Environment(\.dismiss) private var dismiss
    let item: RecycledScanItem
    @State private var selectedTab = 0
    @State private var image: UIImage?
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            Text(item.reason.title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.top, 8)
            Picker("查看内容", selection: $selectedTab) {
                Text("图像").tag(0)
                Text("文字").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(14)
            ScrollView {
                if selectedTab == 0 {
                    if let image {
                        Image(uiImage: image).resizable().scaledToFit()
                    } else {
                        ContentUnavailableView("无法读取图片", systemImage: "photo")
                    }
                } else {
                    Text(item.page.recognizedText ?? "此页尚无识别文字，恢复后可重新识别。")
                        .font(.system(size: 16))
                        .lineSpacing(5)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(20)
                }
            }
        }
        .navigationTitle("原第 \(item.originalIndex + 1) 页")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                Text("恢复到原任务后，可重新识别或校对文字。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button {
                    do { try library.restoreItems([item.id]); dismiss() }
                    catch { errorMessage = error.localizedDescription }
                } label: {
                    Label("恢复此页", systemImage: "arrow.uturn.backward")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .disabled(library.pendingCaptureCount > 0)
            }
            .padding(14)
            .background(.regularMaterial)
        }
        .alert("恢复未完成", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .task(id: item.id) { image = library.image(for: item.page) }
    }
}
