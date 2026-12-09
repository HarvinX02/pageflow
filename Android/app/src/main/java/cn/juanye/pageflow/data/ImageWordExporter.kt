package cn.juanye.pageflow.data

import android.content.Context
import android.graphics.BitmapFactory
import cn.juanye.pageflow.model.ScanDocument
import java.io.File
import java.util.UUID
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream
import kotlin.math.min

/** A4 image-only DOCX, one enhanced scan per page; no OCR or external dependencies. */
object ImageWordExporter {
    fun export(context: Context, document: ScanDocument, library: ScanLibrary): File {
        require(document.pages.isNotEmpty()) { "当前文档还没有扫描页。" }
        val output = File(Exporters.exportDir(context), "PageFlow-${UUID.randomUUID()}.docx")
        try {
            ZipOutputStream(output.outputStream().buffered()).use { zip ->
                fun entry(name: String, text: String) {
                    zip.putNextEntry(ZipEntry(name)); zip.write(text.toByteArray(Charsets.UTF_8)); zip.closeEntry()
                }
                entry("[Content_Types].xml", """<?xml version="1.0" encoding="UTF-8"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Default Extension="jpg" ContentType="image/jpeg"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>""")
                entry("_rels/.rels", """<?xml version="1.0" encoding="UTF-8"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>""")
                val relationships = StringBuilder()
                val body = StringBuilder()
                document.pages.forEachIndexed { index, page ->
                    val file = library.imageFile(page)
                    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                    BitmapFactory.decodeFile(file.path, bounds)
                    require(bounds.outWidth > 0 && bounds.outHeight > 0) { "无法读取第 ${index + 1} 页扫描图片。" }
                    // Match the PDF's 18-point margins, reserving paragraph space at the bottom.
                    val scale = min(559.28 / bounds.outWidth, 803.89 / bounds.outHeight)
                    val width = (bounds.outWidth * scale * 12700).toLong()
                    val height = (bounds.outHeight * scale * 12700).toLong()
                    val id = index + 1
                    relationships.append("""<Relationship Id="rId$id" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="media/page$id.jpg"/>""")
                    body.append("""<w:p><w:pPr>${if (index > 0) "<w:pageBreakBefore/>" else ""}<w:jc w:val="center"/><w:spacing w:before="0" w:after="0"/></w:pPr><w:r><w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0"><wp:extent cx="$width" cy="$height"/><wp:docPr id="$id" name="Scan $id"/><a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:pic><pic:nvPicPr><pic:cNvPr id="$id" name="page$id.jpg"/><pic:cNvPicPr/></pic:nvPicPr><pic:blipFill><a:blip r:embed="rId$id"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill><pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="$width" cy="$height"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr></pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>""")
                    zip.putNextEntry(ZipEntry("word/media/page$id.jpg"))
                    file.inputStream().use { it.copyTo(zip) }; zip.closeEntry()
                }
                entry("word/_rels/document.xml.rels", """<?xml version="1.0" encoding="UTF-8"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">$relationships</Relationships>""")
                entry("word/document.xml", """<?xml version="1.0" encoding="UTF-8"?><w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture"><w:body>$body<w:sectPr><w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="360" w:right="360" w:bottom="360" w:left="360"/></w:sectPr></w:body></w:document>""")
            }
            return output
        } catch (error: Exception) { output.delete(); throw error }
    }
}
