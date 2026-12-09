import AVFoundation
import Combine
import CoreImage
import CoreMotion
import ImageIO
import UIKit
import Vision

enum ScannerFrameOrientation: Equatable {
    case portrait
    case portraitUpsideDown
    case landscapeLeft
    case landscapeRight

    init?(deviceOrientation: UIDeviceOrientation) {
        switch deviceOrientation {
        case .portrait: self = .portrait
        case .portraitUpsideDown: self = .portraitUpsideDown
        case .landscapeLeft: self = .landscapeLeft
        case .landscapeRight: self = .landscapeRight
        default: return nil
        }
    }

    var visionOrientation: CGImagePropertyOrientation {
        switch self {
        case .portrait: return .right
        case .portraitUpsideDown: return .left
        case .landscapeLeft: return .up
        case .landscapeRight: return .down
        }
    }

    var photoRotationAngle: CGFloat {
        switch self {
        case .portrait: return 90
        case .portraitUpsideDown: return 270
        case .landscapeLeft: return 0
        case .landscapeRight: return 180
        }
    }

    func captureDevicePoint(fromVisionPoint point: CGPoint) -> CGPoint {
        switch self {
        case .portrait:
            return CGPoint(x: 1 - point.y, y: 1 - point.x)
        case .portraitUpsideDown:
            return CGPoint(x: point.y, y: point.x)
        case .landscapeLeft:
            return CGPoint(x: point.x, y: 1 - point.y)
        case .landscapeRight:
            return CGPoint(x: 1 - point.x, y: point.y)
        }
    }

    func orientedAspect(rawWidth: Int, rawHeight: Int) -> CGFloat {
        switch self {
        case .portrait, .portraitUpsideDown:
            return CGFloat(rawHeight) / CGFloat(rawWidth)
        case .landscapeLeft, .landscapeRight:
            return CGFloat(rawWidth) / CGFloat(rawHeight)
        }
    }

    var isLandscape: Bool {
        switch self {
        case .landscapeLeft, .landscapeRight: return true
        case .portrait, .portraitUpsideDown: return false
        }
    }

    var controlRotationDegrees: CGFloat {
        switch self {
        case .landscapeLeft: return 90
        case .landscapeRight: return -90
        case .portrait, .portraitUpsideDown: return 0
        }
    }
}

struct ScannerCaptureRegion {
    let corners: [CGPoint]
    let videoAspect: CGFloat
    let timestamp: TimeInterval
}

enum ScannerOrientationMode: String, CaseIterable, Identifiable {
    case automatic, portrait, landscapeLeft, landscapeRight
    var id: String { rawValue }
    var title: String {
        switch self {
        case .automatic: return "自动方向"
        case .portrait: return "固定竖屏"
        case .landscapeLeft: return "固定横屏 · 左转"
        case .landscapeRight: return "固定横屏 · 右转"
        }
    }

    func resolved(automatic orientation: ScannerFrameOrientation) -> ScannerFrameOrientation {
        switch self {
        case .automatic: return orientation
        case .portrait: return .portrait
        case .landscapeLeft: return .landscapeLeft
        case .landscapeRight: return .landscapeRight
        }
    }
}

/// Gravity remains available when the system locks the interface orientation. Near-flat
/// readings and diagonal transitions deliberately preserve the last reliable direction.
struct ScannerGravityOrientation {
    private(set) var orientation: ScannerFrameOrientation = .portrait
    private var pending: ScannerFrameOrientation?
    private var pendingSince: TimeInterval = 0

    mutating func observe(x: Double, y: Double, z: Double, timestamp: TimeInterval) -> ScannerFrameOrientation? {
        guard x.isFinite, y.isFinite, z.isFinite, timestamp.isFinite,
              hypot(x, y) >= 0.45, max(abs(x), abs(y)) >= 0.55,
              abs(abs(x) - abs(y)) >= 0.15 else { pending = nil; return nil }
        let candidate: ScannerFrameOrientation = abs(x) > abs(y)
            ? (x < 0 ? .landscapeLeft : .landscapeRight)
            : (y < 0 ? .portrait : .portraitUpsideDown)
        guard candidate != orientation else { pending = nil; return orientation }
        guard pending == candidate, timestamp >= pendingSince else {
            pending = candidate; pendingSince = timestamp; return nil
        }
        guard timestamp - pendingSince >= 0.25 else { return nil }
        orientation = candidate
        pending = nil
        return candidate
    }
}

enum ScannerPageFingerprint {
    static func sample(corners: [CGPoint], luminance: (CGPoint) -> UInt8) -> [UInt8] {
        guard corners.count == 4 else { return [] }
        func blend(_ a: CGPoint, _ b: CGPoint, _ fraction: CGFloat) -> CGPoint {
            CGPoint(x: a.x + (b.x - a.x) * fraction, y: a.y + (b.y - a.y) * fraction)
        }
        var result: [UInt8] = []
        result.reserveCapacity(24 * 32)
        for row in 0..<32 {
            for column in 0..<24 {
                var total = 0
                // Average across the cell's area. A 3x3-pixel point sample jumped between
                // ink and white paper whenever Vision's corners moved by a few pixels.
                for sy in 0..<8 {
                    for sx in 0..<8 {
                        let u = (CGFloat(column) + (CGFloat(sx) + 0.5) / 8) / 24 * 0.90 + 0.05
                        let v = (CGFloat(row) + (CGFloat(sy) + 0.5) / 8) / 32 * 0.90 + 0.05
                        let top = blend(corners[0], corners[1], u)
                        let bottom = blend(corners[3], corners[2], u)
                        total += Int(luminance(blend(top, bottom, v)))
                    }
                }
                result.append(UInt8(total / 64))
            }
        }
        return result
    }

    static func distance(_ first: [UInt8], _ second: [UInt8]) -> Double {
        guard !first.isEmpty, first.count == second.count else { return 1 }
        let firstMean = first.reduce(0.0) { $0 + Double($1) } / Double(first.count)
        let secondMean = second.reduce(0.0) { $0 + Double($1) } / Double(second.count)
        return zip(first, second).reduce(0.0) {
            $0 + abs((Double($1.0) - firstMean) - (Double($1.1) - secondMean))
        } / Double(first.count) / 255
    }
}

