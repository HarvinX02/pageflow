import SwiftUI

@main
struct PageFlowApp: App {
    @StateObject private var library = ScanLibrary()
    @AppStorage("pageflow.appearance") private var appearance = 0

    var body: some Scene {
        WindowGroup {
            StartView()
                .environmentObject(library)
                .environmentObject(library.cloudSettings)
                .preferredColorScheme(appearance == 0 ? nil : (appearance == 1 ? .light : .dark))
                .tint(Color(uiColor: UIColor { traits in
                    traits.userInterfaceStyle == .dark ? UIColor(red: 0.43, green: 0.84, blue: 0.7, alpha: 1) :
                        UIColor(red: 0.063, green: 0.4, blue: 0.314, alpha: 1)
                }))
        }
    }
}

struct StartView: View {
    @EnvironmentObject private var library: ScanLibrary
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selectedWorkflow: ScanWorkflow?
    @State private var panel: Panel?
    @State private var pendingOpen: ScanDocument?
    @State private var reviewFirst = false
    @State private var name = ""
    @State private var renaming = false
    @State private var editingTags: ScanDocument?
    @State private var deleting: ScanDocument?
    @State private var errorMessage: String?

    private enum Panel: Int, Identifiable {
        case search, documents, settings, photos, files
        var id: Int { rawValue }
    }

    private var recent: [ScanDocument] {
        Array(library.documents.filter { !$0.pages.isEmpty }.sorted { $0.recentDate > $1.recentDate }.prefix(6))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        Image(systemName: "book.fill").foregroundStyle(.white).frame(width: 36, height: 36)
                            .background(Color(red: 0.07, green: 0.23, blue: 0.19), in: RoundedRectangle(cornerRadius: 9))
                        Text("卷页扫描").font(.title2.bold())
                        Spacer()
                        Button("搜索", systemImage: "magnifyingglass") { panel = .search }.frame(width: 44, height: 44)
                        Button("设置", systemImage: "gearshape") { panel = .settings }.frame(width: 44, height: 44)
                    }.labelStyle(.iconOnly).font(.title3).foregroundStyle(.primary).padding(.bottom, 4)
                    let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
                    layout { startCard(.documentScan); startCard(.textRecognition) }
                    layout {
                        importButton("相册导入", "photo.on.rectangle", .photos)
                        importButton("文件导入", "folder", .files)
                    }
                    HStack {
                        Text("最近文档").font(.title3.bold())
                        Spacer()
                        Button { panel = .documents } label: {
                            HStack(spacing: 5) { Text("查看全部"); Image(systemName: "chevron.right") }.font(.subheadline)
                        }.frame(minHeight: 44)
                    }.padding(.top, 12)
                    if recent.isEmpty {
                        ContentUnavailableView("还没有文档", systemImage: "doc.text",
                                               description: Text("拍摄纸张，或从相册和文件导入。"))
                    }
                    ForEach(recent) { document in
                        HStack {
                            Button { open(document) } label: {
                                DocumentLibraryRow(document: document, selected: false).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            actions(document)
                        }
                        Divider().padding(.leading, 54)
                    }
                }.padding(20).frame(maxWidth: 680)
                    .frame(maxWidth: .infinity)
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $selectedWorkflow) { workflow in
                if workflow == .documentScan { FileScannerView(reviewFirst: reviewFirst) }
                else { ContentView(reviewFirst: reviewFirst) }
            }
            .sheet(item: $panel, onDismiss: openPending) { sheet in
                switch sheet {
                case .search, .documents:
                    DocumentLibraryView(workflow: nil, focusSearch: sheet == .search, onOpen: { pendingOpen = $0 })
                case .settings: PreferencesView()
                case .photos, .files:
                    LibraryTransferView(source: sheet == .photos ? .photos : .files, onImported: { pendingOpen = $0 })
                }
            }
            .sheet(item: $editingTags) { DocumentTagsEditorView(documentID: $0.id, tags: $0.tags) }
            .alert("重命名", isPresented: $renaming) {
                TextField("文档名称", text: $name)
                Button("保存") { library.renameActiveDocument(name) }
                Button("取消", role: .cancel) {}
            }
            .alert("移到回收站？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { doc in
                Button("移到回收站", role: .destructive) {
                    do { try library.removeDocument(doc.id) } catch { errorMessage = error.localizedDescription }
                }
                Button("取消", role: .cancel) {}
            } message: { Text($0.title) }
            .alert("操作未完成", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("好", role: .cancel) {}
            } message: { Text(errorMessage ?? "") }
        }
    }

    private func startCard(_ workflow: ScanWorkflow) -> some View {
        let file = workflow == .documentScan
        return Button {
            guard library.startNewScan(workflow) else { errorMessage = library.lastError ?? "请等待当前文档保存完成"; return }
            reviewFirst = false
            selectedWorkflow = workflow
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: file ? "doc.viewfinder" : "text.viewfinder").font(.system(size: 42, weight: .medium))
                Spacer(minLength: 26)
                Text(workflow.title).font(.title3.bold())
                Text(file ? "保存纸面原貌" : "提取并编辑文字").font(.caption).opacity(0.88)
            }.padding(18).frame(maxWidth: .infinity, minHeight: 166, alignment: .leading)
                .foregroundStyle(file ? Color.white : Color(red: 0.06, green: 0.25, blue: 0.2))
                .background(file ? Color(red: 0.063, green: 0.4, blue: 0.314) : Color(red: 0.89, green: 0.95, blue: 0.92),
                            in: RoundedRectangle(cornerRadius: 14))
        }.buttonStyle(.plain)
    }

    private func importButton(_ title: String, _ symbol: String, _ sheet: Panel) -> some View {
        Button { panel = sheet } label: {
            Label(title, systemImage: symbol).font(.subheadline.weight(.medium))
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private func actions(_ doc: ScanDocument) -> some View {
        Menu {
            Button(doc.isFavorite ? "取消收藏" : "收藏", systemImage: "star") { library.toggleFavorite(doc.id) }
            Button("重命名", systemImage: "pencil") {
                library.selectDocument(doc.id)
                if library.activeDocumentID == doc.id { name = doc.title; renaming = true }
            }
            Button("编辑标签", systemImage: "tag") { editingTags = doc }
            Button("移到回收站", systemImage: "trash", role: .destructive) { deleting = doc }
        } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44) }.accessibilityLabel("管理\(doc.title)")
    }

    private func openPending() {
        if let document = pendingOpen { pendingOpen = nil; open(document) }
    }

    private func open(_ document: ScanDocument) {
        library.cancelReplacement()
        library.selectDocument(document.id)
        guard library.activeDocumentID == document.id else { errorMessage = "文档暂时不可用"; return }
        reviewFirst = !document.pages.isEmpty
        selectedWorkflow = document.workflow
    }
}

