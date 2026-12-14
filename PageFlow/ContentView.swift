import AVFoundation
import Combine
import ImageIO
import PDFKit
import SwiftUI
import UIKit

private enum ScanMode: String, CaseIterable, Identifiable {
    case single
    case spread

    var id: String { rawValue }
    var title: String { self == .single ? "单页" : "双页" }
}

private struct SharedFile: Identifiable {
    let id = UUID()
    let url: URL
}

private struct PDFPreviewItem: Identifiable {
    let id = UUID()
    let url: URL
    let paper: PDFPaper
    let content: PDFContent
}

private struct ImagePreviewItem: Identifiable {
    let id = UUID()
    let urls: [URL]
    let title: String
}

private enum ExportPreviewRequest {
    case pdf(PDFPaper, PDFContent)
    case stitchedImages
    case pageImages

    var needsOCR: Bool {
        if case .pdf(_, .text) = self { return true }
        return false
    }

    var progressTitle: String {
        switch self {
        case .pdf: return "正在生成 PDF"
        case .stitchedImages: return "正在拼接扫描图片"
        case .pageImages: return "正在整理扫描图片"
        }
    }
}

struct ContentView: View {
    @EnvironmentObject private var library: ScanLibrary
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var scanner = CameraScanner()
    @AppStorage("pageflow.scanner.bottomControlsCollapsed.v2") private var bottomControlsCollapsed = false
    @AppStorage("pageflow.feedback") private var feedback = true
    @State private var scanMode: ScanMode = .single
    @State private var showingLibrary = false
    @State private var showingPages = false
    @State private var showingFinishOptions = false
    @State private var showingCloudOCR = false
    @State private var isPreparingPreview = false
    @State private var requestedPreview: ExportPreviewRequest?
    @State private var previewNeedsOCR = false
    @State private var previewRequestID = UUID()
    @State private var pdfPreview: PDFPreviewItem?
    @State private var imagePreview: ImagePreviewItem?
    @State private var previewFiles = Set<URL>()
    @State private var sharedFile: SharedFile?
    @State private var errorMessage: String?
    @State private var recycleNotice: String?
    @State private var recycleNoticeID = UUID()
    @State private var modeBeforeReplacement: ScanMode?
    @State private var replacementIsSaving = false

    init(reviewFirst: Bool = false) {
        _showingPages = State(initialValue: reviewFirst)
    }

    private var navigationLocked: Bool { scanner.isCapturing || isPreparingPreview || replacementIsSaving }

    private var replacementPageNumber: Int? {
        guard let pageID = library.replacementTargetPageID,
              let index = library.activePages.firstIndex(where: { $0.id == pageID }) else { return nil }
        return index + 1
    }

    private var showsBottomControls: Bool {
        !bottomControlsCollapsed
    }

    private var scannerIsPhysicallyLandscape: Bool {
        scanner.frameOrientation.isLandscape
    }

    private var statusText: String {
        if replacementIsSaving { return "正在保存重扫页，原页将在成功后移入回收站" }
        if let number = replacementPageNumber, !scanner.autoEnabled {
            return "重扫第 \(number) 页：对准单页后点击开始扫描"
        }
        if isPreparingPreview {
            if library.pendingCaptureCount > 0 { return "正在保存扫描页" }
            if requestedPreview?.needsOCR == true && library.pendingOCRCount > 0 { return "正在识别文字" }
            return requestedPreview?.progressTitle ?? "正在生成预览"
        }
        if !scanner.autoEnabled && !scanner.permissionDenied {
            return library.pendingCaptureCount > 0 ? "正在保存扫描页" : "扫描已暂停"
        }
        return scanner.statusText
    }

