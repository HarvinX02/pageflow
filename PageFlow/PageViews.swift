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
                Text("任务中的扫描页、缩略图和已识别文字将一并删除，无法恢复。")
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

    private var allPagesSelected: Bool {
        !library.activePages.isEmpty && library.activePages.allSatisfy {
            selectedPageIDs.contains($0.id)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(library.activePages) { page in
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
            .environment(\.editMode, $editMode)
            .overlay {
                if library.activePages.isEmpty {
                    ContentUnavailableView("暂无扫描页", systemImage: "doc.viewfinder")
                }
            }
            .navigationTitle(library.activeDocument?.title ?? "扫描页面")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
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
                Text("删除后无法恢复。")
            }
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
            .onChange(of: library.activeDocumentID) { _, _ in endSelection() }
            .onChange(of: library.activePages.map(\.id)) { _, pageIDs in
                selectedPageIDs.formIntersection(Set(pageIDs))
            }
        }
    }

    private func endSelection() {
        selectingPages = false
        editMode = .inactive
        selectedPageIDs.removeAll()
        showingDeleteConfirmation = false
    }

    private func pageRow(for page: ScanPage) -> some View {
        HStack(spacing: 14) {
            PageThumbnail(page: page, size: CGSize(width: 62, height: 78))
                .environmentObject(library)
            VStack(alignment: .leading, spacing: 5) {
                Text("第 \((library.activePages.firstIndex(of: page) ?? 0) + 1) 页")
                    .font(.system(size: 15, weight: .semibold))
                Text(page.capturedAt.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Text(page.recognizedText == nil ? "识别中" : "文字已识别")
                    .font(.system(size: 11))
                    .foregroundStyle(page.recognizedText == nil ? .orange : .green)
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

    private var page: ScanPage? {
        library.activePages.first { $0.id == pageID }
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
                ScrollView {
                    Text(page?.recognizedText ?? "文字识别中")
                        .font(.system(size: 15))
                        .lineSpacing(5)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(20)
                }
            }
        }
        .navigationTitle("第 \((library.activePages.firstIndex { $0.id == pageID } ?? 0) + 1) 页")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if selectedTab == 1 {
                    Menu {
                        Button("编辑文字", systemImage: "pencil") {
                            textDraft = page?.recognizedText ?? ""
                            showingTextEditor = true
                        }
                        .disabled(page?.recognizedText == nil)
                        Button("重新识别", systemImage: "text.viewfinder") {
                            library.retryOCR(for: pageID)
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("文字操作")
                }
            }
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
}
