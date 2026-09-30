import CoreImage
import ImageIO
import UIKit

struct PagePoint: Codable, Equatable, Sendable {
    var x: Double
    var y: Double
    static let fullPage = [PagePoint(x: 0, y: 0), PagePoint(x: 1, y: 0),
                           PagePoint(x: 1, y: 1), PagePoint(x: 0, y: 1)]
}

enum PageImageFilter: String, Codable, CaseIterable, Identifiable, Sendable {
    case original, grayscale, blackAndWhite, enhanced
    var id: String { rawValue }
    var title: String {
        switch self {
        case .original: "原色"
        case .grayscale: "灰度"
        case .blackAndWhite: "黑白"
        case .enhanced: "增强"
        }
    }
}

enum ImageEditProcessing {
    private static let context = CIContext(options: [.cacheIntermediates: false])

    static func validCorners(_ points: [PagePoint]) -> Bool {
        guard points.count == 4,
              points.allSatisfy({ $0.x.isFinite && $0.y.isFinite && (0...1).contains($0.x) && (0...1).contains($0.y) })
        else { return false }
        var signs: [Double] = []
        var twiceArea = 0.0
        for i in 0..<4 {
            let a = points[i], b = points[(i + 1) % 4], c = points[(i + 2) % 4]
            signs.append((b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x))
            twiceArea += a.x * b.y - b.x * a.y
        }
        return abs(twiceArea) >= 0.004 && (signs.allSatisfy { $0 > 0.00001 } || signs.allSatisfy { $0 < -0.00001 })
    }

    static func sourcePreview(at url: URL, maximumSide: Int = 2400) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maximumSide
              ] as CFDictionary)
        else { return nil }
        return UIImage(cgImage: image)
    }

    static func render(sourceURL: URL, corners: [PagePoint], quarterTurns: Int,
                       filter: PageImageFilter) throws -> UIImage {
        guard validCorners(corners),
              var image = CIImage(contentsOf: sourceURL, options: [.applyOrientationProperty: true])
        else { throw ScanLibraryError.invalidImage }
        let bounds = image.extent
        func vector(_ p: PagePoint) -> CIVector {
            CIVector(x: bounds.minX + CGFloat(p.x) * bounds.width,
                     y: bounds.minY + CGFloat(1 - p.y) * bounds.height)
        }
        image = image.applyingFilter("CIPerspectiveCorrection", parameters: [
            "inputTopLeft": vector(corners[0]), "inputTopRight": vector(corners[1]),
            "inputBottomRight": vector(corners[2]), "inputBottomLeft": vector(corners[3])
        ])
        let turns = ((quarterTurns % 4) + 4) % 4
        if turns != 0 {
            image = image.oriented(turns == 1 ? .right : turns == 2 ? .down : .left)
        }
        switch filter {
        case .original: break
        case .grayscale: image = image.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
        case .blackAndWhite:
            image = image.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0, kCIInputContrastKey: 1.8])
        case .enhanced: image = documentEnhanced(image)
        }
        let extent = image.extent
        guard extent.width.isFinite, extent.height.isFinite, extent.width > 1, extent.height > 1 else {
            throw ScanLibraryError.invalidImage
        }
        let scale = min(1, sqrt(20_000_000 / (extent.width * extent.height)))
        if scale < 1 { image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale)) }
        guard let bitmap = context.createCGImage(image, from: image.extent) else { throw ScanLibraryError.invalidImage }
        return UIImage(cgImage: bitmap)
    }

    private static func documentEnhanced(_ image: CIImage) -> CIImage {
        let extent = image.extent
        let fallback = image.applyingFilter("CIColorControls", parameters: [
            kCIInputContrastKey: 1.18,
            kCIInputBrightnessKey: 0.025
        ]).cropped(to: extent)
        guard let filter = CIFilter(name: "CIDocumentEnhancer"),
              filter.inputKeys.contains(kCIInputImageKey) else { return fallback }
        filter.setValue(image, forKey: kCIInputImageKey)
        if filter.inputKeys.contains(kCIInputAmountKey) {
            filter.setValue(0.72, forKey: kCIInputAmountKey)
        }
        guard let output = filter.outputImage else { return fallback }
        return output.cropped(to: extent)
    }
}
