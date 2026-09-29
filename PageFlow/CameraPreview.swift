import AVFoundation
import SwiftUI

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    let outline: [CGPoint]?

    func makeUIView(context: Context) -> CameraPreviewView {
        let view = CameraPreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: CameraPreviewView, context: Context) {
        uiView.updateOutline(outline)
    }
}

final class CameraPreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    var previewLayer: AVCaptureVideoPreviewLayer {
        layer as! AVCaptureVideoPreviewLayer
    }

    private let outlineLayer = CAShapeLayer()
    private var outline: [CGPoint]?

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

    func updateOutline(_ points: [CGPoint]?) {
        configureOrientation()
        outline = points
        drawOutline()
    }

    private func configureOrientation() {
        guard let connection = previewLayer.connection,
              connection.isVideoRotationAngleSupported(90) else { return }
        connection.videoRotationAngle = 90
    }

    private func drawOutline() {
        guard let outline, outline.count == 4 else {
            outlineLayer.path = nil
            return
        }

        // Vision analyzes a .right-rotated frame; capture-device points use the raw image.
        let vertices = outline.map {
            previewLayer.layerPointConverted(fromCaptureDevicePoint: CGPoint(x: 1 - $0.y, y: 1 - $0.x))
        }
        let path = UIBezierPath()
        path.move(to: vertices[0])
        vertices.dropFirst().forEach { path.addLine(to: $0) }
        path.close()
        outlineLayer.path = path.cgPath
    }
}
