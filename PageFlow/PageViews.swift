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
                    }
                }
            }
            .navigationTitle("扫描任务")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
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
        }
    }
}

struct PageListView: View {
    @EnvironmentObject private var library: ScanLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                ForEach(library.activePages) { page in
                    NavigationLink {
                        PageDetailView(pageID: page.id)
                    } label: {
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
                .onDelete { offsets in
                    for index in offsets.sorted(by: >) {
                        do { try library.removePage(library.activePages[index].id) }
                        catch { errorMessage = error.localizedDescription }
                    }
                }
                .onMove { source, destination in
                    do { try library.movePages(fromOffsets: source, toOffset: destination) }
                    catch { errorMessage = error.localizedDescription }
                }
            }
            .overlay {
                if library.activePages.isEmpty {
                    ContentUnavailableView("暂无扫描页", systemImage: "doc.viewfinder")
                }
            }
            .navigationTitle(library.activeDocument?.title ?? "扫描页面")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) { EditButton() }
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

private struct PageDetailView: View {
    @EnvironmentObject private var library: ScanLibrary
    let pageID: UUID
    @State private var selectedTab = 0
    @State private var image: UIImage?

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
        .task(id: pageID) {
            if let page { image = library.image(for: page) }
        }
    }
}