enum ScannerVisualPageDetector {
    static func hasStructuredContent(_ samples: [UInt8], width: Int = 24, height: Int = 32) -> Bool {
        guard width >= 6, height >= 8, samples.count == width * height else { return false }
        let firstColumn = max(1, width / 10)
        let lastColumn = min(width - 2, width * 9 / 10)
        let firstRow = max(1, height / 10)
        let lastRow = min(height - 2, height * 9 / 10)
        guard firstColumn < lastColumn, firstRow < lastRow else { return false }

        var values: [Double] = []
        values.reserveCapacity((lastColumn - firstColumn + 1) * (lastRow - firstRow + 1))
        for row in firstRow...lastRow {
            for column in firstColumn...lastColumn {
                values.append(Double(samples[row * width + column]))
            }
        }
        let mean = values.reduce(0, +) / Double(values.count)
        let variance = values.reduce(0) { total, value in
            let difference = value - mean
            return total + difference * difference
        } / Double(values.count)
        let contrast = variance.squareRoot()

        var transitions = 0
        var comparisons = 0
        var darkCells = 0
        for row in firstRow...lastRow {
            for column in firstColumn...lastColumn {
                let value = Double(samples[row * width + column])
                if value < mean - 14 { darkCells += 1 }
                if column < lastColumn {
                    comparisons += 1
                    if abs(value - Double(samples[row * width + column + 1])) >= 12 {
                        transitions += 1
                    }
                }
                if row < lastRow {
                    comparisons += 1
                    if abs(value - Double(samples[(row + 1) * width + column])) >= 12 {
                        transitions += 1
                    }
                }
            }
        }
        let transitionRatio = Double(transitions) / Double(max(1, comparisons))
        let darkRatio = Double(darkCells) / Double(values.count)
        return (contrast >= 8 && transitionRatio >= 0.015 && darkRatio >= 0.005) ||
            (contrast >= 15 && transitionRatio >= 0.01)
    }
}

/// Original JPEG bytes retain their EXIF orientation. The image and corners describe the
/// complete, metadata-upright photo; OCR never rotates this source/crop coordinate system.
public struct ScanCapturePayload: @unchecked Sendable {
    let originalData: Data
    let originalImage: UIImage
    let croppedImage: UIImage
    /// Top-left origin, ordered top-left, top-right, bottom-right, bottom-left.
    let greenCorners: [PagePoint]
    let splitSpread: Bool
}

/// Normalized coordinates refer to the oriented camera image, with the origin at bottom left.
enum ScannerCropGeometry {
    /// An enclosing rectangle retains even skewed paper corners; the extra border is intentional.
    static func paddedDocumentRegion(_ corners: [CGPoint]) -> [CGPoint]? {
        guard corners.count == 4, corners.allSatisfy({ $0.x.isFinite && $0.y.isFinite &&
            (0...1).contains($0.x) && (0...1).contains($0.y) }) else { return nil }
        let xs = corners.map(\.x), ys = corners.map(\.y)
        let left = xs.min()!, right = xs.max()!, bottom = ys.min()!, top = ys.max()!
        guard right > left, top > bottom else { return nil }
        let dx = (right - left) * 0.03, dy = (top - bottom) * 0.03
        return [CGPoint(x: max(0, left - dx), y: min(1, top + dy)),
                CGPoint(x: min(1, right + dx), y: min(1, top + dy)),
                CGPoint(x: min(1, right + dx), y: max(0, bottom - dy)),
                CGPoint(x: max(0, left - dx), y: max(0, bottom - dy))]
    }

    static func photoCorners(_ corners: [CGPoint], videoAspect: CGFloat, photoAspect: CGFloat) -> [CGPoint] {
        guard corners.count == 4, videoAspect.isFinite, photoAspect.isFinite,
              videoAspect > 0, photoAspect > 0 else { return [] }
        // Both outputs use the same wide camera and no video stabilization. When the video
        // format has a different aspect, its field of view is a centered crop of the photo.
        let scaleX = min(1, videoAspect / photoAspect)
        let scaleY = min(1, photoAspect / videoAspect)
        guard corners.allSatisfy({ $0.x.isFinite && $0.y.isFinite &&
            (0...1).contains($0.x) && (0...1).contains($0.y) }) else { return [] }
        if scaleX == 1 && scaleY == 1 { return corners }
        return corners.map { CGPoint(x: 0.5 + ($0.x - 0.5) * scaleX,
                                     y: 0.5 + ($0.y - 0.5) * scaleY) }
    }

    static func singleLeaf(_ corners: [CGPoint], gutter: CGFloat,
                           aim: CGPoint = CGPoint(x: 0.5, y: 0.5)) -> [CGPoint]? {
        guard corners.count == 4, gutter > 0.2, gutter < 0.8 else { return nil }
        func blend(_ a: CGPoint, _ b: CGPoint, _ fraction: CGFloat) -> CGPoint {
            CGPoint(x: a.x + (b.x - a.x) * fraction, y: a.y + (b.y - a.y) * fraction)
        }
        let left = blend(corners[0], corners[3], 0.5)
        let right = blend(corners[1], corners[2], 0.5)
        guard right.x - left.x > 0.1 else { return nil }
        let aimedFraction = (aim.x - left.x) / (right.x - left.x)
        guard (0...1).contains(aimedFraction), abs(aimedFraction - gutter) > 0.065 else { return nil }
        // Move slightly away from the binding, excluding its shadow and the neighbouring leaf.
        let cut = min(0.97, max(0.03, gutter + (aimedFraction < gutter ? -0.015 : 0.015)))
        let top = blend(corners[0], corners[1], cut)
        let bottom = blend(corners[3], corners[2], cut)
        return aimedFraction < gutter
            ? [corners[0], top, bottom, corners[3]]
            : [top, corners[1], corners[2], bottom]
    }

