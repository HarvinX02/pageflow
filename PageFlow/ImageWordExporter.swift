import Foundation
import ImageIO

/// A Word document containing the saved scan images, one image per page, without OCR.
enum ImageWordExporter {
    static func write(_ document: ScanDocument, pagesURL: URL, to destination: URL) throws {
        guard !document.pages.isEmpty else { throw ScanLibraryError.emptyDocument }
        let zip = try StoredZIPWriter(destination: destination)
        do {
            try zip.add("[Content_Types].xml", text: """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Default Extension="jpg" ContentType="image/jpeg"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>
            """)
            try zip.add("_rels/.rels", text: """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>
            """)
            var paragraphs = ""
            var relationships = ""
            for (index, page) in document.pages.enumerated() {
                try autoreleasepool {
                    let url = pagesURL.appendingPathComponent(page.imageFileName)
                    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                          let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
                          let height = properties[kCGImagePropertyPixelHeight] as? NSNumber,
                          width.doubleValue > 0, height.doubleValue > 0 else { throw ScanLibraryError.missingImage }
                    let id = index + 1
                    let scale = min(6_645_910 / width.doubleValue, 9_600_000 / height.doubleValue)
                    let cx = Int(width.doubleValue * scale), cy = Int(height.doubleValue * scale)
                    if index > 0 { paragraphs += "<w:p><w:r><w:br w:type=\"page\"/></w:r></w:p>" }
                    paragraphs += """
                    <w:p><w:pPr><w:jc w:val="center"/><w:spacing w:before="0" w:after="0"/></w:pPr><w:r><w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0"><wp:extent cx="\(cx)" cy="\(cy)"/><wp:docPr id="\(id)" name="Scan \(id)"/><wp:cNvGraphicFramePr><a:graphicFrameLocks noChangeAspect="1"/></wp:cNvGraphicFramePr><a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:pic><pic:nvPicPr><pic:cNvPr id="\(id)" name="page\(id).jpg"/><pic:cNvPicPr/></pic:nvPicPr><pic:blipFill><a:blip r:embed="rId\(id)"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill><pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="\(cx)" cy="\(cy)"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr></pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>
                    """
                    relationships += "<Relationship Id=\"rId\(id)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/image\" Target=\"media/page\(id).jpg\"/>"
                    try zip.add("word/media/page\(id).jpg", data: Data(contentsOf: url, options: .mappedIfSafe))
                }
            }
            try zip.add("word/_rels/document.xml.rels", text: """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\(relationships)</Relationships>
            """)
            try zip.add("word/document.xml", text: """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture"><w:body>\(paragraphs)<w:sectPr><w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="720" w:right="720" w:bottom="720" w:left="720" w:header="0" w:footer="0" w:gutter="0"/></w:sectPr></w:body></w:document>
            """)
            try zip.finish()
        } catch {
            zip.abort()
            throw error
        }
    }
}

/// ZIP method 0: JPEGs are already compressed. Write each entry separately to bound memory.
private final class StoredZIPWriter {
    private let destination: URL
    private let handle: FileHandle
    private var centralEntries: [Data] = []
    private static let crcTable: [UInt32] = (0..<256).map { value in
        var crc = UInt32(value)
        for _ in 0..<8 { crc = (crc >> 1) ^ (crc & 1 == 0 ? 0 : 0xedb88320) }
        return crc
    }

    init(destination: URL) throws {
        self.destination = destination
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard !FileManager.default.fileExists(atPath: destination.path),
              FileManager.default.createFile(atPath: destination.path, contents: nil) else {
            throw ScanLibraryError.invalidImage
        }
        handle = try FileHandle(forWritingTo: destination)
    }

    func add(_ name: String, text: String) throws { try add(name, data: Data(text.utf8)) }

    func add(_ name: String, data: Data) throws {
        let nameData = Data(name.utf8)
        let offset = try handle.offset()
        guard offset <= UInt64(UInt32.max), data.count <= Int(UInt32.max), nameData.count <= Int(UInt16.max),
              centralEntries.count < Int(UInt16.max) else { throw ScanLibraryError.invalidImage }
        var crc: UInt32 = 0xffffffff
        for byte in data { crc = Self.crcTable[Int((crc ^ UInt32(byte)) & 0xff)] ^ (crc >> 8) }
        crc ^= 0xffffffff
        var local = Data()
        local.zip32(0x04034b50); local.zip16(20); local.zip16(0x0800); local.zip16(0)
        local.zip16(0); local.zip16(0x21); local.zip32(crc)
        local.zip32(UInt32(data.count)); local.zip32(UInt32(data.count))
        local.zip16(UInt16(nameData.count)); local.zip16(0); local.append(nameData)
        try handle.write(contentsOf: local)
        try handle.write(contentsOf: data)
        var central = Data()
        central.zip32(0x02014b50); central.zip16(20); central.zip16(20)
        central.zip16(0x0800); central.zip16(0); central.zip16(0); central.zip16(0x21)
        central.zip32(crc); central.zip32(UInt32(data.count)); central.zip32(UInt32(data.count))
        central.zip16(UInt16(nameData.count)); central.zip16(0); central.zip16(0)
        central.zip16(0); central.zip16(0); central.zip32(0); central.zip32(UInt32(offset))
        central.append(nameData)
        centralEntries.append(central)
    }

    func finish() throws {
        let start = try handle.offset()
        for entry in centralEntries { try handle.write(contentsOf: entry) }
        let end = try handle.offset()
        guard end <= UInt64(UInt32.max) else { throw ScanLibraryError.invalidImage }
        var footer = Data()
        footer.zip32(0x06054b50); footer.zip16(0); footer.zip16(0)
        footer.zip16(UInt16(centralEntries.count)); footer.zip16(UInt16(centralEntries.count))
        footer.zip32(UInt32(end - start)); footer.zip32(UInt32(start)); footer.zip16(0)
        try handle.write(contentsOf: footer)
        try handle.synchronize()
        try handle.close()
    }

    func abort() {
        try? handle.close()
        try? FileManager.default.removeItem(at: destination)
    }
}

private extension Data {
    mutating func zip16(_ value: UInt16) {
        var little = value.littleEndian
        Swift.withUnsafeBytes(of: &little) { append(contentsOf: $0) }
    }
    mutating func zip32(_ value: UInt32) {
        var little = value.littleEndian
        Swift.withUnsafeBytes(of: &little) { append(contentsOf: $0) }
    }
}
