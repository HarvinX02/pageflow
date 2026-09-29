import AVFoundation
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

struct ContentView: View {
    @EnvironmentObject private var library: ScanLibrary
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var scanner = CameraScanner()
    @State private var scanMode: ScanMode = .spread
    @State private var showingLibrary = false
    @State private var showingPages = false
    @State private var showingExport = false
    @State private var isExporting = false
    @State private var sharedFile: SharedFile?
    @State private var errorMessage: String?

    private var navigationLocked: Bool { scanner.isCapturing || isExporting }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            CameraPreview(session: scanner.session, outline: scanner.pageOutline)
                .ignoresSafeArea()

            if scanner.permissionDenied {
                permissionView
            }

            VStack(spacing: 0) {
                header
                Spacer(minLength: 16)
                statusBar
                controls
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            if let lastError = library.lastError { errorMessage = lastError }
            scanner.scansSpread = (scanMode == .spread)
            scanner.storageBusy = library.pendingCaptureCount >= 2
            scanner.onCapture = handleCapture
            updateCameraRunning()
        }
        .onDisappear { scanner.stop() }
        .onChange(of: scenePhase) { _, _ in updateCameraRunning() }
        .onChange(of: showingLibrary) { _, _ in updateCameraRunning() }
        .onChange(of: showingPages) { _, _ in updateCameraRunning() }
        .onChange(of: sharedFile?.id) { _, _ in updateCameraRunning() }
        .onChange(of: isExporting) { _, _ in updateCameraRunning() }
        .onChange(of: scanMode) { _, mode in scanner.scansSpread = (mode == .spread) }
        .onChange(of: library.lastError) { _, message in
            if let message { errorMessage = message }
        }
        .onChange(of: library.pendingCaptureCount) { _, count in
            scanner.storageBusy = count >= 2
        }
        .sheet(isPresented: $showingLibrary) {
            DocumentLibraryView()
                .environmentObject(library)
                .preferredColorScheme(.light)
        }
        .sheet(isPresented: $showingPages) {
            PageListView()
                .environmentObject(library)
                .preferredColorScheme(.light)
        }
        .sheet(item: $sharedFile) { item in
            ShareSheet(url: item.url)
        }
        .confirmationDialog("导出扫描", isPresented: $showingExport, titleVisibility: .visible) {
            Button("纯文字 PDF · A4") { exportPDF(.a4, content: .text) }
            Button("纯文字 PDF · A5") { exportPDF(.a5, content: .text) }
            Button("文字 · TXT") { exportText() }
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

    private var header: some View {
        HStack(spacing: 12) {
            Button { showingLibrary = true } label: {
                Image(systemName: "folder")
                    .font(.system(size: 19, weight: .medium))
                    .frame(width: 42, height: 42)
            }
            .accessibilityLabel("扫描任务")
            .disabled(navigationLocked)

            VStack(alignment: .leading, spacing: 2) {
                Text("卷页扫描")
                    .font(.system(size: 17, weight: .semibold))
                Text(library.activeDocument?.title ?? "新扫描")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.68))
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button { showingPages = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: "square.stack")
                    Text("\(library.activePages.count)")
                        .monospacedDigit()
                }
                .font(.system(size: 14, weight: .semibold))
                .frame(minWidth: 52, minHeight: 42)
            }
            .accessibilityLabel("查看已扫描的 \(library.activePages.count) 页")
            .disabled(navigationLocked)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 15)
        .padding(.vertical, 7)
        .background(.black.opacity(0.52))
    }

    private var statusBar: some View {
        HStack(spacing: 8) {
            Image(systemName: scanner.isRunning ? "viewfinder" : "camera.fill")
                .font(.system(size: 14))
                .foregroundStyle(Color(red: 0.44, green: 0.90, blue: 0.67))
            Text(isExporting ? "正在生成 PDF" : scanner.statusText)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(2)
            Spacer(minLength: 0)
            if library.pendingCaptureCount > 0 || isExporting {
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
            HStack(spacing: 15) {
                Picker("扫描方式", selection: $scanMode) {
                    ForEach(ScanMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityLabel("扫描方式")
                .disabled(navigationLocked)

                Toggle("自动", isOn: $scanner.autoEnabled)
                    .font(.system(size: 13, weight: .medium))
                    .tint(Color(red: 0.40, green: 0.79, blue: 0.57))
                    .fixedSize(horizontal: true, vertical: false)
            }

            if !library.activePages.isEmpty {
                filmstrip
            }

            HStack(alignment: .center) {
                Button { showingPages = true } label: {
                    controlLabel("square.stack", "页面")
                }
                .accessibilityLabel("整理扫描页面")
                .disabled(navigationLocked)

                Spacer()

                Button { scanner.captureManually() } label: {
                    controlLabel("viewfinder", "补扫")
                }
                .disabled(!scanner.isRunning || scanner.storageBusy)
                .accessibilityLabel("手动补扫")

                Spacer()

                Button { showingExport = true } label: {
                    controlLabel("square.and.arrow.up", "导出")
                }
                .disabled(library.activePages.isEmpty || library.pendingCaptureCount > 0 || scanner.isCapturing || isExporting)
                .accessibilityLabel("导出扫描")
            }
            .padding(.horizontal, 15)
        }
        .padding(.horizontal, 18)
        .padding(.top, 15)
        .padding(.bottom, 11)
        .foregroundStyle(.white)
        .background(Color(red: 0.10, green: 0.19, blue: 0.17))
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
                    .disabled(navigationLocked)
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

    private func handleCapture(_ image: UIImage, isSpread: Bool) {
        library.enqueueCapture(image, splitSpread: isSpread) { result in
            switch result {
            case .success:
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            case .failure(let error):
                errorMessage = "保存扫描页失败：\(error.localizedDescription)"
            }
        }
    }

    private func updateCameraRunning() {
        if scenePhase == .active && !showingLibrary && !showingPages && sharedFile == nil && !isExporting {
            scanner.start()
        } else {
            scanner.stop()
        }
    }

    private func exportPDF(_ paper: PDFPaper, content: PDFContent) {
        guard !scanner.isCapturing else {
            errorMessage = "当前页面正在扫描，请稍后导出。"
            return
        }
        isExporting = true
        scanner.stop()
        library.enqueuePDFExport(paper: paper, content: content) { result in
            isExporting = false
            switch result {
            case .success(let url): sharedFile = SharedFile(url: url)
            case .failure(let error): errorMessage = "导出 PDF 失败：\(error.localizedDescription)"
            }
        }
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

private struct ShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
