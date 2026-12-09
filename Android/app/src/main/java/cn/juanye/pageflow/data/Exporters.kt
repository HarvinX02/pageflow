package cn.juanye.pageflow.data

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.Typeface
import android.graphics.pdf.PdfDocument
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import cn.juanye.pageflow.image.ImageEditProcessing
import cn.juanye.pageflow.model.NRect
import cn.juanye.pageflow.model.OCRTextLine
import cn.juanye.pageflow.model.PDFPaper
import cn.juanye.pageflow.model.ScanDocument
import cn.juanye.pageflow.model.ScanLibraryException
import cn.juanye.pageflow.model.medianD
import cn.juanye.pageflow.ocr.MarginalTextDetector
import cn.juanye.pageflow.ocr.OCRParagraphFormatter
import java.io.File
import java.io.FileOutputStream
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

class PageTextLayout(val sourceWidth: Double, val sourceHeight: Double, val lines: List<OCRTextLine>, val editedOrLegacyText: String?)

/** Port of LayoutTextExporter.swift and the PDF/image exporters in ScanLibrary.swift. */
object Exporters {
    fun exportDir(context: Context) = File(context.cacheDir, "exports").apply { mkdirs() }

    private fun safeName(title: String) = title.replace(Regex("[\\\\/:*?\"<>|\\s]+"), "_").take(60).ifEmpty { "PageFlow" }

