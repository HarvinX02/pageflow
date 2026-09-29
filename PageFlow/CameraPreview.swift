import AVFoundation
import SwiftUI

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    let outline: [CGPoint]?
    let orientation: ScannerFrameOrientation

    func makeUIView(context: Context) -> CameraPreviewView {
        let view = CameraPreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: CameraPreviewView, context: Context) {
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

    override func layoutSubviews() {
        super.layoutSubviews()
        configureOrientation()
        outlineLayer.frame = bounds
        drawOutline()
    }

    func updateOutline(_ points: [CGPoint]?, orientation: ScannerFrameOrientation) {
        configureOrientation()
        frameOrientation = orientation
        outline = points
        drawOutline()
    }

    private func configureOrientation() {
        guard let connection = previewLayer.connection,
              connection.isVideoRotationAngleSupported(interfaceRotationAngle) else { return }
        connection.videoRotationAngle = interfaceRotationAngle
    }

    private var interfaceRotationAngle: CGFloat {
        guard let interfaceOrientation = window?.windowScene?.interfaceOrientation else { return 90 }
        switch interfaceOrientation {
        case .portrait: return 90
        case .portraitUpsideDown: return 270
        case .landscapeLeft: return 180
        case .landscapeRight: return 0
        default: return 90
        }
    }

    private func drawOutline() {
        guard let outline, outline.count == 4 else {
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
