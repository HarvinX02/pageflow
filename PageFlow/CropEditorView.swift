import SwiftUI

/// Coordinates use the upright source image, with (0, 0) at its top-left corner.
enum CropGeometry {
    static let fullImage = [PagePoint(x: 0, y: 0), PagePoint(x: 1, y: 0),
                            PagePoint(x: 1, y: 1), PagePoint(x: 0, y: 1)]

    static func isValid(_ points: [PagePoint]) -> Bool {
        // Opening an already valid stored crop must not silently reset it to the full image.
        ImageEditProcessing.validCorners(points)
    }

    static func imageRect(imageSize: CGSize, canvasSize: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return .zero }
        let available = CGSize(width: max(1, canvasSize.width - 52), height: max(1, canvasSize.height - 52))
        let scale = min(available.width / imageSize.width, available.height / imageSize.height)
        let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(x: (canvasSize.width - size.width) / 2, y: (canvasSize.height - size.height) / 2,
                      width: size.width, height: size.height)
    }

    static func normalized(_ position: CGPoint, in rect: CGRect) -> PagePoint {
        PagePoint(x: min(1, max(0, Double((position.x - rect.minX) / max(1, rect.width)))),
                  y: min(1, max(0, Double((position.y - rect.minY) / max(1, rect.height)))))
    }

    static func metadataUpright(_ image: UIImage) -> UIImage {
        guard image.imageOrientation != .up else { return image }
        let bitmapSize = CGSize(width: image.cgImage?.width ?? Int(image.size.width * image.scale),
                                height: image.cgImage?.height ?? Int(image.size.height * image.scale))
        let swapsAxes: Bool
        switch image.imageOrientation {
        case .left, .leftMirrored, .right, .rightMirrored: swapsAxes = true
        default: swapsAxes = false
        }
        let size = swapsAxes ? CGSize(width: bitmapSize.height, height: bitmapSize.width) : bitmapSize
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

struct CropEditorView: View {
    @Environment(\.dismiss) private var dismiss
    let image: UIImage
    let save: ([PagePoint], @escaping (Result<Void, Error>) -> Void) -> Void
    @State private var corners = CropGeometry.fullImage
    @State private var saving = false
    @State private var errorMessage: String?

    init(image: UIImage, initialCorners: [PagePoint]? = nil,
         save: @escaping ([PagePoint], @escaping (Result<Void, Error>) -> Void) -> Void) {
        self.image = CropGeometry.metadataUpright(image)
        self.save = save
        _corners = State(initialValue: initialCorners.flatMap { CropGeometry.isValid($0) ? $0 : nil }
            ?? CropGeometry.fullImage)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Text(saving ? "正在裁剪并保存…" : "拖动四个角，使边框贴合纸张。")
                    .font(.subheadline)
                    .frame(maxWidth: .infinity)
                    .padding(14)
                cropCanvas
                if !CropGeometry.isValid(corners) {
                    Text("请让四角按顺序围成完整区域，避免交叉或裁剪范围过小。")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .padding(12)
                }
            }
            .navigationTitle("四角裁剪")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { cropToolbar }
            .interactiveDismissDisabled(saving)
            .alert("裁剪未完成", isPresented: Binding(
                get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
            )) {
                Button("好", role: .cancel) { errorMessage = nil }
            } message: { Text(errorMessage ?? "") }
        }
    }

    private var cropCanvas: some View {
        GeometryReader { geometry in
            let rect = CropGeometry.imageRect(imageSize: image.size, canvasSize: geometry.size)
            ZStack(alignment: .topLeading) {
                Color.black
                Image(uiImage: image)
                    .resizable().scaledToFit()
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY)
                cropPath(in: rect, includeBounds: true)
                    .fill(Color.black.opacity(0.48), style: FillStyle(eoFill: true))
                cropPath(in: rect, includeBounds: false)
                    .stroke(CropGeometry.isValid(corners) ? Color.green : Color.orange, lineWidth: 2)
                ForEach(0..<4, id: \.self) { index in
                    cropHandle(index, in: rect)
                }
                if saving {
                    ProgressView().tint(.white)
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .background(.black.opacity(0.25))
                }
            }
            .coordinateSpace(name: "cropCanvas")
            .clipped()
        }
    }

    private func cropPath(in rect: CGRect, includeBounds: Bool) -> Path {
        Path { path in
            if includeBounds { path.addRect(rect) }
            for (index, corner) in corners.enumerated() {
                let point = CGPoint(x: rect.minX + CGFloat(corner.x) * rect.width,
                                    y: rect.minY + CGFloat(corner.y) * rect.height)
                if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            path.closeSubpath()
        }
    }

    private func cropHandle(_ index: Int, in rect: CGRect) -> some View {
        let point = corners[index]
        return Circle()
            .fill(Color.accentColor)
            .overlay { Circle().stroke(.white, lineWidth: 3) }
            .frame(width: 24, height: 24)
            .frame(width: 48, height: 48)
            .contentShape(Rectangle())
            .position(x: rect.minX + CGFloat(point.x) * rect.width,
                      y: rect.minY + CGFloat(point.y) * rect.height)
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("cropCanvas"))
                .onChanged { value in
                    guard !saving else { return }
                    corners[index] = CropGeometry.normalized(value.location, in: rect)
                })
            .accessibilityLabel(["左上角", "右上角", "右下角", "左下角"][index])
    }

    @ToolbarContentBuilder private var cropToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button("取消") { dismiss() }.disabled(saving)
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button("重置") { corners = CropGeometry.fullImage }.disabled(saving)
            Button("保存") {
                saving = true
                save(corners) { result in
                    saving = false
                    switch result {
                    case .success: dismiss()
                    case .failure(let error): errorMessage = error.localizedDescription
                    }
                }
            }
            .disabled(saving || !CropGeometry.isValid(corners))
        }
    }
}