    static func singlePageRegion(_ corners: [CGPoint], gutter: CGFloat?,
                                 aim: CGPoint = CGPoint(x: 0.5, y: 0.5)) -> [CGPoint]? {
        guard corners.count == 4 else { return nil }
        // Width alone cannot distinguish an open book from a landscape sheet.
        guard let gutter else { return corners }
        return singleLeaf(corners, gutter: gutter, aim: aim)
    }

    /// Finds a continuous dark binding in the 24 x 32 luminance grid. Text rows alone are
    /// insufficient: the valley must persist through most of the middle of the page.
    static func bindingFraction(_ samples: [UInt8]) -> CGFloat? {
        guard samples.count == 24 * 32 else { return nil }
        var winner: Int?
        var bestScore = 15.0
        for column in 6...17 {
            var strongRows = 0
            var score = 0.0
            for row in 4..<28 {
                let value = Double(samples[row * 24 + column])
                let shoulders = (Double(samples[row * 24 + column - 3]) +
                                 Double(samples[row * 24 + column + 3])) / 2
                let difference = shoulders - value
                if difference > 14 { strongRows += 1 }
                score += difference / 24
            }
            if strongRows >= 17, score > bestScore { winner = column; bestScore = score }
        }
        return winner.map { (CGFloat($0) + 0.5) / 24 * 0.90 + 0.05 }
    }
}

@MainActor
public final class CameraScanner: ObservableObject {
    public let session = AVCaptureSession()

    @Published public private(set) var statusText = "准备扫描"
    @Published public private(set) var permissionDenied = false
    @Published public private(set) var isRunning = false
    @Published public private(set) var isCapturing = false
    @Published public private(set) var pageOutline: [CGPoint]?
    @Published public var autoEnabled = false {
        didSet { pipeline.setAutoEnabled(autoEnabled) }
    }
    @Published public var storageBusy = false {
        didSet { pipeline.setStorageBusy(storageBusy) }
    }
    @Published public var scansSpread = true {
        didSet { pipeline.setScansSpread(scansSpread) }
    }
    var documentScanEnabled = false {
        didSet { pipeline.setDocumentScanEnabled(documentScanEnabled) }
    }
    @Published private(set) var frameOrientation = ScannerFrameOrientation.portrait
    @Published var orientationMode = ScannerOrientationMode.automatic {
        didSet { applyResolvedOrientation() }
    }

    public var onCapture: ((ScanCapturePayload) -> Void)?
    private var wantsRunning = false
    private var runToken = UUID()
    private let motionManager = CMMotionManager()
    private var gravityOrientation = ScannerGravityOrientation()
    private var lastPhysicalOrientation = ScannerFrameOrientation.portrait

    private lazy var pipeline = CameraCapturePipeline(session: session) { [weak self] event in
        if Thread.isMainThread {
            MainActor.assumeIsolated { self?.receive(event) }
        } else if case .capturing(true, _) = event {
            // Make the export lock visible before the photo request reaches the camera queue.
            DispatchQueue.main.sync {
                MainActor.assumeIsolated { self?.receive(event) }
            }
        } else {
            DispatchQueue.main.async { self?.receive(event) }
        }
    }

    public init() {}

    public func start() {
        if !wantsRunning { runToken = UUID() }
        wantsRunning = true
        startMotionUpdates()
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            permissionDenied = false
            pipeline.start(token: runToken)
        case .notDetermined:
            statusText = "正在请求相机权限"
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self, self.wantsRunning else { return }
                    if granted {
                        self.permissionDenied = false
                        self.pipeline.start(token: self.runToken)
                    } else {
                        self.permissionDenied = true
                        self.statusText = "请在系统设置中允许使用相机"
                    }
                }
            }
        case .denied, .restricted:
            permissionDenied = true
            statusText = "请在系统设置中允许使用相机"
        @unknown default:
            permissionDenied = true
            statusText = "无法使用相机"
        }
    }

    public func stop() {
        wantsRunning = false
        runToken = UUID()
        isCapturing = false
        motionManager.stopDeviceMotionUpdates()
        motionManager.stopAccelerometerUpdates()
        pipeline.stop()
    }

    public func captureManually() {
        guard !storageBusy else { return }
        pipeline.captureManually()
    }

    public func updateFrameOrientation(_ deviceOrientation: UIDeviceOrientation) {
        // Device notifications are only a fallback: rotation lock can keep them in portrait.
        guard !motionManager.isDeviceMotionActive, !motionManager.isAccelerometerActive,
              let orientation = ScannerFrameOrientation(deviceOrientation: deviceOrientation) else { return }
        lastPhysicalOrientation = orientation
        applyResolvedOrientation()
    }

    private func applyResolvedOrientation() {
        // Freeze image/outline/photo coordinates until the in-flight photo has completed.
        guard !isCapturing else { return }
        let orientation = orientationMode.resolved(automatic: lastPhysicalOrientation)
        guard orientation != frameOrientation else { return }
        pageOutline = nil
        frameOrientation = orientation
        pipeline.setFrameOrientation(orientation)
    }

    private func startMotionUpdates() {
        guard !motionManager.isDeviceMotionActive, !motionManager.isAccelerometerActive else { return }
        if motionManager.isDeviceMotionAvailable {
            motionManager.deviceMotionUpdateInterval = 0.1
            motionManager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
                guard let motion else { return }
                Task { @MainActor [weak self] in
                    self?.receiveGravity(x: motion.gravity.x, y: motion.gravity.y,
                                         z: motion.gravity.z, timestamp: motion.timestamp)
                }
            }
        } else if motionManager.isAccelerometerAvailable {
            motionManager.accelerometerUpdateInterval = 0.1
            motionManager.startAccelerometerUpdates(to: .main) { [weak self] sample, _ in
                guard let sample else { return }
                Task { @MainActor [weak self] in
                    self?.receiveGravity(x: sample.acceleration.x, y: sample.acceleration.y,
                                         z: sample.acceleration.z, timestamp: sample.timestamp)
                }
            }
        }
    }

    private func receiveGravity(x: Double, y: Double, z: Double, timestamp: TimeInterval) {
        guard wantsRunning else { return }
        if let orientation = gravityOrientation.observe(x: x, y: y, z: z, timestamp: timestamp) {
            lastPhysicalOrientation = orientation
            applyResolvedOrientation()
        }
    }

    private func receive(_ event: CameraCapturePipeline.Event) {
        switch event {
        case .status(let text):
            if statusText != text { statusText = text }
        case .outline(let corners, let orientation):
            if orientation == frameOrientation { pageOutline = corners }
        case .running(let running):
            isRunning = running
        case .capture(let payload, let token):
            if wantsRunning && token == runToken {
                onCapture?(payload)
            }
        case .capturing(let capturing, let token):
            if wantsRunning && token == runToken {
                isCapturing = capturing
                if !capturing { applyResolvedOrientation() }
            }
        case .failure(let message):
            statusText = message
        }
    }
}

