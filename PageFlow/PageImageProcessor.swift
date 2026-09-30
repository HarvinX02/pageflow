import UIKit

/// Runs on the storage queue. The original camera frame is normalized before choosing a gutter.
enum PageImageProcessor {
    struct PreparedPage {
        let image: UIImage
        /// TL/TR/BR/BL corners, normalized in the metadata-upright input crop, top-left origin.
        let cornersInInput: [PagePoint]
    }

    static func prepare(_ image: UIImage, splitSpread: Bool) throws -> [UIImage] {
        try prepareWithRegions(image, splitSpread: splitSpread).map(\.image)
    }

    static func prepareWithRegions(_ image: UIImage, splitSpread: Bool) throws -> [PreparedPage] {
        // Camera applies the live green outline once. Never choose another outer crop here.
        let result = try TextRecognition.captureUprightResult(image)
        let upright = result.image
        guard let bitmap = upright.cgImage else { throw ScanLibraryError.invalidImage }
        func inputCorners(_ region: CGRect) -> [PagePoint] {
            let width = CGFloat(bitmap.width)
            let height = CGFloat(bitmap.height)
            return [CGPoint(x: region.minX / width, y: region.minY / height),
                    CGPoint(x: region.maxX / width, y: region.minY / height),
                    CGPoint(x: region.maxX / width, y: region.maxY / height),
                    CGPoint(x: region.minX / width, y: region.maxY / height)].map {
                unrotatedPoint($0, clockwiseQuarterTurns: result.clockwiseQuarterTurns)
            }
        }
        guard splitSpread, CGFloat(bitmap.width) / CGFloat(bitmap.height) > 1.12 else {
            return [PreparedPage(image: upright, cornersInInput: inputCorners(
                CGRect(x: 0, y: 0, width: bitmap.width, height: bitmap.height)
            ))]
        }
        let gutter = gutterPosition(in: bitmap) ?? bitmap.width / 2
        return try splitRegions(width: bitmap.width, height: bitmap.height, gutter: gutter).map { region in
            guard let leaf = bitmap.cropping(to: region) else { throw ScanLibraryError.invalidImage }
            return PreparedPage(image: UIImage(cgImage: leaf), cornersInInput: inputCorners(region))
        }
    }

    static func unrotatedPoint(_ point: CGPoint, clockwiseQuarterTurns: Int) -> PagePoint {
        let turns = ((clockwiseQuarterTurns % 4) + 4) % 4
        switch turns {
        case 1: return PagePoint(x: Double(point.y), y: Double(1 - point.x))
        case 2: return PagePoint(x: Double(1 - point.x), y: Double(1 - point.y))
        case 3: return PagePoint(x: Double(1 - point.y), y: Double(point.x))
        default: return PagePoint(x: Double(point.x), y: Double(point.y))
        }
    }

    /// Projective mapping from the rectified green crop to the original photo. Linear
    /// interpolation of a skewed page's edges would put the book gutter in the wrong place.
    static func sourceCorners(for points: [PagePoint], in quad: [PagePoint]) -> [PagePoint] {
        guard quad.count == 4 else { return [] }
        let p0 = quad[0], p1 = quad[1], p2 = quad[2], p3 = quad[3]
        let dx1 = p1.x - p2.x, dx2 = p3.x - p2.x
        let dy1 = p1.y - p2.y, dy2 = p3.y - p2.y
        let dx3 = p0.x - p1.x + p2.x - p3.x
        let dy3 = p0.y - p1.y + p2.y - p3.y
        let determinant = dx1 * dy2 - dx2 * dy1
        let g: Double
        let h: Double
        if abs(dx3) < 1e-10 && abs(dy3) < 1e-10 {
            g = 0; h = 0
        } else {
            guard abs(determinant) > 1e-10 else { return [] }
            g = (dx3 * dy2 - dx2 * dy3) / determinant
            h = (dx1 * dy3 - dx3 * dy1) / determinant
        }
        let a = p1.x - p0.x + g * p1.x
        let b = p3.x - p0.x + h * p3.x
        let d = p1.y - p0.y + g * p1.y
        let e = p3.y - p0.y + h * p3.y
        var result: [PagePoint] = []
        for point in points {
            let divisor = g * point.x + h * point.y + 1
            guard divisor.isFinite, abs(divisor) > 1e-10 else { return [] }
            let x = (a * point.x + b * point.y + p0.x) / divisor
            let y = (d * point.x + e * point.y + p0.y) / divisor
            guard x.isFinite, y.isFinite else { return [] }
            result.append(PagePoint(x: min(1, max(0, x)), y: min(1, max(0, y))))
        }
        return result
    }

    /// Integer, disjoint regions cover every column exactly once; no gutter pixels disappear.
    static func splitRegions(width: Int, height: Int, gutter: Int) -> [CGRect] {
        guard width > 1, height > 0 else { return [] }
        let x = max(1, min(width - 1, gutter))
        return [CGRect(x: 0, y: 0, width: x, height: height),
                CGRect(x: x, y: 0, width: width - x, height: height)]
    }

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