    var body: some View {
        presentedScanner
            .navigationBarBackButtonHidden(navigationLocked || library.pendingCaptureCount > 0)
            .confirmationDialog("完成扫描", isPresented: $showingFinishOptions, titleVisibility: .visible) {
                Button("预览原排版文字 PDF · A4") { finishScanAndPreview(.a4) }
                Button("预览原排版文字 PDF · A5") { finishScanAndPreview(.a5) }
                Button("预览扫描图片 PDF · A4") { finishScanAndPreview(.a4, content: .originalImage) }
                Button("预览裁剪拼接长图") { beginExportPreview(.stitchedImages) }
                Button("预览裁剪后的逐页图片") { beginExportPreview(.pageImages) }
                Button("导出文字 · TXT") { exportText() }
            }
            .alert("操作未完成", isPresented: isShowingError) {
                Button("好", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
    }

    private var scannerLayout: some View {
        GeometryReader { geometry in
            let isLandscape = geometry.size.width > geometry.size.height || scannerIsPhysicallyLandscape

            ZStack {
                Color.black.ignoresSafeArea()

                CameraPreview(session: scanner.session, outline: scanner.pageOutline,
                              orientation: scanner.frameOrientation)
                    .ignoresSafeArea()

                if scanner.permissionDenied {
                    permissionView
                }

                if isLandscape {
                    landscapeScannerOverlay
                } else {
                    portraitScannerOverlay
                }
            }
        }
        .environment(\.colorScheme, .dark)
    }

    private var portraitScannerOverlay: some View {
        VStack(spacing: 0) {
            header
            scannerNotices
            Spacer(minLength: 16)
            if showsBottomControls {
                statusBar
                controls
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .bottom) {
            if bottomControlsCollapsed {
                portraitCaptureButton
                    .padding(.bottom, 18)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if bottomControlsCollapsed {
                collapseControlsButton
                    .background(.black.opacity(0.32), in: Circle())
                    .padding(.trailing, 12)
                    .padding(.bottom, 14)
            }
        }
    }

    private var landscapeScannerOverlay: some View {
        let rotationDegrees = scanner.frameOrientation.controlRotationDegrees
        let isClockwise = scanner.frameOrientation == .landscapeLeft

        return ZStack {
            scannerNotices
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.leading, 70)
                .padding(.top, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .top) {
            if isClockwise {
                landscapeToolbar(rotationDegrees: rotationDegrees)
                    .padding(.top, 10)
            } else {
                landscapeCaptureButton(rotationDegrees: rotationDegrees)
                    .padding(.top, 56)
            }
        }
        .overlay(alignment: .bottom) {
            if isClockwise {
                landscapeCaptureButton(rotationDegrees: rotationDegrees)
                    .padding(.bottom, 14)
            } else {
                landscapeToolbar(rotationDegrees: rotationDegrees)
                    .padding(.bottom, 10)
            }
        }
        .overlay(alignment: .trailing) {
            if isClockwise {
                landscapeStatusPill(rotationDegrees: rotationDegrees)
                    .padding(.trailing, 12)
            }
        }
        .overlay(alignment: .leading) {
            if !isClockwise {
                landscapeStatusPill(rotationDegrees: rotationDegrees)
                    .padding(.leading, 12)
            }
        }
    }

    private var scannerNotices: some View {
        VStack(spacing: 0) {
            if let number = replacementPageNumber {
                HStack(spacing: 12) {
                    Text(replacementIsSaving ? "正在替换第 \(number) 页" : "重扫第 \(number) 页 · 仅替换这一页")
                        .font(.caption.weight(.semibold))
                    Spacer(minLength: 0)
                    Button("取消重扫") { cancelReplacement() }
                        .font(.caption.weight(.semibold))
                        .disabled(navigationLocked)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color.orange.opacity(0.7))
            }
            if let recycleNotice {
                Text(recycleNotice)
                    .font(.caption)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity)
                    .background(.black.opacity(0.72))
            }
        }
    }

    private var lifecycleScanner: some View {
        scannerLayout
        .onAppear {
            UIDevice.current.beginGeneratingDeviceOrientationNotifications()
            scanner.updateFrameOrientation(UIDevice.current.orientation)
            if let lastError = library.lastError { errorMessage = lastError }
            scanner.scansSpread = (scanMode == .spread)
            scanner.storageBusy = library.pendingCaptureCount >= 2
            scanner.onCapture = handleCapture
            updateCameraRunning()
        }
        .onDisappear {
            UIDevice.current.endGeneratingDeviceOrientationNotifications()
            library.cancelReplacement()
            scanner.stop()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
            scanner.updateFrameOrientation(UIDevice.current.orientation)
        }
        .onChange(of: scenePhase) { _, _ in updateCameraRunning() }
        .onChange(of: showingLibrary) { _, _ in updateCameraRunning() }
        .onChange(of: showingPages) { _, _ in updateCameraRunning() }
        .onChange(of: showingCloudOCR) { _, _ in updateCameraRunning() }
        .onChange(of: sharedFile?.id) { _, _ in updateCameraRunning() }
        .onChange(of: isPreparingPreview) { _, _ in updateCameraRunning() }
        .onChange(of: pdfPreview?.id) { _, _ in updateCameraRunning() }
        .onChange(of: imagePreview?.id) { _, _ in updateCameraRunning() }
        .onChange(of: scanMode) { _, mode in scanner.scansSpread = (mode == .spread) }
        .onChange(of: library.replacementTargetPageID) { _, target in
            if target != nil { beginReplacement() }
            else { finishReplacementMode() }
        }
    }

    private var observedScanner: some View {
        lifecycleScanner
        .onChange(of: library.documents) { _, _ in preparePDFPreviewIfReady() }
        .onChange(of: library.ocrRevision) { _, _ in preparePDFPreviewIfReady() }
        .onChange(of: library.lastError) { _, message in
            if let message {
                // Image exports remain usable when OCR fails on a saved scan.
                if isPreparingPreview && !previewNeedsOCR && library.lastErrorIsOCR { return }
                if isPreparingPreview { cancelPreviewPreparation() }
                errorMessage = message
            }
        }
        .onChange(of: library.pendingCaptureCount) { _, count in
            scanner.storageBusy = count >= 2
            preparePDFPreviewIfReady()
        }
        .onChange(of: library.recycledItems.map(\.id)) { oldIDs, _ in
            let previous = Set(oldIDs)
            let automaticItems = library.recycledItems.filter {
                !previous.contains($0.id) && $0.documentID == library.activeDocumentID &&
                ($0.reason == .duplicate || $0.reason == .obstructed)
            }
            if !automaticItems.isEmpty {
                recycleNotice = "\(automaticItems.count) 页已移入回收站，可在扫描任务中检查并恢复"
                recycleNoticeID = UUID()
            }
        }
        .task(id: recycleNoticeID) {
            guard recycleNotice != nil else { return }
            do { try await Task.sleep(for: .seconds(5)) }
            catch { return }
            recycleNotice = nil
        }
    }

    private var presentedScanner: some View {
        observedScanner
        .sheet(isPresented: $showingLibrary) {
            DocumentLibraryView()
                .environmentObject(library)
        }
        .sheet(isPresented: $showingPages) {
            PageListView()
                .environmentObject(library)
        }
        .sheet(isPresented: $showingCloudOCR) {
            CloudOCRDocumentView()
        }
        .sheet(item: $sharedFile) { item in
            ShareSheet(url: item.url)
        }
        .sheet(item: $pdfPreview, onDismiss: {
            cleanDismissedPreviews()
        }) { item in
            PDFPreviewSheet(item: item)
        }
        .sheet(item: $imagePreview, onDismiss: {
            cleanDismissedPreviews()
        }) { item in
            ImageExportPreviewSheet(item: item)
        }
    }

    private var isShowingError: Binding<Bool> {
        Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )
    }

    private func cleanDismissedPreviews() {
        let activeURLs = Set((pdfPreview.map { [$0.url] } ?? []) + (imagePreview?.urls ?? []))
        for url in previewFiles where !activeURLs.contains(url) {
            try? FileManager.default.removeItem(at: url)
        }
        previewFiles = activeURLs
    }

    private var header: some View {
        HStack(spacing: 5) {
            Button { showingLibrary = true } label: {
                Image(systemName: "folder")
                    .font(.system(size: 19, weight: .medium))
                    .frame(width: 40, height: 42)
            }
            .accessibilityLabel("扫描任务")
            .disabled(navigationLocked || library.replacementTargetPageID != nil)

            VStack(alignment: .leading, spacing: 2) {
                Text("卷页扫描")
                    .font(.system(size: 17, weight: .semibold))
                    .lineLimit(1)
                Text(showsBottomControls ? (library.activeDocument?.title ?? "新扫描") : statusText)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.78))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(-1)

            scannerActionsMenu
            pagesHeaderButton
            if !bottomControlsCollapsed { collapseControlsButton }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .shadow(color: .black.opacity(0.82), radius: 4, y: 1)
    }

    private var pagesHeaderButton: some View {
        Button { showingPages = true } label: {
            HStack(spacing: 5) {
                Image(systemName: "square.stack")
                Text("\(library.activePages.count)").monospacedDigit()
            }
            .font(.system(size: 14, weight: .semibold))
            .frame(minWidth: 46, minHeight: 42)
        }
        .accessibilityLabel("查看已扫描的 \(library.activePages.count) 页")
        .disabled(navigationLocked || library.replacementTargetPageID != nil)
    }

    private var collapseControlsButton: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.18)) { bottomControlsCollapsed.toggle() }
        } label: {
            Image(systemName: bottomControlsCollapsed ? "chevron.up" : "chevron.down")
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 36, height: 42)
        }
        .accessibilityLabel(bottomControlsCollapsed ? "展开底部工具栏" : "收起底部工具栏")
        .accessibilityHint("只改变工具栏显示，不影响连续扫描")
    }

    private var portraitCaptureButton: some View {
        VStack(spacing: 5) {
            Button { scanner.autoEnabled.toggle() } label: {
                Image(systemName: scanner.autoEnabled ? "pause.fill" : "play.fill")
                    .font(.system(size: 19, weight: .bold))
                    .frame(width: 58, height: 58)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.circle)
            .tint(scanner.autoEnabled ? Color(red: 0.70, green: 0.38, blue: 0.24) :
                Color(red: 0.24, green: 0.55, blue: 0.39))
            .accessibilityLabel(scanner.autoEnabled ? "暂停扫描" : "开始扫描")
            .disabled(navigationLocked || scanner.permissionDenied)

            Text(scanner.autoEnabled ? "暂停" : "开始")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white)
        }
        .shadow(color: .black.opacity(0.82), radius: 4)
    }

    private func landscapeToolbar(rotationDegrees: CGFloat) -> some View {
        HStack(spacing: 10) {
            Button { showingLibrary = true } label: {
                landscapeIcon("folder", rotationDegrees: rotationDegrees)
            }
            .accessibilityLabel("扫描任务")
            .disabled(navigationLocked || library.replacementTargetPageID != nil)

            landscapeActionsMenu(rotationDegrees: rotationDegrees)
            landscapePagesButton(rotationDegrees: rotationDegrees)
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.82), radius: 4)
    }

    private func landscapeActionsMenu(rotationDegrees: CGFloat) -> some View {
        Menu {
            LocalOCREngineMenu()
            Button("增强识别", systemImage: "cloud") { showingCloudOCR = true }
            scanDirectionMenu
            Picker("单页或双页", selection: $scanMode) {
                ForEach(ScanMode.allCases) { mode in Text(mode.title).tag(mode) }
            }
            .disabled(navigationLocked || scanner.autoEnabled || library.replacementTargetPageID != nil)
            Divider()
            Button("补扫", systemImage: "viewfinder") { scanner.captureManually() }
                .disabled(!scanner.isRunning || !scanner.autoEnabled || scanner.storageBusy || navigationLocked)
            Button(isPreparingPreview ? "取消导出预览" : "完成扫描", systemImage: "checkmark.circle") {
                if isPreparingPreview { cancelPreviewPreparation() }
                else { scanner.autoEnabled = false; showingFinishOptions = true }
            }
            .disabled(!isPreparingPreview && (library.activePages.isEmpty || scanner.isCapturing || library.replacementTargetPageID != nil))
        } label: {
            landscapeIcon("ellipsis.circle", rotationDegrees: rotationDegrees)
        }
        .accessibilityLabel("扫描方向与更多操作")
    }

    private func landscapePagesButton(rotationDegrees: CGFloat) -> some View {
        Button { showingPages = true } label: {
            landscapeIcon("square.stack", rotationDegrees: rotationDegrees)
        }
        .accessibilityLabel("查看已扫描的 \(library.activePages.count) 页")
        .disabled(navigationLocked || library.replacementTargetPageID != nil)
    }

    private func landscapeStatusPill(rotationDegrees: CGFloat) -> some View {
        HStack(spacing: 7) {
            Image(systemName: isPreparingPreview ? "doc.text" :
                (scanner.autoEnabled ? "viewfinder" : "pause.circle"))
            Text(statusText)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
            if library.pendingCaptureCount > 0 || isPreparingPreview {
                ProgressView()
                    .tint(.white)
                    .scaleEffect(0.72)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.black.opacity(0.34), in: Capsule())
        .shadow(color: .black.opacity(0.82), radius: 4)
        .rotationEffect(.degrees(Double(rotationDegrees)))
    }

    private func landscapeCaptureButton(rotationDegrees: CGFloat) -> some View {
        Button { scanner.autoEnabled.toggle() } label: {
            Image(systemName: scanner.autoEnabled ? "pause.fill" : "play.fill")
                .font(.system(size: 19, weight: .bold))
                .frame(width: 58, height: 58)
                .rotationEffect(.degrees(Double(rotationDegrees)))
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.circle)
        .tint(scanner.autoEnabled ? Color(red: 0.70, green: 0.38, blue: 0.24) :
            Color(red: 0.24, green: 0.55, blue: 0.39))
        .accessibilityLabel(scanner.autoEnabled ? "暂停扫描" : "开始扫描")
        .disabled(navigationLocked || scanner.permissionDenied)
    }

    private func landscapeIcon(_ symbol: String, rotationDegrees: CGFloat) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 19, weight: .medium))
            .frame(width: 46, height: 46)
            .rotationEffect(.degrees(Double(rotationDegrees)))
    }

    private var scannerActionsMenu: some View {
        Menu {
            LocalOCREngineMenu()
            Button("增强识别", systemImage: "cloud") { showingCloudOCR = true }
            scanDirectionMenu
            Picker("单页或双页", selection: $scanMode) {
                ForEach(ScanMode.allCases) { mode in Text(mode.title).tag(mode) }
            }
            .disabled(navigationLocked || scanner.autoEnabled || library.replacementTargetPageID != nil)
            Divider()
            Button("补扫", systemImage: "viewfinder") { scanner.captureManually() }
                .disabled(!scanner.isRunning || !scanner.autoEnabled || scanner.storageBusy || navigationLocked)
            Button(isPreparingPreview ? "取消导出预览" : "完成扫描", systemImage: "checkmark.circle") {
                if isPreparingPreview { cancelPreviewPreparation() }
                else { scanner.autoEnabled = false; showingFinishOptions = true }
            }
            .disabled(!isPreparingPreview && (library.activePages.isEmpty || scanner.isCapturing || library.replacementTargetPageID != nil))
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 20, weight: .medium))
                .frame(width: 38, height: 42)
        }
        .accessibilityLabel("扫描方向与更多操作")
    }

    private var scanDirectionMenu: some View {
        Menu {
            Picker("扫描方向", selection: $scanner.orientationMode) {
                ForEach(ScannerOrientationMode.allCases) { mode in Text(mode.title).tag(mode) }
            }
            .pickerStyle(.inline)
        } label: {
            Label("扫描方向：\(scanner.orientationMode.title)", systemImage: "rotate.right")
        }
        .disabled(navigationLocked)
    }
    private var statusBar: some View {
        HStack(spacing: 8) {
            Image(systemName: isPreparingPreview ? "doc.text" :
                (scanner.autoEnabled ? "viewfinder" : "pause.circle"))
                .font(.system(size: 14))
                .foregroundStyle(Color(red: 0.44, green: 0.90, blue: 0.67))
            Text(statusText)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(2)
            Spacer(minLength: 0)
            if library.pendingCaptureCount > 0 || isPreparingPreview {
                ProgressView()
                    .tint(.white)
                    .scaleEffect(0.75)
                if library.pendingCaptureCount > 0 {
                    Text("\(library.pendingCaptureCount)")
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .foregroundStyle(.white)
        .background(.black.opacity(0.68))
    }

    private var controls: some View {
        VStack(spacing: 15) {
            HStack {
                Picker("扫描方式", selection: $scanMode) {
                    ForEach(ScanMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityLabel("扫描方式")
                .disabled(navigationLocked || scanner.autoEnabled || library.replacementTargetPageID != nil)
                .frame(maxWidth: .infinity)
            }

            if !library.activePages.isEmpty {
                filmstrip
            }

            HStack(alignment: .center) {
                Button { showingPages = true } label: {
                    controlLabel("square.stack", "页面")
                }
                .accessibilityLabel("整理扫描页面")
                .disabled(navigationLocked || library.replacementTargetPageID != nil)

                Spacer()

                Button { scanner.captureManually() } label: {
                    controlLabel("viewfinder", "补扫")
                }
                .disabled(!scanner.isRunning || !scanner.autoEnabled ||
                          scanner.storageBusy || navigationLocked)
                .accessibilityLabel("手动补扫")

                Spacer()

                Button {
                    if isPreparingPreview {
                        cancelPreviewPreparation()
                    } else {
                        scanner.autoEnabled = false
                        showingFinishOptions = true
                    }
                } label: {
                    controlLabel(isPreparingPreview ? "xmark" : "checkmark.circle",
                                 isPreparingPreview ? "取消" : "完成")
                }
                .disabled(!isPreparingPreview && (library.activePages.isEmpty || scanner.isCapturing || library.replacementTargetPageID != nil))
                .accessibilityLabel(isPreparingPreview ? "取消导出预览" : "完成扫描并选择导出格式")
            }
            .padding(.horizontal, 15)
        }
        .padding(.horizontal, 18)
        .padding(.top, 56)
        .padding(.bottom, 11)
        .foregroundStyle(.white)
        .background(.black.opacity(0.68))
        .overlay(alignment: .top) {
            portraitCaptureButton
                .offset(y: -36)
        }
    }

    private var filmstrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 9) {
                ForEach(library.activePages) { page in
                    Button { showingPages = true } label: {
                        PageThumbnail(page: page, size: CGSize(width: 60, height: 76))
                            .environmentObject(library)
                    }
                    .accessibilityLabel("查看第 \((library.activePages.firstIndex(of: page) ?? 0) + 1) 页")
                    .disabled(navigationLocked || library.replacementTargetPageID != nil)
                }
            }
            .padding(.vertical, 2)
        }
        .frame(height: 80)
    }

    private var permissionView: some View {
        VStack(spacing: 14) {
            Image(systemName: "camera.fill")
                .font(.system(size: 32))
            Text("无法使用摄像头")
                .font(.system(size: 18, weight: .semibold))
            Button("打开设置") {
                guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                UIApplication.shared.open(url)
            }
            .buttonStyle(.borderedProminent)
        }
        .foregroundStyle(.white)
        .padding(20)
    }

    private func controlLabel(_ symbol: String, _ title: String) -> some View {
        VStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 21, weight: .medium))
                .frame(height: 26)
            Text(title)
                .font(.system(size: 11, weight: .medium))
        }
        .frame(width: 58, height: 58)
    }

    private func handleCapture(_ payload: ScanCapturePayload) {
        let replacing = library.replacementTargetPageID != nil
        let pageNumber = replacementPageNumber
        if replacing {
            // Only an explicitly requested single-page replacement stops after one photo.
            // Ordinary automatic scanning always remains enabled across captures.
            scanner.autoEnabled = false
            replacementIsSaving = true
        }
        library.enqueueCapture(payload) { result in
            replacementIsSaving = false
            switch result {
            case .success:
                if feedback { UINotificationFeedbackGenerator().notificationOccurred(.success) }
                if replacing {
                    recycleNotice = "第 \(pageNumber ?? 1) 页已重扫，原页已移入回收站"
                    recycleNoticeID = UUID()
                    finishReplacementMode()
                }
            case .failure(let error):
                errorMessage = replacing
                    ? "重扫页保存失败，原页仍然保留：\(error.localizedDescription)"
                    : "保存扫描页失败：\(error.localizedDescription)"
            }
        }
    }

    private func beginReplacement() {
        if modeBeforeReplacement == nil { modeBeforeReplacement = scanMode }
        scanner.autoEnabled = false
        scanMode = .single
        scanner.scansSpread = false
        showingPages = false
        showingLibrary = false
        updateCameraRunning()
    }

    private func finishReplacementMode() {
        guard let previousMode = modeBeforeReplacement else { return }
        scanner.autoEnabled = false
        scanMode = previousMode
        scanner.scansSpread = (previousMode == .spread)
        modeBeforeReplacement = nil
    }

    private func cancelReplacement() {
        guard !navigationLocked else { return }
        scanner.autoEnabled = false
        library.cancelReplacement()
        finishReplacementMode()
    }

    private func updateCameraRunning() {
        if scenePhase == .active && !showingLibrary && !showingPages && !showingCloudOCR &&
            sharedFile == nil && pdfPreview == nil && imagePreview == nil && !isPreparingPreview {
            scanner.start()
        } else {
            if scanner.autoEnabled { scanner.autoEnabled = false }
            scanner.stop()
        }
    }

    private func finishScanAndPreview(_ paper: PDFPaper, content: PDFContent = .text) {
        beginExportPreview(.pdf(paper, content))
    }

    private func beginExportPreview(_ request: ExportPreviewRequest) {
        guard !scanner.isCapturing else {
            errorMessage = "当前页面正在扫描，请稍后完成。"
            return
        }
        scanner.autoEnabled = false
        scanner.stop()
        previewRequestID = UUID()
        requestedPreview = request
        previewNeedsOCR = request.needsOCR
        isPreparingPreview = true
        preparePDFPreviewIfReady()
    }

    private func preparePDFPreviewIfReady() {
        guard isPreparingPreview, let request = requestedPreview else { return }
        guard library.pendingCaptureCount == 0 else { return }
        if request.needsOCR && library.failedOCRCount > 0 {
            cancelPreviewPreparation()
            errorMessage = "有页面识别失败，请在页面列表中重新识别后再预览。"
            return
        }
        guard !request.needsOCR || library.pendingOCRCount == 0 else { return }

        requestedPreview = nil
        let requestID = previewRequestID
        switch request {
        case .pdf(let paper, let content):
            preparePDF(paper: paper, content: content, requestID: requestID)
        case .stitchedImages:
            library.enqueueStitchedImageExport { result in
                receiveImageExport(result, title: "裁剪拼接长图", requestID: requestID)
            }
        case .pageImages:
            library.enqueuePageImagesExport { result in
                receiveImageExport(result, title: "逐页扫描图片", requestID: requestID)
            }
        }
    }

    private func preparePDF(paper: PDFPaper, content: PDFContent, requestID: UUID) {
        library.enqueuePDFExport(paper: paper, content: content) { result in
            guard requestID == previewRequestID else {
                if case .success(let url) = result { try? FileManager.default.removeItem(at: url) }
                return
            }
            switch result {
            case .success(let url):
                if let document = PDFDocument(url: url), document.pageCount > 0 {
                    previewFiles.insert(url)
                    pdfPreview = PDFPreviewItem(url: url, paper: paper, content: content)
                } else {
                    try? FileManager.default.removeItem(at: url)
                    errorMessage = "生成的 PDF 无法预览，请重试。"
                }
            case .failure(let error): errorMessage = "生成 PDF 预览失败：\(error.localizedDescription)"
            }
            isPreparingPreview = false
        }
    }

    private func receiveImageExport(_ result: Result<[URL], Error>, title: String, requestID: UUID) {
        guard requestID == previewRequestID else {
            if case .success(let urls) = result {
                for url in urls { try? FileManager.default.removeItem(at: url) }
            }
            return
        }
        switch result {
        case .success(let urls):
            if urls.isEmpty {
                errorMessage = "没有可预览的图片，请检查扫描页后重试。"
            } else {
                previewFiles.formUnion(urls)
                imagePreview = ImagePreviewItem(urls: urls, title: title)
            }
        case .failure(let error):
            errorMessage = "生成图片预览失败：\(error.localizedDescription)"
        }
        isPreparingPreview = false
    }

    private func cancelPreviewPreparation() {
        previewRequestID = UUID()
        requestedPreview = nil
        isPreparingPreview = false
    }

    private func exportText() {
        guard !scanner.isCapturing else {
            errorMessage = "当前页面正在扫描，请稍后导出。"
            return
        }
        scanner.stop()
        do {
            sharedFile = SharedFile(url: try library.exportText())
        } catch {
            errorMessage = "导出文字失败：\(error.localizedDescription)"
            updateCameraRunning()
        }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct PDFPreviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    let item: PDFPreviewItem

    var body: some View {
        NavigationStack {
            PDFPageView(url: item.url)
                .navigationTitle("\(item.content == .text ? "原排版文字" : "扫描图片") PDF · \(item.paper.rawValue)")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { dismiss() } label: {
                            Image(systemName: "xmark")
                        }
                        .accessibilityLabel("返回扫描")
                    }
                }
                .safeAreaInset(edge: .bottom) {
                    ShareLink(item: item.url) {
                        Label("导出 PDF", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.regularMaterial)
                }
        }
    }
}

