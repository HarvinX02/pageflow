import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct DocumentTagsEditorView: View {
    @EnvironmentObject private var library: ScanLibrary
    @Environment(\.dismiss) private var dismiss
    let documentID: UUID
    @State private var tagsText: String
    @State private var errorMessage: String?

    init(documentID: UUID, tags: [String]) {
        self.documentID = documentID
        _tagsText = State(initialValue: tags.joined(separator: ", "))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("标签") {
                    TextField("例如：学习, 工作, 书籍", text: $tagsText, axis: .vertical)
                    Text("用逗号或换行分隔标签，之后可在扫描任务中搜索。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("编辑标签")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) { Button("保存", action: saveTags) }
            }
            .alert("标签未保存", isPresented: Binding(
                get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
            )) {
                Button("好", role: .cancel) { errorMessage = nil }
            } message: { Text(errorMessage ?? "") }
        }
    }

    private func saveTags() {
        let tags = tagsText.components(separatedBy: CharacterSet(charactersIn: ",，;；\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        do {
            try library.updateTags(documentID: documentID, tags: tags)
            dismiss()
        } catch { errorMessage = error.localizedDescription }
    }
}

private struct LibraryExportFile: Identifiable {
    let id = UUID()
    let url: URL
}

struct LibraryTransferView: View {
    enum Source { case photos, files }
    var source: Source? = nil
    var onImported: ((ScanDocument) -> Void)? = nil
    @State private var workflow: ScanWorkflow = .documentScan
    @State private var selectingPhotos = false
    @EnvironmentObject private var library: ScanLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var selectingFiles = false
    @State private var selectingBackup = false
    @State private var selectedPhotos: [PhotosPickerItem] = []
    @State private var localBusy = false
    @State private var photoLoadingMessage: String?
    @State private var resultMessage: String?
    @State private var errorMessage: String?
    @State private var sharedBackup: LibraryExportFile?
    @State private var backupFileToClean: URL?

    private var busy: Bool { localBusy || library.isImporting }

    var body: some View {
        NavigationStack {
            presentedForm
                .navigationTitle(source == nil ? "导入与备份" : (source == .photos ? "相册导入" : "文件导入"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("完成") { dismiss() }.disabled(busy)
                    }
                }
                .interactiveDismissDisabled(busy)
                .photosPicker(isPresented: $selectingPhotos, selection: $selectedPhotos, maxSelectionCount: 50,
                              selectionBehavior: .ordered, matching: .images)
        }
    }

    private var presentedForm: some View {
        importPresentedForm
            .fileImporter(isPresented: $selectingBackup, allowedContentTypes: [.data]) { result in
                switch result {
                case .success(let url): restoreBackup(url)
                case .failure(let error): errorMessage = error.localizedDescription
                }
            }
            .sheet(item: $sharedBackup, onDismiss: cleanSharedBackup) { file in
                LibraryShareSheet(url: file.url)
            }
            .alert("操作未完成", isPresented: Binding(
                get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
            )) {
                Button("好", role: .cancel) { errorMessage = nil }
            } message: { Text(errorMessage ?? "") }
    }

    private var importPresentedForm: some View {
        transferForm
            .fileImporter(isPresented: $selectingFiles, allowedContentTypes: [.image, .pdf],
                          allowsMultipleSelection: true) { result in
                switch result {
                case .success(let urls): importFiles(urls)
                case .failure(let error): errorMessage = error.localizedDescription
                }
            }
            .onChange(of: selectedPhotos) { _, items in
                guard !items.isEmpty else { return }
                Task { await importPhotos(items) }
            }
    }

    private var transferForm: some View {
        Form {
            Section("导入为新任务") {
                if source != nil {
                    Picker("处理方式", selection: $workflow) {
                        ForEach(ScanWorkflow.allCases) { Text($0.title).tag($0) }
                    }.pickerStyle(.segmented)
                }
                if source != .photos {
                    Button("选择图片或 PDF", systemImage: "doc.badge.plus") { selectingFiles = true }
                }
                if source != .files {
                    Button("选择照片", systemImage: "photo.on.rectangle") { selectingPhotos = true }
                }
                Text(target == .documentScan ? "保留原图并自动增强，可在预览中裁剪。" : "按导入顺序加入新文档，并在本机识别文字。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .disabled(busy)
            if source == nil {
            Section("任务备份") {
                if let document = library.activeDocument {
                    Text("当前任务：\(document.title)").font(.subheadline)
                    Button("备份当前任务", systemImage: "square.and.arrow.up") { backup(document.id) }
                }
                Button("恢复 .pageflowbackup 备份", systemImage: "square.and.arrow.down") {
                    selectingBackup = true
                }
                Text("备份可保存到“文件”或分享至其他设备；恢复后生成新任务。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .disabled(busy)
            }
            if busy { progressSection }
            if let resultMessage {
                Section("处理结果") { Text(resultMessage).font(.subheadline).textSelection(.enabled) }
            }
        }
    }

    private var target: ScanWorkflow {
        source == nil ? (library.activeDocument?.workflow ?? .textRecognition) : workflow
    }

    private var progressSection: some View {
        Section {
            if photoLoadingMessage != nil {
                ProgressView(photoLoadingMessage ?? "正在读取照片")
            } else {
                ProgressView(value: library.operationProgress)
                Text(library.operationMessage.isEmpty ? "正在处理…" : library.operationMessage)
                    .font(.subheadline)
            }
        }
    }

    private func importFiles(_ urls: [URL], temporaryDirectory: URL? = nil, priorFailures: [String] = []) {
        guard !urls.isEmpty else { return }
        resultMessage = nil
        localBusy = true
        library.enqueueImport(urls: urls, into: nil, workflow: target) { result in
            localBusy = false
            photoLoadingMessage = nil
            selectedPhotos = []
            if let temporaryDirectory { try? FileManager.default.removeItem(at: temporaryDirectory) }
            switch result {
            case .success(let summary):
                let failures = priorFailures + summary.failedItems
                resultMessage = "已导入 \(summary.importedPages) 页。"
                if !failures.isEmpty {
                    resultMessage = (resultMessage ?? "") + "\n\(failures.count) 项未能导入：\n" + failures.prefix(8).joined(separator: "\n")
                } else if let onImported, let document = library.activeDocument, summary.importedPages > 0 {
                    onImported(document)
                    dismiss()
                }
            case .failure(let error): errorMessage = error.localizedDescription
            }
        }
    }

    @MainActor private func importPhotos(_ items: [PhotosPickerItem]) async {
        guard !busy else { return }
        localBusy = true
        resultMessage = nil
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("PageFlow-PhotoImport-\(UUID().uuidString)", isDirectory: true)
        var urls = [URL](), failures = [String]()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            for (index, item) in items.enumerated() {
                photoLoadingMessage = "正在读取照片 \(index + 1) / \(items.count)"
                do {
                    guard let data = try await item.loadTransferable(type: Data.self) else {
                        failures.append("第 \(index + 1) 张：无法读取照片")
                        continue
                    }
                    let fileExtension = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
                    let url = directory.appendingPathComponent("\(index + 1).\(fileExtension)")
                    try await Task.detached(priority: .utility) {
                        try data.write(to: url, options: .atomic)
                    }.value
                    urls.append(url)
                } catch { failures.append("第 \(index + 1) 张：\(error.localizedDescription)") }
            }
            photoLoadingMessage = nil
            if urls.isEmpty {
                try? FileManager.default.removeItem(at: directory)
                localBusy = false
                selectedPhotos = []
                errorMessage = failures.joined(separator: "\n")
                return
            }
            importFiles(urls, temporaryDirectory: directory, priorFailures: failures)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            localBusy = false
            photoLoadingMessage = nil
            selectedPhotos = []
            errorMessage = error.localizedDescription
        }
    }

    private func backup(_ documentID: UUID) {
        localBusy = true
        resultMessage = nil
        library.enqueueDocumentBackup(documentID: documentID) { result in
            localBusy = false
            switch result {
            case .success(let url):
                backupFileToClean = url
                sharedBackup = LibraryExportFile(url: url)
                resultMessage = "备份已生成，请在分享面板中存储到“文件”或选择目标应用。"
            case .failure(let error): errorMessage = error.localizedDescription
            }
        }
    }

    private func restoreBackup(_ url: URL) {
        localBusy = true
        resultMessage = nil
        library.enqueueRestoreBackup(from: url) { result in
            localBusy = false
            switch result {
            case .success(let documentID):
                library.selectDocument(documentID)
                resultMessage = "备份已恢复为新任务，可返回扫描任务查看。"
            case .failure(let error): errorMessage = error.localizedDescription
            }
        }
    }

    private func cleanSharedBackup() {
        if let url = backupFileToClean { try? FileManager.default.removeItem(at: url) }
        backupFileToClean = nil
    }
}

private struct LibraryShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
