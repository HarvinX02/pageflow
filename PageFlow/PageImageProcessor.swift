import CoreImage
import UIKit
import Vision

/// Runs on the storage queue. The original camera frame is normalized before choosing a gutter.
enum PageImageProcessor {
    static func prepare(_ image: UIImage, splitSpread: Bool) throws -> [UIImage] {
        let upright = try TextRecognition.uprightImage(image)
        guard let bitmap = upright.cgImage else { throw ScanLibraryError.invalidImage }
        let rectangles = detectRectangles(in: bitmap)

        if splitSpread {
            if let pair = leafPair(in: rectangles),
               let left = perspectiveCrop(bitmap, rectangle: pair[0]),
               let right = perspectiveCrop(bitmap, rectangle: pair[1]) {
                return [left, right]
            }
            let aspect = CGFloat(bitmap.width) / CGFloat(bitmap.height)
            let spread = rectangles.filter {
                $0.boundingBox.width * aspect / $0.boundingBox.height > 1.18
            }.max { area($0.boundingBox) < area($1.boundingBox) }
            let source = spread.flatMap { perspectiveCrop(bitmap, rectangle: $0) } ?? upright
            guard let spreadBitmap = source.cgImage else { return [upright] }
            // A narrow image is ambiguous. Preserve it, rather than cutting a single leaf in half.
            guard CGFloat(spreadBitmap.width) / CGFloat(spreadBitmap.height) > 1.12 else {
                return [trimPage(upright)]
            }
            let gutter = gutterPosition(in: spreadBitmap) ?? spreadBitmap.width / 2
            let regions = splitRegions(width: spreadBitmap.width, height: spreadBitmap.height, gutter: gutter)
            return try regions.map { region in
                guard let leaf = spreadBitmap.cropping(to: region) else { throw ScanLibraryError.invalidImage }
                return trimPage(UIImage(cgImage: leaf))
            }
        }
        return [trimPage(upright)]
    }

    /// Integer, disjoint regions cover every column exactly once; no gutter pixels disappear.
    static func splitRegions(width: Int, height: Int, gutter: Int) -> [CGRect] {
        guard width > 1, height > 0 else { return [] }
        let x = max(1, min(width - 1, gutter))
        return [CGRect(x: 0, y: 0, width: x, height: height),
                CGRect(x: x, y: 0, width: width - x, height: height)]
    }

    private static func trimPage(_ image: UIImage) -> UIImage {
        guard let bitmap = image.cgImage else { return image }
        let candidates = detectRectangles(in: bitmap).filter {
            let box = $0.boundingBox
            return box.width >= 0.50 && box.height >= 0.55 && area(box) >= 0.36
        }
        guard let rectangle = candidates.max(by: { area($0.boundingBox) < area($1.boundingBox) })
        else { return image }
        return perspectiveCrop(bitmap, rectangle: rectangle) ?? image
    }

    private static func detectRectangles(in bitmap: CGImage) -> [VNRectangleObservation] {
        let request = VNDetectRectanglesRequest()
        request.maximumObservations = 8
        request.minimumConfidence = 0.65
        request.minimumSize = 0.20
        request.minimumAspectRatio = 0.25
        request.quadratureTolerance = 35
        do {
            try VNImageRequestHandler(cgImage: bitmap, options: [:]).perform([request])
            return request.results ?? []
        } catch { return [] }
    }

    private static func leafPair(in rectangles: [VNRectangleObservation]) -> [VNRectangleObservation]? {
        var best: [VNRectangleObservation]?
        var bestArea: CGFloat = 0
        for i in rectangles.indices {
            for j in rectangles.indices where j > i {
                let pair = [rectangles[i], rectangles[j]].sorted { $0.boundingBox.midX < $1.boundingBox.midX }
                let a = pair[0].boundingBox
                let b = pair[1].boundingBox
                let overlapY = max(0, min(a.maxY, b.maxY) - max(a.minY, b.minY))
                let overlapX = max(0, min(a.maxX, b.maxX) - max(a.minX, b.minX))
                guard overlapY > min(a.height, b.height) * 0.70,
                      overlapX < min(a.width, b.width) * 0.12,
                      b.minX - a.maxX < 0.12,
                      min(a.width, b.width) > max(a.width, b.width) * 0.60,
                      min(a.height, b.height) > max(a.height, b.height) * 0.70,
                      area(a) + area(b) > 0.42 else { continue }
                let score = area(a) + area(b)
                if score > bestArea { bestArea = score; best = pair }
            }
        }
        return best
    }

    private static func perspectiveCrop(_ bitmap: CGImage, rectangle: VNRectangleObservation) -> UIImage? {
        let source = CIImage(cgImage: bitmap)
        func point(_ normalized: CGPoint) -> CIVector {
            CIVector(x: normalized.x * source.extent.width, y: normalized.y * source.extent.height)
        }
        let filter = CIFilter(name: "CIPerspectiveCorrection", parameters: [
            kCIInputImageKey: source,
            "inputTopLeft": point(rectangle.topLeft), "inputTopRight": point(rectangle.topRight),
            "inputBottomLeft": point(rectangle.bottomLeft), "inputBottomRight": point(rectangle.bottomRight)
        ])
        guard let output = filter?.outputImage,
              output.extent.width > 100, output.extent.height > 100,
              let result = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: result)
    }

    private static func area(_ box: CGRect) -> CGFloat { box.width * box.height }

    private static func gutterPosition(in bitmap: CGImage) -> Int? {
        let width = 256
        let height = 128
        guard let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: width,
                                      space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        context.draw(bitmap, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        var brightness = [Double](repeating: 0, count: width)
        for x in 0..<width {
            for y in 20..<108 { brightness[x] += Double(bytes[y * context.bytesPerRow + x]) / 88 }
        }
        func smooth(_ x: Int) -> Double {
            ((x - 2)...(x + 2)).reduce(0.0) { $0 + brightness[$1] } / 5
        }
        var winner: Int?
        var bestScore = 12.0
        for x in 104...152 {
            let shoulders = (smooth(x - 16) + smooth(x + 16)) / 2
            let score = shoulders - smooth(x) - Double(abs(x - 128)) * 0.20
            if score > bestScore { bestScore = score; winner = x }
        }
        return winner.map { max(1, min(bitmap.width - 1, Int(Double($0) / 256 * Double(bitmap.width)))) }
    }
}