private struct PDFPageView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.backgroundColor = .secondarySystemBackground
        view.document = PDFDocument(url: url)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {}
}

private struct ImageExportPreviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    let item: ImagePreviewItem
    @State private var selectedIndex = 0
    @State private var previewImage: UIImage?

    private var currentURL: URL? {
        item.urls.indices.contains(selectedIndex) ? item.urls[selectedIndex] : nil
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if item.urls.count > 1 { imageNavigation }
                ScrollView {
                    if let previewImage {
                        Image(uiImage: previewImage)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity)
                    } else {
                        ContentUnavailableView("无法读取预览", systemImage: "photo",
                                               description: Text("请返回后重新生成图片。"))
                    }
                }
                .background(Color(.secondarySystemBackground))
            }
            .navigationTitle(item.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("返回") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) { imageExportActions }
            .task(id: selectedIndex) { loadPreview() }
        }
    }

    private var imageNavigation: some View {
        HStack {
            Button { selectedIndex -= 1 } label: {
                Image(systemName: "chevron.left").frame(width: 44, height: 44)
            }
            .disabled(selectedIndex == 0)
            .accessibilityLabel("上一张")
            Spacer()
            Text("\(selectedIndex + 1) / \(item.urls.count)")
                .font(.subheadline.monospacedDigit())
            Spacer()
            Button { selectedIndex += 1 } label: {
                Image(systemName: "chevron.right").frame(width: 44, height: 44)
            }
            .disabled(selectedIndex >= item.urls.count - 1)
            .accessibilityLabel("下一张")
        }
        .padding(.horizontal, 12)
    }

    private var imageExportActions: some View {
        VStack(spacing: 8) {
            Text("共 \(item.urls.count) 张图片 · 确认预览后导出")
                .font(.caption)
                .foregroundStyle(.secondary)
            ShareLink(items: item.urls) {
                Label(item.urls.count > 1 ? "导出全部图片" : "导出图片", systemImage: "square.and.arrow.up")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            if item.urls.count > 1, let currentURL {
                ShareLink(item: currentURL) { Text("仅导出当前图片") }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial)
    }

    private func loadPreview() {
        previewImage = nil
        guard let currentURL,
              let source = CGImageSourceCreateWithURL(currentURL as CFURL, nil) else { return }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 10000,
            kCGImageSourceShouldCacheImmediately: true
        ]
        if let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
            previewImage = UIImage(cgImage: image)
        }
    }
}