private struct PreferencesView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: ScanLibrary
    @AppStorage("pageflow.appearance") private var appearance = 0
    @AppStorage("pageflow.feedback") private var feedback = true
    @AppStorage("pageflow.manual") private var manual = false
    @State private var cloud = false
    @State private var transfer = false
    @State private var recycle = false

    var body: some View {
        NavigationStack {
            Form {
                Section("拍摄") {
                    Toggle("拍摄成功振动反馈", isOn: $feedback)
                    Toggle("文件扫描默认手动拍摄", isOn: $manual)
                }
                Section("文档与隐私") {
                    Button("云端识别", systemImage: "cloud") { cloud = true }
                    Button("备份与恢复", systemImage: "externaldrive") { transfer = true }
                    Button("回收站 · \(library.recycledItems.count) 页", systemImage: "trash") { recycle = true }
                }
                Section("偏好") {
                    Picker("外观", selection: $appearance) {
                        Text("跟随系统").tag(0); Text("浅色").tag(1); Text("深色").tag(2)
                    }
                    LabeledContent("卷页扫描", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                }
            }
            .navigationTitle("设置").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .sheet(isPresented: $cloud) { CloudOCRSettingsView() }
            .sheet(isPresented: $transfer) { LibraryTransferView() }
            .sheet(isPresented: $recycle) { RecycleBinView() }
        }
    }
}