private final class CameraCapturePipeline: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    enum Event {
        case status(String)
        case outline([CGPoint]?, ScannerFrameOrientation)
        case running(Bool)
        case capture(ScanCapturePayload, UUID)
        case capturing(Bool, UUID)
        case failure(String)
    }

    private enum ScannerError: LocalizedError {
        case noBackCamera
        case configurationFailed
        case sessionStopped
        case emptyPhoto

        var errorDescription: String? {
            switch self {
            case .noBackCamera: return "未找到后置摄像头"
            case .configurationFailed: return "无法配置相机"
            case .sessionStopped: return "相机尚未启动"
            case .emptyPhoto: return "没有收到扫描图像"
            }
        }
    }

    private let session: AVCaptureSession
    private let emit: (Event) -> Void
    private let sessionQueue = DispatchQueue(label: "PageFlow.camera.session", qos: .userInitiated)
    private let analysisQueue = DispatchQueue(label: "PageFlow.camera.analysis", qos: .userInitiated)
    private let processingQueue = DispatchQueue(label: "PageFlow.camera.processing", qos: .userInitiated)
    private let videoOutput = AVCaptureVideoDataOutput()
    private let photoOutput = AVCapturePhotoOutput()
    private let ciContext = CIContext()

    // Mutated only on sessionQueue.
    private var configured = false
    private var activePhotoDelegates: [UUID: PhotoCaptureDelegate] = [:]
    private var cameraDevice: AVCaptureDevice?
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var rotationObservation: NSKeyValueObservation?
    private var captureRotationAngle: CGFloat = 90
    private var analysisCaptureRotationAngle: CGFloat = 90

    // Mutated only on analysisQueue.
    private var gate = AutoCaptureGate()
    private var autoEnabled = false
    private var storageBusy = false
    private var scansSpread = true
    private var documentScanEnabled = false
    private var frameOrientation = ScannerFrameOrientation.portrait
    private var pendingFrameOrientation: ScannerFrameOrientation?
    private var activeToken: UUID?
    private var lastAnalyzedTime = -Double.infinity
    private var lastTextCheckTime = -Double.infinity
    private var lastLiveTextCheckTime = -Double.infinity
    private var lastLiveOpening: String?
    private var textFallbackUntil = -Double.infinity
    private var missingRectangleFrames = 0
    private var lastOutcome: AutoCaptureGate.Outcome?
    private var lastWaitingReason: AutoCaptureGate.WaitingReason?
    private var lastDetectionHint: String?
    private var captureRegion: ScannerCaptureRegion?
    private var lockedCaptureRegion: ScannerCaptureRegion?
    private var lastDetectedFrame: AutoCaptureGate.Observation?
    private var detectionHint = "将书页放入取景框"

    init(session: AVCaptureSession, emit: @escaping (Event) -> Void) {
        self.session = session
        self.emit = emit
        super.init()
    }

    func start(token: UUID) {
        analysisQueue.async { [self] in
            if activeToken != token {
                activeToken = token
                gate.reset()
                captureRegion = nil
                lastDetectedFrame = nil
                lockedCaptureRegion = nil
                applyPendingFrameOrientation()
                lastAnalyzedTime = -.infinity
                lastTextCheckTime = -.infinity
                lastLiveTextCheckTime = -.infinity
                lastLiveOpening = nil
                textFallbackUntil = -.infinity
                missingRectangleFrames = 0
                lastOutcome = nil
            }
        }
        sessionQueue.async { [self] in
            do {
                if !configured { try configureSession() }
                if !session.isRunning { session.startRunning() }
                emit(.running(session.isRunning))
                if session.isRunning {
                    analysisQueue.async { [self] in
                        emit(.status(storageBusy ? "正在保存扫描页" :
                            (autoEnabled ? "将书页放入取景框" : "扫描已暂停")))
                    }
                }
            } catch {
                emit(.failure(error.localizedDescription))
                emit(.running(false))
            }
        }
    }

    func stop() {
        analysisQueue.async { [self] in
            activeToken = nil
            gate.reset()
            captureRegion = nil
            lastDetectedFrame = nil
            lockedCaptureRegion = nil
            applyPendingFrameOrientation()
            lastAnalyzedTime = -.infinity
            lastTextCheckTime = -.infinity
            lastLiveTextCheckTime = -.infinity
            lastLiveOpening = nil
            textFallbackUntil = -.infinity
            missingRectangleFrames = 0
            lastOutcome = nil
            emit(.outline(nil, frameOrientation))
        }
        sessionQueue.async { [self] in
            if session.isRunning { session.stopRunning() }
            emit(.running(false))
        }
    }

    func setAutoEnabled(_ enabled: Bool) {
        analysisQueue.async { [self] in
            autoEnabled = enabled
            if !enabled {
                gate.pause()
                captureRegion = nil
                lastDetectedFrame = nil
                lastLiveOpening = nil
                lastOutcome = nil
                emit(.outline(nil, frameOrientation))
            }
            emit(.status(storageBusy ? "正在保存扫描页" :
                (enabled ? "将书页放入取景框" : "扫描已暂停")))
        }
    }

    func setStorageBusy(_ busy: Bool) {
        analysisQueue.async { [self] in
            storageBusy = busy
            if !busy { lastOutcome = nil }
            emit(.status(busy ? "正在保存扫描页" :
                (autoEnabled ? "将书页放入取景框" : "自动扫描已暂停")))
        }
    }

    func setDocumentScanEnabled(_ enabled: Bool) {
        analysisQueue.async { [self] in
            documentScanEnabled = enabled
            gate.reset()
            captureRegion = nil
            lastDetectedFrame = nil
            emit(.outline(nil, frameOrientation))
        }
    }

    func setScansSpread(_ enabled: Bool) {
        analysisQueue.async { [self] in
            scansSpread = enabled
            gate.reset()
            captureRegion = nil
            lastDetectedFrame = nil
            lastTextCheckTime = -.infinity
            lastLiveTextCheckTime = -.infinity
            lastLiveOpening = nil
            textFallbackUntil = -.infinity
            missingRectangleFrames = 0
            lastOutcome = nil
            emit(.outline(nil, frameOrientation))
        }
    }

    func setFrameOrientation(_ orientation: ScannerFrameOrientation) {
        analysisQueue.async { [self] in
            pendingFrameOrientation = orientation
            // A direction update can have been queued just before the main actor learned
            // that this queue started a photo. Keep the locked outline in its old axes.
            if lockedCaptureRegion == nil { applyPendingFrameOrientation() }
        }
    }

    private func applyPendingFrameOrientation() {
        guard let orientation = pendingFrameOrientation else { return }
        pendingFrameOrientation = nil
        guard frameOrientation != orientation else { return }
        frameOrientation = orientation
        // Preserve duplicate/cooldown history, requiring a fresh stable view after rotation.
        gate.pause()
        captureRegion = nil
        lastDetectedFrame = nil
        lastTextCheckTime = -.infinity
        lastLiveTextCheckTime = -.infinity
        lastLiveOpening = nil
        textFallbackUntil = -.infinity
        missingRectangleFrames = 0
        lastOutcome = nil
        emit(.outline(nil, frameOrientation))
    }

    func captureManually() {
        analysisQueue.async { [self] in
            guard !storageBusy else { return }
            guard let token = activeToken else { return }
            guard let region = captureRegion,
                  ProcessInfo.processInfo.systemUptime - region.timestamp < 0.6 else {
                emit(.status(scansSpread ? "请先让绿框完整框住书页" : "请将取景中心对准书脊一侧的单页"))
                return
            }
            guard gate.beginManualCapture(at: ProcessInfo.processInfo.systemUptime) else {
                emit(.status("请稍候，每次扫描后至少间隔 1.5 秒"))
                return
            }
            emit(.status("正在扫描"))
            requestPhoto(scansSpread: scansSpread, token: token, region: region,
                         orientation: frameOrientation, captureAngle: analysisCaptureRotationAngle)
        }
    }

    private func configureSession() throws {
        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
        else { throw ScannerError.noBackCamera }

        session.beginConfiguration()
        defer {
            if !configured {
                session.outputs.forEach { session.removeOutput($0) }
                session.inputs.forEach { session.removeInput($0) }
            }
            session.commitConfiguration()
        }
        session.sessionPreset = .photo

        let input = try AVCaptureDeviceInput(device: camera)
        guard session.canAddInput(input) else { throw ScannerError.configurationFailed }
        session.addInput(input)
        cameraDevice = camera
        let coordinator = AVCaptureDevice.RotationCoordinator(device: camera, previewLayer: nil)
        rotationCoordinator = coordinator
        captureRotationAngle = coordinator.videoRotationAngleForHorizonLevelCapture
        analysisQueue.async { [weak self] in
            self?.analysisCaptureRotationAngle = coordinator.videoRotationAngleForHorizonLevelCapture
        }
        rotationObservation?.invalidate()
        rotationObservation = coordinator.observe(\.videoRotationAngleForHorizonLevelCapture, options: [.new]) {
            [weak self] _, change in
            guard let angle = change.newValue else { return }
            self?.analysisQueue.async { [weak self] in
                self?.analysisCaptureRotationAngle = angle
            }
            self?.sessionQueue.async { [weak self] in
                self?.captureRotationAngle = angle
            }
        }
        guard session.canAddOutput(videoOutput) else { throw ScannerError.configurationFailed }
        session.addOutput(videoOutput)
        guard session.canAddOutput(photoOutput) else { throw ScannerError.configurationFailed }
        session.addOutput(photoOutput)
        if let connection = videoOutput.connection(with: .video),
           connection.isVideoRotationAngleSupported(0) {
            connection.videoRotationAngle = 0
        }
        if let connection = photoOutput.connection(with: .video),
           connection.isVideoRotationAngleSupported(captureRotationAngle) {
            connection.videoRotationAngle = captureRotationAngle
        }

        videoOutput.alwaysDiscardsLateVideoFrames = true
        let fullRange = kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        let videoRange = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        if videoOutput.availableVideoPixelFormatTypes.contains(where: { $0 == fullRange }) {
            videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: fullRange]
        } else if videoOutput.availableVideoPixelFormatTypes.contains(where: { $0 == videoRange }) {
            videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: videoRange]
        }
        videoOutput.setSampleBufferDelegate(self, queue: analysisQueue)

        let photoSizes = camera.activeFormat.supportedMaxPhotoDimensions
        func pixelCount(_ size: CMVideoDimensions) -> Int64 {
            Int64(size.width) * Int64(size.height)
        }
        let practicalSizes = photoSizes.filter { pixelCount($0) <= 25_000_000 }
        if let selected = (practicalSizes.isEmpty ? photoSizes : practicalSizes)
            .max(by: { pixelCount($0) < pixelCount($1) }) {
            photoOutput.maxPhotoDimensions = selected
        }
        photoOutput.maxPhotoQualityPrioritization = .balanced
        for output in [videoOutput as AVCaptureOutput, photoOutput as AVCaptureOutput] {
            if let connection = output.connection(with: .video), connection.isVideoStabilizationSupported {
                connection.preferredVideoStabilizationMode = .off
            }
        }

        try camera.lockForConfiguration()
        if camera.isFocusModeSupported(.continuousAutoFocus) {
            camera.focusMode = .continuousAutoFocus
        }
        if camera.isExposureModeSupported(.continuousAutoExposure) {
            camera.exposureMode = .continuousAutoExposure
        }
        camera.isSubjectAreaChangeMonitoringEnabled = true
        camera.unlockForConfiguration()
        configured = true
    }

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let token = activeToken else { return }
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        // Photo callbacks and video observations must share the same monotonic time base.
        let timestamp = ProcessInfo.processInfo.systemUptime
        guard timestamp.isFinite else { return }
        if timestamp < lastAnalyzedTime {
            gate.reset()
            captureRegion = nil
            lastDetectedFrame = nil
            lastAnalyzedTime = -.infinity
        }
        guard timestamp - lastAnalyzedTime >= (autoEnabled ? 0.10 : 0.25) else { return }
        lastAnalyzedTime = timestamp
        let orientation = frameOrientation

        let request = VNDetectRectanglesRequest()
        request.maximumObservations = 8
        request.minimumConfidence = 0.65
        request.minimumSize = scansSpread ? 0.16 : 0.20
        request.minimumAspectRatio = 0.25
        request.quadratureTolerance = 30

        var frame: AutoCaptureGate.Observation?
        var detectedBoundary = false
        detectionHint = scansSpread ? "未找到完整书页边界，请调整书本位置" : "未找到单页边界，请将取景中心对准目标纸页"
        let orientedAspect = orientation.orientedAspect(rawWidth: CVPixelBufferGetWidth(pixelBuffer),
                                                        rawHeight: CVPixelBufferGetHeight(pixelBuffer))
        do {
            let handler = VNImageRequestHandler(
                cvPixelBuffer: pixelBuffer,
                orientation: orientation.visionOrientation,
                options: [:]
            )
            try handler.perform([request])
            if let selection = selectPage(request.results ?? [], scansSpread: scansSpread,
                                          imageAspect: orientedAspect, pixelBuffer: pixelBuffer,
                                          orientation: orientation) {
                let corners = selection.corners
                if let fingerprint = pageFingerprint(pixelBuffer: pixelBuffer, corners: corners,
                                                     orientation: orientation) {
                    frame = .init(timestamp: timestamp, corners: corners, fingerprint: fingerprint)
                    detectedBoundary = selection.shouldCrop
                }
            }
            missingRectangleFrames = frame == nil ? missingRectangleFrames + 1 : 0
            if frame == nil && scansSpread && !documentScanEnabled {
                if missingRectangleFrames >= 2 && timestamp - lastTextCheckTime >= 0.9 {
                    lastTextCheckTime = timestamp
                    // Geometry is enough here; the fast OCR recognizer may not support
                    // Chinese and used to reject a clearly visible page indefinitely.
                    let textRequest = VNDetectTextRectanglesRequest()
                    textRequest.reportCharacterBoxes = false
                    try handler.perform([textRequest])
                    let boxes = (textRequest.results ?? []).map(\.boundingBox).filter {
                        $0.width >= 0.06 && $0.height >= 0.008
                    }
                    let bounds = boxes.reduce(CGRect.null) { $0.union($1) }
                    textFallbackUntil = boxes.count >= 5 &&
                        bounds.width >= 0.25 && bounds.height >= 0.24
                        ? timestamp + 1.3 : -.infinity
                }
                if timestamp < textFallbackUntil {
                    let fullFrame = [
                        CGPoint(x: 0.04, y: 0.96), CGPoint(x: 0.96, y: 0.96),
                        CGPoint(x: 0.96, y: 0.04), CGPoint(x: 0.04, y: 0.04)
                    ]
                    if let fingerprint = pageFingerprint(pixelBuffer: pixelBuffer, corners: fullFrame,
                                                         orientation: orientation) {
                        frame = .init(timestamp: timestamp, corners: fullFrame,
                                      fingerprint: fingerprint)
                    }
                }
            }
        } catch {
            // A failed frame can be retried on the next analysis interval.
        }

        // Brief rectangle dropouts must not continually restart a stable page's timer.
        // Reuse at most 220 ms, and only after checking current image content at that region.
        if !detectedBoundary, let previous = lastDetectedFrame,
           timestamp - previous.timestamp <= 0.22,
           let fingerprint = pageFingerprint(pixelBuffer: pixelBuffer, corners: previous.corners,
                                             orientation: orientation),
           ScannerPageFingerprint.distance(fingerprint, previous.fingerprint) < 0.035 {
            frame = .init(timestamp: timestamp, corners: previous.corners, fingerprint: fingerprint)
        }
        if detectedBoundary { lastDetectedFrame = frame }
        frame?.cameraIsFocusing = cameraDevice?.isAdjustingFocus ?? false

        if frame != nil && !documentScanEnabled && timestamp - lastLiveTextCheckTime >= 0.35 {
            lastLiveTextCheckTime = timestamp
            lastLiveOpening = liveTextOpening(pixelBuffer: pixelBuffer, orientation: orientation)
        }
        frame?.textOpening = lastLiveOpening

        captureRegion = frame.map { ScannerCaptureRegion(corners: $0.corners, videoAspect: orientedAspect, timestamp: timestamp) }
        emit(.outline(lockedCaptureRegion?.corners ?? frame?.corners, orientation))
        let outcome = gate.observe(frame, autoEnabled: autoEnabled && !storageBusy)
        if outcome != lastOutcome || gate.waitingReason != lastWaitingReason || detectionHint != lastDetectionHint {
            lastOutcome = outcome
            lastWaitingReason = gate.waitingReason
            lastDetectionHint = detectionHint
            let message: String
            if storageBusy {
                message = "正在保存扫描页"
            } else {
                switch gate.waitingReason {
                case .noPage: message = detectionHint
                case .pageTooSmall: message = "书页在画面中偏小，请靠近一些"
                case .cornersMoving: message = "纸页边缘仍在移动，请短暂保持稳定"
                case .contentsMoving: message = "纸页内容仍在变化，请等翻页结束"
                case .focusing: message = "对焦时画面仍在变化，请保持距离；持续等待可点补扫"
                case .stabilizing: message = "已找到书页，正在确认稳定"
                case .unchangedPage: message = autoEnabled ? "与上一页相同，请翻页；重复扫描可点补扫" : "扫描已暂停"
                case .disabled: message = "扫描已暂停，点击开始扫描"
                case .capturing: message = "正在扫描"
                case .coolingDown: message = "已扫描，1.5 秒间隔中，继续翻页"
                }
            }
            emit(.status(message))
        }
        if outcome == .captureNow, let region = captureRegion {
            requestPhoto(scansSpread: scansSpread, token: token, region: region, orientation: orientation,
                         captureAngle: analysisCaptureRotationAngle)
        }
    }

    private func requestPhoto(
        scansSpread: Bool,
        token: UUID,
        region: ScannerCaptureRegion,
        orientation: ScannerFrameOrientation,
        captureAngle: CGFloat
    ) {
        lockedCaptureRegion = region
        emit(.outline(region.corners, orientation))
        emit(.capturing(true, token))
        sessionQueue.async { [self] in
            let requestID = UUID()
            guard session.isRunning else {
                finishPhoto(data: nil, error: ScannerError.sessionStopped,
                            scansSpread: scansSpread, token: token, requestID: requestID,
                            region: region)
                return
            }
            if let connection = photoOutput.connection(with: .video),
               connection.isVideoRotationAngleSupported(captureAngle) {
                connection.videoRotationAngle = captureAngle
            }
            let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
            settings.photoQualityPrioritization = .balanced
            settings.maxPhotoDimensions = photoOutput.maxPhotoDimensions
            let photoDelegate = PhotoCaptureDelegate { [weak self] data, error in
                self?.finishPhoto(data: data, error: error,
                                  scansSpread: scansSpread, token: token, requestID: requestID,
                                  region: region)
            }
            activePhotoDelegates[requestID] = photoDelegate
            photoOutput.capturePhoto(with: settings, delegate: photoDelegate)
        }
    }

    private func finishPhoto(
        data: Data?, error: Error?, scansSpread: Bool, token: UUID, requestID: UUID,
        region: ScannerCaptureRegion
    ) {
        sessionQueue.async { [self] in activePhotoDelegates.removeValue(forKey: requestID) }
        processingQueue.async { [self] in
            let result = data.flatMap {
                correctedPage(from: $0, scansSpread: scansSpread,
                              region: region)
            }
            analysisQueue.async { [self] in
                guard activeToken == token else { return }
                lockedCaptureRegion = nil
                gate.finishCapture(success: result != nil && error == nil,
                                   at: ProcessInfo.processInfo.systemUptime)
                applyPendingFrameOrientation()
                if let result, error == nil {
                    emit(.capture(result, token))
                    emit(.capturing(false, token))
                    emit(.status(storageBusy ? "正在保存扫描页" : "已扫描，翻页继续"))
                } else {
                    emit(.capturing(false, token))
                    if storageBusy {
                        emit(.status("正在保存扫描页"))
                    } else {
                        emit(.failure(error?.localizedDescription ?? ScannerError.emptyPhoto.localizedDescription))
                    }
                }
            }
        }
    }

    private func correctedPage(
        from data: Data, scansSpread: Bool, region: ScannerCaptureRegion
    ) -> ScanCapturePayload? {
        guard let source = CIImage(data: data, options: [.applyOrientationProperty: true]) else { return nil }
        let extent = source.extent
        let corners = ScannerCropGeometry.photoCorners(region.corners, videoAspect: region.videoAspect,
                                                        photoAspect: extent.width / extent.height)
        guard corners.count == 4 else { return nil }
        func point(_ value: CGPoint) -> CIVector {
            CIVector(x: extent.minX + value.x * extent.width, y: extent.minY + value.y * extent.height)
        }
        let filter = CIFilter(name: "CIPerspectiveCorrection", parameters: [
            kCIInputImageKey: source,
            "inputTopLeft": point(corners[0]), "inputTopRight": point(corners[1]),
            "inputBottomRight": point(corners[2]), "inputBottomLeft": point(corners[3])
        ])
        guard let output = filter?.outputImage, output.extent.width > 100, output.extent.height > 100,
              let bitmap = ciContext.createCGImage(output, from: output.extent) else { return nil }
        return ScanCapturePayload(
            // Retain original bytes without rendering another full-resolution bitmap.
            // The lazy CI image exposes the metadata-upright extent if a caller needs it.
            originalData: data, originalImage: UIImage(ciImage: source, scale: 1, orientation: .up),
            croppedImage: UIImage(cgImage: bitmap),
            greenCorners: corners.map { PagePoint(x: Double($0.x), y: Double(1 - $0.y)) },
            splitSpread: scansSpread
        )
    }

    private func selectPage(
        _ rectangles: [VNRectangleObservation],
        scansSpread: Bool,
        imageAspect: CGFloat,
        pixelBuffer: CVPixelBuffer,
        orientation: ScannerFrameOrientation
    ) -> (corners: [CGPoint], shouldCrop: Bool, confirmedSpread: Bool)? {
        func corners(_ rectangle: VNRectangleObservation) -> [CGPoint] {
            [rectangle.topLeft, rectangle.topRight,
             rectangle.bottomRight, rectangle.bottomLeft]
        }
        if documentScanEnabled {
            // File scanning accepts either paper orientation and never substitutes a fixed frame.
            let candidates = rectangles.filter {
                $0.boundingBox.contains(CGPoint(x: 0.5, y: 0.5)) &&
                $0.boundingBox.width * $0.boundingBox.height >= 0.12
            }
            guard let paper = candidates.max(by: {
                $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height
            }), let padded = ScannerCropGeometry.paddedDocumentRegion(corners(paper)) else {
                detectionHint = "未找到纸张边缘，请让整张纸和四个角进入画面"
                return nil
            }
            return (padded, true, false)
        }
        let fullFrame = [
            CGPoint(x: 0.04, y: 0.96), CGPoint(x: 0.96, y: 0.96),
            CGPoint(x: 0.96, y: 0.04), CGPoint(x: 0.04, y: 0.04)
        ]
        func visualFallback() -> ([CGPoint], Bool, Bool)? {
            guard let fingerprint = pageFingerprint(pixelBuffer: pixelBuffer,
                                                     corners: fullFrame,
                                                     orientation: orientation),
                  ScannerVisualPageDetector.hasStructuredContent(fingerprint) else {
                return nil
            }
            return (fullFrame, false, false)
        }
        guard !rectangles.isEmpty else {
            detectionHint = "未找到书页边界，正在寻找图案或符号页面"
            return visualFallback()
        }
        guard scansSpread else {
            let center = CGPoint(x: 0.5, y: 0.5)
            let leaves = rectangles.filter {
                let box = $0.boundingBox
                return box.insetBy(dx: box.width * 0.065, dy: box.height * 0.04).contains(center)
                    && box.width * imageAspect / box.height <= 1.15
                    && box.width * box.height >= 0.12
            }
            if let leaf = leaves.max(by: {
                $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height
            }) { return (corners(leaf), true, false) }
            if let book = rectangles.filter({ $0.boundingBox.contains(center) }).max(by: {
                $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height
            }) {
                let values = pageFingerprint(pixelBuffer: pixelBuffer, corners: corners(book), orientation: orientation)
                let gutter = values.flatMap { ScannerCropGeometry.bindingFraction($0) }
                if let region = ScannerCropGeometry.singlePageRegion(corners(book), gutter: gutter) {
                    return (region, true, false)
                }
                detectionHint = "书脊位于取景中心，请将中心移向要扫描的一页"
                return visualFallback()
            }
            detectionHint = "已找到纸页，请将目标页移到取景中心"
            return visualFallback()
        }

        var bestPair: (corners: [CGPoint], score: CGFloat)?
        for i in rectangles.indices {
            for j in rectangles.indices where j > i {
                let pair = [rectangles[i], rectangles[j]].sorted {
                    $0.boundingBox.midX < $1.boundingBox.midX
                }
                let left = pair[0]
                let right = pair[1]
                let a = left.boundingBox
                let b = right.boundingBox
                let overlapY = max(0, min(a.maxY, b.maxY) - max(a.minY, b.minY))
                let overlapX = max(0, min(a.maxX, b.maxX) - max(a.minX, b.minX))
                let gap = b.minX - a.maxX
                guard overlapY >= min(a.height, b.height) * 0.55,
                      overlapX <= min(a.width, b.width) * 0.25,
                      gap <= 0.16,
                      min(a.width, b.width) >= max(a.width, b.width) * 0.45 else { continue }
                let combined = [left.topLeft, right.topRight,
                                right.bottomRight, left.bottomLeft]
                let score = (b.maxX - a.minX) * overlapY
                if score > (bestPair?.score ?? 0) {
                    bestPair = (combined, score)
                }
            }
        }
        if let bestPair { return (bestPair.corners, true, true) }

        if let wholeSpread = rectangles.first(where: {
            $0.boundingBox.width * imageAspect > $0.boundingBox.height * 1.27
        }) {
            return (corners(wholeSpread), true, true)
        }

        return (fullFrame, false, false)
    }

    private func pageFingerprint(
        pixelBuffer: CVPixelBuffer,
        corners: [CGPoint],
        orientation: ScannerFrameOrientation
    ) -> [UInt8]? {
        guard CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly) == kCVReturnSuccess else {
            return nil
        }
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        let planar = CVPixelBufferGetPlaneCount(pixelBuffer) > 0
        let width = planar ? CVPixelBufferGetWidthOfPlane(pixelBuffer, 0) : CVPixelBufferGetWidth(pixelBuffer)
        let height = planar ? CVPixelBufferGetHeightOfPlane(pixelBuffer, 0) : CVPixelBufferGetHeight(pixelBuffer)
        let stride = planar ? CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0) : CVPixelBufferGetBytesPerRow(pixelBuffer)
        guard width >= 3, height >= 3,
              let address = planar
                ? CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0)
                : CVPixelBufferGetBaseAddress(pixelBuffer) else { return nil }
        let bytes = address.assumingMemoryBound(to: UInt8.self)

        func luminance(x: Int, y: Int) -> Int {
            let offset = y * stride + (planar ? x : x * 4)
            if planar { return Int(bytes[offset]) }
            return (29 * Int(bytes[offset]) + 150 * Int(bytes[offset + 1])
                + 77 * Int(bytes[offset + 2])) >> 8
        }
        return ScannerPageFingerprint.sample(corners: corners) { point in
            let devicePoint = orientation.captureDevicePoint(fromVisionPoint: point)
            let x = min(max(Int((devicePoint.x * CGFloat(width - 1)).rounded()), 1), width - 2)
            let y = min(max(Int((devicePoint.y * CGFloat(height - 1)).rounded()), 1), height - 2)
            var total = 0
            for dy in -1...1 {
                for dx in -1...1 { total += luminance(x: x + dx, y: y + dy) }
            }
            return UInt8(total / 9)
        }
    }

    private func liveTextOpening(pixelBuffer: CVPixelBuffer,
                                 orientation: ScannerFrameOrientation) -> String? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        request.usesLanguageCorrection = false
        request.minimumTextHeight = 0.014
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer,
                                            orientation: orientation.visionOrientation,
                                            options: [:])
        guard (try? handler.perform([request])) != nil else { return nil }
        let observations = (request.results ?? []).sorted {
            if abs($0.boundingBox.maxY - $1.boundingBox.maxY) > 0.025 {
                return $0.boundingBox.maxY > $1.boundingBox.maxY
            }
            return $0.boundingBox.minX < $1.boundingBox.minX
        }
        let text = observations.prefix(12).compactMap { $0.topCandidates(1).first?.string }.joined()
        return text.isEmpty ? nil : text
    }
}

private final class PhotoCaptureDelegate: NSObject, AVCapturePhotoCaptureDelegate {
    private let completion: (Data?, Error?) -> Void
    private var photoData: Data?
    private var processingError: Error?

    init(completion: @escaping (Data?, Error?) -> Void) {
        self.completion = completion
    }

    func photoOutput(_ output: AVCapturePhotoOutput,
                     didFinishProcessingPhoto photo: AVCapturePhoto,
                     error: Error?) {
        photoData = photo.fileDataRepresentation()
        processingError = error
    }

    func photoOutput(_ output: AVCapturePhotoOutput,
                     didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
                     error: Error?) {
        completion(photoData, error ?? processingError)
    }
}