struct PageQualityReading: Sendable {
    let detailScore: Double
    let meanBrightness: Double
    let darkFraction: Double
    let highlightFraction: Double

    static func measure(_ image: UIImage) -> PageQualityReading? {
        guard let bitmap = image.cgImage else { return nil }
        let scale = min(1, 512 / Double(max(bitmap.width, bitmap.height)))
        let width = max(3, Int(Double(bitmap.width) * scale))
        let height = max(3, Int(Double(bitmap.height) * scale))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(bitmap, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let count = width * height
        var total = 0.0, dark = 0.0, highlights = 0.0
        for index in 0..<count {
            let value = Double(pixels[index])
            total += value
            if value < 32 { dark += 1 }
            if value > 245 { highlights += 1 }
        }
        var edgeSum = 0.0, edgeSquared = 0.0
        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                let index = y * width + x
                let value = 4 * Double(pixels[index]) - Double(pixels[index - 1]) - Double(pixels[index + 1])
                    - Double(pixels[index - width]) - Double(pixels[index + width])
                edgeSum += value
                edgeSquared += value * value
            }
        }
        let edgeCount = Double((width - 2) * (height - 2))
        let variance = max(0, edgeSquared / edgeCount - pow(edgeSum / edgeCount, 2))
        return PageQualityReading(detailScore: variance, meanBrightness: total / Double(count) / 255,
                                  darkFraction: dark / Double(count), highlightFraction: highlights / Double(count))
    }
}

struct PageQualityView: View {
    let reading: PageQualityReading
    @State private var expanded = false

    var body: some View {
        DisclosureGroup("图像质量参考", isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 6) {
                Text("细节强度：\(reading.detailScore, specifier: "%.0f") · 平均亮度：\(reading.meanBrightness * 100, specifier: "%.0f")%")
                Text("暗部占比：\(reading.darkFraction * 100, specifier: "%.1f")% · 高亮占比：\(reading.highlightFraction * 100, specifier: "%.1f")%")
                if reading.detailScore < 60 { Text("细节较少，建议放大核对文字是否模糊。") }
                if reading.meanBrightness < 0.28 { Text("整体偏暗，建议增加均匀照明后重扫。") }
                Text("白纸也会计入高亮，空白页的细节强度通常较低；请结合原图判断反光、模糊和遮挡。")
                    .foregroundStyle(.secondary)
            }
            .font(.caption)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
        }
        .font(.subheadline)
        .padding(12)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
    }
}