    fun snapshot(document: ScanDocument, library: ScanLibrary): List<PageTextLayout> {
        val repeated = MarginalTextDetector.repeatedTexts(document.pages.mapNotNull { it.analysis })
        return document.pages.map { page ->
            val file = library.imageFile(page)
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }.also { BitmapFactory.decodeFile(file.path, it) }
            val sw = (page.analysis?.imageWidth ?: bounds.outWidth).toDouble().takeIf { it > 0 } ?: 595.28
            val sh = (page.analysis?.imageHeight ?: bounds.outHeight).toDouble().takeIf { it > 0 } ?: 841.89
            val analysis = page.analysis
            if ((!page.isTextManuallyEdited || page.layoutTextEdited == true) && analysis != null) {
                PageTextLayout(sw, sh, OCRParagraphFormatter.layoutLines(analysis.lines, repeated, document.watermarkText), null)
            } else {
                var text = page.recognizedText ?: ""
                document.watermarkText?.takeIf { it.isNotEmpty() }?.let { text = text.replace(it, "", ignoreCase = true) }
                PageTextLayout(sw, sh, emptyList(), text)
            }
        }
    }

    fun checkReady(document: ScanDocument, state: LibraryState) {
        if (document.pages.isEmpty()) throw ScanLibraryException("当前文档还没有扫描页。")
        if (document.pages.any { it.id in state.runningOCR }) throw ScanLibraryException("文字识别尚未完成，请稍后再导出。")
    }

    // ---------------- Plain text ----------------

    fun exportText(context: Context, document: ScanDocument, library: ScanLibrary): File {
        val pages = snapshot(document, library)
        val text = pages.joinToString("\n\u000C\n") { it.editedOrLegacyText ?: textRows(it.lines) }
        if (text.isBlank()) throw ScanLibraryException("没有识别到可导出的文字，请检查扫描页。")
        return File(exportDir(context), "${safeName(document.title)}.txt").apply { writeText(text) }
    }

    private fun displayWidth(text: String): Int = text.codePoints().toArray().map { v ->
        val wide = v in 0x2E80..0xA4CF || v in 0xAC00..0xD7FF || v in 0xF900..0xFAFF || v in 0xFE10..0xFE6F ||
            v in 0xFF01..0xFF60 || v >= 0x1F000
        if (wide) 2 else 1
    }.sum()

    private fun textRows(lines: List<OCRTextLine>): String {
        val rows = orderedRows(lines)
        if (rows.isEmpty()) return ""
        val all = rows.flatten()
        val left = all.minOf { it.box.minX }
        val unit = max(0.002, medianD(all.mapNotNull { l -> displayWidth(l.text).takeIf { it > 0 }?.let { l.box.w / it } }))
        val typical = medianD(all.map { it.box.h })
        val centers = rows.map { r -> medianD(r.map { it.box.midY }) }
        val pitches = centers.zipWithNext { a, b -> a - b }.filter { it >= typical * 0.65 && it <= typical * 2.3 }
        val pitch = if (pitches.isEmpty()) typical * 1.45 else medianD(pitches)
        val out = ArrayList<String>()
        for ((i, row) in rows.withIndex()) {
            if (i > 0 && pitch > 0) {
                val empty = min(60, max(0, ((centers[i - 1] - centers[i]) / pitch).roundToInt() - 1))
                repeat(empty) { out.add("") }
            }
            val sb = StringBuilder(); var col = 0
            for (f in row) {
                val c = max(0, ((f.box.minX - left) / unit).roundToInt())
                val spaces = max(0, c - col)
                repeat(spaces) { sb.append(' ') }
                sb.append(f.text)
                col += spaces + displayWidth(f.text)
            }
            out.add(sb.toString())
        }
        return out.joinToString("\n")
    }

    private fun orderedRows(lines: List<OCRTextLine>): List<List<OCRTextLine>> {
        val valid = lines.filter { it.text.isNotEmpty() && it.box.w > 0 && it.box.h > 0 && it.box.x.isFinite() && it.box.y.isFinite() }
            .sortedWith { a, b -> if (a.box.midY == b.box.midY) a.box.minX.compareTo(b.box.minX) else b.box.midY.compareTo(a.box.midY) }
        val rows = ArrayList<MutableList<OCRTextLine>>()
        for (line in valid) {
            val row = rows.lastOrNull()
            if (row != null) {
                val center = medianD(row.map { it.box.midY })
                val smallest = min(row.minOf { it.box.h }, line.box.h)
                if (abs(center - line.box.midY) < max(0.006, smallest * 0.82)) { row.add(line); continue }
            }
            rows.add(mutableListOf(line))
        }
        return rows.map { r -> r.sortedBy { it.box.minX } }
    }

    // ---------------- Layout text PDF ----------------

    fun exportTextPDF(context: Context, document: ScanDocument, library: ScanLibrary, paper: PDFPaper): File {
        val pages = snapshot(document, library)
        if (pages.all { it.lines.isEmpty() && it.editedOrLegacyText.isNullOrBlank() }) throw ScanLibraryException("没有识别到可导出的文字，请检查扫描页。")
        val pdf = PdfDocument()
        try {
            for ((i, page) in pages.withIndex()) {
                val info = PdfDocument.PageInfo.Builder(paper.width.roundToInt(), paper.height.roundToInt(), i + 1).create()
                val p = pdf.startPage(info)
                val canvas = p.canvas
                val bounds = RectF(0f, 0f, paper.width, paper.height)
                if (page.editedOrLegacyText != null) drawEditedText(canvas, page.editedOrLegacyText, RectF(36f, 36f, paper.width - 36, paper.height - 36))
                else drawLayout(canvas, page, bounds)
                pdf.finishPage(p)
            }
            val file = File(exportDir(context), "${safeName(document.title)}-文字-${paper.label}.pdf")
            FileOutputStream(file).use { pdf.writeTo(it) }
            return file
        } finally { pdf.close() }
    }

    private enum class Role { body, heading, title, note }

    private fun fitted(sw: Double, sh: Double, b: RectF): RectF {
        val scale = min(b.width() / sw, b.height() / sh).toFloat()
        val w = (sw * scale).toFloat(); val h = (sh * scale).toFloat()
        return RectF(b.centerX() - w / 2, b.centerY() - h / 2, b.centerX() + w / 2, b.centerY() + h / 2)
    }

    private fun drawLayout(canvas: Canvas, page: PageTextLayout, bounds: RectF) {
        val rows = orderedRows(page.lines)
        val lines = rows.flatten()
        if (lines.isEmpty()) return
        val content = fitted(page.sourceWidth, page.sourceHeight, bounds)
        val cw = content.width().toDouble(); val ch = content.height().toDouble()
        val bodyHeight = dominantHeight(lines)
        val bodyLines = lines.filter { it.box.h >= bodyHeight * 0.76 && it.box.h <= bodyHeight * 1.27 }
        val paint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.BLACK; typeface = Typeface.DEFAULT; textSize = 12f }
        val ink = Rect()
        val heightSizes = bodyLines.map { l ->
            paint.textSize = 12f; paint.getTextBounds(l.text, 0, l.text.length, ink)
            l.box.h * ch * 12 / max(1, ink.height())
        }
        val widthSizes = bodyLines.map { l -> paint.textSize = 12f; l.box.w * cw * 12 / max(1f, paint.measureText(l.text)) }.sorted()
        var bodySize = min(48.0, max(2.0, medianD(heightSizes)))
        if (widthSizes.isNotEmpty()) bodySize = min(bodySize, widthSizes[widthSizes.size / 4] * 1.04)
        val centers = rows.map { r -> medianD(r.map { it.box.midY }) }
        val pitches = centers.zipWithNext { a, b -> a - b }.filter { it > bodyHeight * 1.05 && it < bodyHeight * 2.8 }
        paint.textSize = 12f
        val lineHeight12 = paint.fontMetrics.let { it.descent - it.ascent }
        if (pitches.isNotEmpty()) bodySize = min(bodySize, medianD(pitches) * ch * 0.92 / lineHeight12 * 12)
        bodySize = max(0.5, bodySize)
        val large = lines.count { it.box.h >= bodyHeight * 1.34 }
        val permitHeadings = large <= max(3, lines.size / 4)
        fun role(l: OCRTextLine): Role {
            val r = l.box.h / bodyHeight
            return when { permitHeadings && r >= 1.72 -> Role.title; permitHeadings && r >= 1.34 -> Role.heading; r < 0.73 -> Role.note; else -> Role.body }
        }
        fun size(r: Role) = when (r) { Role.body -> bodySize; Role.heading -> bodySize * 1.30; Role.title -> bodySize * 1.65; Role.note -> bodySize * 0.82 }

        for ((ri, row) in rows.withIndex()) {
            val rowCenter = centers[ri]
            for (source in row) {
                val role = role(source)
                val sb = normalizedBox(source.box)
                val left = content.left + sb.minX * cw
                var width = sb.w * cw
                if (role == Role.body) {
                    val peers = bodyLines.filter { abs(it.box.minX - source.box.minX) <= 0.045 }.map { it.box.maxX }.sorted()
                    if (peers.isNotEmpty()) {
                        val right = min(1.0, max(sb.maxX, peers[min(peers.size - 1, peers.size * 3 / 4)]))
                        width = max(width, content.left + right * cw - left)
                    }
                }
                row.filter { it.box.minX > source.box.minX + 0.005 }.minOfOrNull { it.box.minX }?.let { next ->
                    val right = content.left + next * cw - max(1.0, bodySize * 0.18)
                    width = max(0.5, min(width, right - left))
                }
                paint.textSize = size(role).toFloat()
                paint.textScaleX = 1f
                paint.letterSpacing = 0f
                var natural = paint.measureText(source.text)
                if (natural > width) {
                    // Tighten tracking up to 2.5% of an em, then scale the line uniformly.
                    paint.letterSpacing = max(-0.025f, ((width - natural) / max(1, source.text.length - 1) / paint.textSize).toFloat())
                    natural = paint.measureText(source.text)
                    if (natural > width) paint.textSize = (paint.textSize * width / natural).toFloat()
                }
                val drawnWidth = paint.measureText(source.text)
                val centered = (role == Role.heading || role == Role.title) && abs(sb.midX - 0.5) < 0.035
                val x = if (centered) (left + width / 2 - drawnWidth / 2) else left
                val fm = paint.fontMetrics
                var baseline = content.top + (1 - min(1.0, max(0.0, rowCenter))) * ch - (fm.ascent + fm.descent) / 2
                baseline = min(content.bottom - fm.descent.toDouble(), max(content.top - fm.ascent.toDouble(), baseline))
                canvas.drawText(source.text, x.toFloat(), baseline.toFloat(), paint)
            }
        }
    }

    private fun dominantHeight(lines: List<OCRTextLine>): Double {
        fun score(c: OCRTextLine) = lines.filter { it.box.h >= c.box.h * 0.82 && it.box.h <= c.box.h * 1.22 }
            .sumOf { min(30, max(4, it.text.length)) }
        val best = lines.maxWith { a, b -> val x = score(a); val y = score(b); if (x == y) b.box.h.compareTo(a.box.h) else x.compareTo(y) }
        return max(0.0001, medianD(lines.filter { it.box.h >= best.box.h * 0.82 && it.box.h <= best.box.h * 1.22 }.map { it.box.h }))
    }

    private fun normalizedBox(b: NRect): NRect {
        val w = min(1.0, b.w); val h = min(1.0, b.h)
        return NRect(min(max(0.0, b.minX), 1 - w), min(max(0.0, b.minY), 1 - h), w, h)
    }

    private fun drawEditedText(canvas: Canvas, text: String, bounds: RectF) {
        if (text.isEmpty()) return
        val paint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.BLACK }
        var size = 14f
        repeat(80) {
            paint.textSize = size
            val layout = StaticLayout.Builder.obtain(text, 0, text.length, paint, bounds.width().toInt())
                .setAlignment(Layout.Alignment.ALIGN_NORMAL).build()
            if (layout.height <= bounds.height()) {
                canvas.save(); canvas.translate(bounds.left, bounds.top); layout.draw(canvas); canvas.restore()
                return
            }
            size *= 0.88f
        }
        throw ScanLibraryException("文字 PDF 排版失败，请重试。")
    }

    // ---------------- Image PDF / images ----------------

    fun exportImagePDF(context: Context, document: ScanDocument, library: ScanLibrary, paper: PDFPaper): File {
        if (document.pages.isEmpty()) throw ScanLibraryException("当前文档还没有扫描页。")
        val pdf = PdfDocument()
        try {
            for ((i, page) in document.pages.withIndex()) {
                val bitmap = ImageEditProcessing.decodeSampled(library.imageFile(page), 2000) ?: throw ScanLibraryException("扫描原图不存在，无法导出 PDF。")
                val info = PdfDocument.PageInfo.Builder(paper.width.roundToInt(), paper.height.roundToInt(), i + 1).create()
                val p = pdf.startPage(info)
                val area = fitted(bitmap.width.toDouble(), bitmap.height.toDouble(), RectF(18f, 18f, paper.width - 18, paper.height - 18))
                p.canvas.drawBitmap(bitmap, null, area, Paint(Paint.FILTER_BITMAP_FLAG))
                pdf.finishPage(p)
                bitmap.recycle()
            }
            val file = File(exportDir(context), "${safeName(document.title)}-图片-${paper.label}.pdf")
            FileOutputStream(file).use { pdf.writeTo(it) }
            return file
        } finally { pdf.close() }
    }

    fun exportPageImages(context: Context, document: ScanDocument, library: ScanLibrary): List<File> {
        if (document.pages.isEmpty()) throw ScanLibraryException("当前文档还没有扫描页。")
        val dir = File(exportDir(context), safeName(document.title)).apply { deleteRecursively(); mkdirs() }
        return document.pages.mapIndexed { i, page ->
            File(dir, "%03d.jpg".format(i + 1)).also { library.imageFile(page).copyTo(it, overwrite = true) }
        }
    }

    fun exportStitchedImage(context: Context, document: ScanDocument, library: ScanLibrary): List<File> {
        if (document.pages.isEmpty()) throw ScanLibraryException("当前文档还没有扫描页。")
        val width = 1400
        val maxHeight = 30000
        val files = ArrayList<File>()
        var parts = ArrayList<Bitmap>()
        var height = 0
        fun flush() {
            if (parts.isEmpty()) return
            val out = Bitmap.createBitmap(width, height, Bitmap.Config.RGB_565)
            val canvas = Canvas(out); canvas.drawColor(Color.WHITE)
            var y = 0
            for (b in parts) { canvas.drawBitmap(b, null, Rect(0, y, width, y + b.height), Paint(Paint.FILTER_BITMAP_FLAG)); y += b.height; b.recycle() }
            val file = File(exportDir(context), "${safeName(document.title)}-长图-${files.size + 1}.jpg")
            FileOutputStream(file).use { out.compress(Bitmap.CompressFormat.JPEG, 88, it) }
            out.recycle(); files.add(file); parts = ArrayList(); height = 0
        }
        for (page in document.pages) {
            val src = ImageEditProcessing.decodeSampled(library.imageFile(page), 2400) ?: continue
            val h = (src.height * width.toDouble() / src.width).roundToInt()
            val scaled = Bitmap.createScaledBitmap(src, width, max(1, h), true)
            if (scaled !== src) src.recycle()
            if (height + scaled.height > maxHeight) flush()
            parts.add(scaled); height += scaled.height
        }
        flush()
        if (files.isEmpty()) throw ScanLibraryException("没有可预览的图片，请检查扫描页后重试。")
        return files
    }
}
