import AVFoundation
import SwiftUI

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    let outline: [CGPoint]?
    let orientation: ScannerFrameOrientation

    func makeUIView(context: Context) -> CameraPreviewView {
        let view = CameraPreviewView()
        view.updateSession(session)
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: CameraPreviewView, context: Context) {
        uiView.updateSession(session)
        uiView.updateOutline(outline, orientation: orientation)
    }
}

final class CameraPreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    var previewLayer: AVCaptureVideoPreviewLayer {
        layer as! AVCaptureVideoPreviewLayer
    }

    private let outlineLayer = CAShapeLayer()
    private var outline: [CGPoint]?
    private var frameOrientation = ScannerFrameOrientation.portrait
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var rotationObservation: NSKeyValueObservation?
    private weak var coordinatedDevice: AVCaptureDevice?

    override init(frame: CGRect) {
        super.init(frame: frame)
        outlineLayer.fillColor = UIColor.systemGreen.withAlphaComponent(0.08).cgColor
        outlineLayer.strokeColor = UIColor(red: 0.43, green: 0.90, blue: 0.68, alpha: 1).cgColor
        outlineLayer.lineWidth = 2.5
        outlineLayer.lineJoin = .round
        previewLayer.addSublayer(outlineLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        configureRotationCoordinator(force: true)
    }

    func updateSession(_ session: AVCaptureSession) {
        if previewLayer.session !== session {
            previewLayer.session = session
            configureRotationCoordinator(force: true)
        } else {
            configureRotationCoordinator()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        configureRotationCoordinator()
        outlineLayer.frame = bounds
        drawOutline()
    }

    func updateOutline(_ points: [CGPoint]?, orientation: ScannerFrameOrientation) {
        frameOrientation = orientation
        outline = points
        configureRotationCoordinator()
        drawOutline()
    }

    private func configureRotationCoordinator(force: Bool = false) {
        guard window != nil else { return }
        guard let device = previewLayer.session?.inputs
            .compactMap({ ($0 as? AVCaptureDeviceInput)?.device }).first else {
            applyPreviewRotation(nil)
            return
        }
        if !force, rotationCoordinator != nil, coordinatedDevice === device {
            applyPreviewRotation(rotationCoordinator?.videoRotationAngleForHorizonLevelPreview)
            return
        }
        rotationObservation?.invalidate()
        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: previewLayer)
        rotationCoordinator = coordinator
        coordinatedDevice = device
        applyPreviewRotation(coordinator.videoRotationAngleForHorizonLevelPreview)
        rotationObservation = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.new]) {
            [weak self] _, change in
            self?.applyPreviewRotation(change.newValue)
        }
    }

    private func applyPreviewRotation(_ angle: CGFloat?) {
        let angle = angle ?? frameOrientation.photoRotationAngle
        guard let connection = previewLayer.connection,
              connection.isVideoRotationAngleSupported(angle) else { return }
        connection.videoRotationAngle = angle
    }

    private func drawOutline() {
        guard let outline, outline.count == 4,
              outline.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else {
            outlineLayer.path = nil
            return
        }

        let vertices = outline.map {
            previewLayer.layerPointConverted(
                fromCaptureDevicePoint: frameOrientation.captureDevicePoint(fromVisionPoint: $0)
            )
        }
        let path = UIBezierPath()
        path.move(to: vertices[0])
        vertices.dropFirst().forEach { path.addLine(to: $0) }
        path.close()
        outlineLayer.path = path.cgPath
    }
}
