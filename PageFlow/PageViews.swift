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
    @EnvironmentObject private var library: ScanLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var renaming = false
    @State private var titleDraft = ""
    @State private var documentPendingDeletion: ScanDocument?
    @State private var errorMessage: String?
    @State private var showingRecycleBin = false

    var body: some View {
        NavigationStack {
            List {
                ForEach(library.documents) { document in
                    Button {
                        library.selectDocument(document.id)
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 20))
                                .foregroundStyle(Color(red: 0.16, green: 0.48, blue: 0.32))
                                .frame(width: 34)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(document.title)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(.primary)
                                Text("\(document.pages.count) 页 · \(document.createdAt.formatted(date: .abbreviated, time: .omitted))")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if document.id == library.activeDocumentID {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                            }
                        }
                        .padding(.vertical, 5)
                    }
                    .contextMenu {
                        Button("重命名", systemImage: "pencil") {
                            library.selectDocument(document.id)
                            titleDraft = document.title
                            renaming = true
                        }
                        Button("删除任务", systemImage: "trash", role: .destructive) {
                            documentPendingDeletion = document
                        }
                    }
                    .swipeActions {
                        Button(role: .destructive) {
                            documentPendingDeletion = document
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }
            }
            .navigationTitle("扫描任务")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { showingRecycleBin = true } label: {
                        Image(systemName: "arrow.uturn.backward.circle")
                    }
                    .accessibilityLabel("回收站，\(library.recycledItems.count) 页")
                    Button {
                        documentPendingDeletion = library.activeDocument
                    } label: {
                        Image(systemName: "trash")
                    }
                    .accessibilityLabel("删除当前扫描任务")
                    .disabled(library.activeDocument == nil || library.pendingCaptureCount > 0)
                    Button {
                        library.createDocument()
                        dismiss()
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("新建扫描任务")
                }
            }
            .alert("任务名称", isPresented: $renaming) {
                TextField("名称", text: $titleDraft)
                Button("保存") { library.renameActiveDocument(titleDraft) }
                Button("取消", role: .cancel) {}
            }
            .confirmationDialog(
                "删除“\(documentPendingDeletion?.title ?? "")”？",
                isPresented: Binding(
                    get: { documentPendingDeletion != nil },
                    set: { if !$0 { documentPendingDeletion = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("删除任务", role: .destructive) {
                    guard let document = documentPendingDeletion else { return }
                    do {
                        try library.removeDocument(document.id)
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                    documentPendingDeletion = nil
                }
                Button("取消", role: .cancel) { documentPendingDeletion = nil }
            } message: {
                Text("任务中的扫描页和文字将移入回收站，可以恢复。")
            }
            .sheet(isPresented: $showingRecycleBin) {
                RecycleBinView().environmentObject(library)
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

private struct PageDetailView: View {
    @EnvironmentObject private var library: ScanLibrary
    let pageID: UUID
    @State private var selectedTab = 0
    @State private var image: UIImage?
    @State private var showingTextEditor = false
    @State private var textDraft = ""
    @State private var showingRetryConfirmation = false

    private var page: ScanPage? {
        library.activePages.first { $0.id == pageID }
    }

    private var lowConfidenceLines: [OCRTextLine] {
        guard let page, !page.isTextManuallyEdited, page.recognizedText != nil else { return [] }
        return page.analysis?.lines.filter { $0.confidence < 0.75 } ?? []
    }

    private var displayedText: String {
        if let text = page?.recognizedText { return text }
        if library.isOCRFailed(pageID: pageID) {
            return "文字识别失败，请点右上角菜单重新识别。扫描图片仍然保留，可导出图片 PDF 或图片。"
        }
        return "文字识别中"
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("查看内容", selection: $selectedTab) {
                Text("图像").tag(0)
                Text("文字").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(14)

            if selectedTab == 0 {
                GeometryReader { proxy in
                    ScrollView([.vertical, .horizontal]) {
                        if let image {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFit()
                                .frame(width: proxy.size.width)
                        } else {
                            ProgressView()
                                .frame(width: proxy.size.width, height: proxy.size.height)
                        }
                    }
                    .background(Color(.secondarySystemBackground))
                }
            } else {
                recognizedTextView
            }
        }
        .navigationTitle("第 \((library.activePages.firstIndex { $0.id == pageID } ?? 0) + 1) 页")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if selectedTab == 1 {
                    Menu {
                        Button("编辑文字", systemImage: "pencil") {
                            beginTextEditing()
                        }
                        .disabled(page?.recognizedText == nil)
                        Button("重新识别", systemImage: "text.viewfinder") {
                            showingRetryConfirmation = true
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("文字操作")
                }
            }
        }
        .confirmationDialog("重新识别此页？", isPresented: $showingRetryConfirmation,
                            titleVisibility: .visible) {
            Button("重新识别") { library.retryOCR(for: pageID, replacingManualText: true) }
            Button("取消", role: .cancel) {}
        } message: {
            Text("此页现有文字（包括手动修改）会被新的识别结果替换，扫描图片会保留。")
        }
        .sheet(isPresented: $showingTextEditor) {
            NavigationStack {
                TextEditor(text: $textDraft)
                    .font(.system(size: 16))
                    .padding(12)
                    .navigationTitle("校对文字")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("取消") { showingTextEditor = false }
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("保存") {
                                library.updateRecognizedText(textDraft, for: pageID)
                                showingTextEditor = false
                            }
                        }
                    }
            }
        }
        .task(id: pageID) {
            if let page { image = library.image(for: page) }
        }
    }

    private var recognizedTextView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if !lowConfidenceLines.isEmpty {
                    OCRLineReviewHint(lines: lowConfidenceLines, onEdit: beginTextEditing)
                }
                Text(displayedText)
                    .font(.system(size: 15))
                    .lineSpacing(5)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(20)
        }
    }

    private func beginTextEditing() {
        textDraft = page?.recognizedText ?? ""
        showingTextEditor = true
    }
}

private struct OCRLineReviewHint: View {
    let lines: [OCRTextLine]
    let onEdit: () -> Void
    @State private var expanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 14) {
                Text("这些行建议对照原图核对。候选文字仅供参考，不会自动替换正文。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(Array(lines.enumerated()), id: \.offset) { entry in
                    OCRReviewLineRow(line: entry.element, number: entry.offset + 1)
                }
                Button("校对全文", systemImage: "pencil", action: onEdit)
                    .buttonStyle(.bordered)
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
    let line: OCRTextLine
    let number: Int

    private var alternatives: [String] {
        Array(line.alternatives.filter { !$0.isEmpty && $0 != line.text }.prefix(3))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("建议核对 \(number) · 原识别内容")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(line.text)
                .font(.subheadline)
                .textSelection(.enabled)
            if !alternatives.isEmpty { alternativeRows }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 4)
    }

    private var alternativeRows: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("其他候选")
                .font(.caption)
                .foregroundStyle(.secondary)
            ForEach(Array(alternatives.enumerated()), id: \.offset) { entry in
                Text("\(entry.offset + 1). \(entry.element)")
                    .font(.subheadline)
                    .textSelection(.enabled)
            }
        }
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
