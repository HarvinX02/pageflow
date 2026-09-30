import UIKit

/// Runs on the storage queue. The original camera frame is normalized before choosing a gutter.
enum PageImageProcessor {
    static func prepare(_ image: UIImage, splitSpread: Bool) throws -> [UIImage] {
        // Camera applies the live green outline once. Never choose another outer crop here.
        let upright = try TextRecognition.captureUprightImage(image)
        guard let bitmap = upright.cgImage else { throw ScanLibraryError.invalidImage }
        guard splitSpread, CGFloat(bitmap.width) / CGFloat(bitmap.height) > 1.12 else { return [upright] }
        let gutter = gutterPosition(in: bitmap) ?? bitmap.width / 2
        return try splitRegions(width: bitmap.width, height: bitmap.height, gutter: gutter).map { region in
            guard let leaf = bitmap.cropping(to: region) else { throw ScanLibraryError.invalidImage }
            return UIImage(cgImage: leaf)
        }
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
