package cn.juanye.pageflow.model

import kotlinx.serialization.Serializable
import kotlin.math.max
import kotlin.math.min

/** Normalized point, top-left origin (same as the iOS PagePoint). */
@Serializable
data class PagePoint(val x: Double, val y: Double) {
    companion object {
        val fullPage = listOf(PagePoint(0.0, 0.0), PagePoint(1.0, 0.0), PagePoint(1.0, 1.0), PagePoint(0.0, 1.0))
    }
}

/**
 * Normalized rectangle with a BOTTOM-LEFT origin, exactly like Vision's boundingBox.
 * OCR geometry keeps this convention so the paragraph/reading-order rules port 1:1.
 */
@Serializable
data class NRect(val x: Double, val y: Double, val w: Double, val h: Double) {
    val minX get() = x
    val maxX get() = x + w
    val midX get() = x + w / 2
    val minY get() = y
    val maxY get() = y + h
    val midY get() = y + h / 2
    val isNull get() = w < 0 || h < 0

    fun intersection(o: NRect): NRect {
        val x0 = max(minX, o.minX); val y0 = max(minY, o.minY)
        val x1 = min(maxX, o.maxX); val y1 = min(maxY, o.maxY)
        return if (x1 < x0 || y1 < y0) NULL else NRect(x0, y0, x1 - x0, y1 - y0)
    }

    fun union(o: NRect): NRect {
        if (isNull) return o
        if (o.isNull) return this
        val x0 = min(minX, o.minX); val y0 = min(minY, o.minY)
        return NRect(x0, y0, max(maxX, o.maxX) - x0, max(maxY, o.maxY) - y0)
    }

    fun intersects(o: NRect): Boolean = !intersection(o).isNull && (min(maxX, o.maxX) > max(minX, o.minX)) && (min(maxY, o.maxY) > max(minY, o.minY))
    fun insetBy(dx: Double, dy: Double) = NRect(x + dx, y + dy, w - 2 * dx, h - 2 * dy)
    fun offsetBy(dx: Double, dy: Double) = NRect(x + dx, y + dy, w, h)
    fun contains(px: Double, py: Double) = px >= minX && px < maxX && py >= minY && py < maxY

    companion object {
        val NULL = NRect(Double.POSITIVE_INFINITY, Double.POSITIVE_INFINITY, -1.0, -1.0)
    }
}

@Serializable
data class OCRTextLine(
    val text: String,
    val box: NRect,
    val confidence: Float = 1f,
    val alternatives: List<String> = emptyList(),
)

@Serializable
data class NPoint(val x: Double, val y: Double)

@Serializable
data class OCRPageAnalysis(
    val lines: List<OCRTextLine>,
    val text: String,
    val rawText: String,
    val visualFingerprint: List<Int> = emptyList(),
    val firstParagraphEnd: NPoint? = null,
    val imageWidth: Int? = null,
    val imageHeight: Int? = null,
)

@Serializable
enum class PageImageFilter(val title: String) {
    original("原色"), grayscale("灰度"), blackAndWhite("黑白"), enhanced("增强")
}

@Serializable
data class ScanPage(
    val id: String,
    val capturedAt: Long,
    val imageFileName: String,
    val recognizedText: String? = null,
    val analysis: OCRPageAnalysis? = null,
    val isTextManuallyEdited: Boolean = false,
    val autoReviewPending: Boolean = false,
    val sourceImageFileName: String? = null,
    val cropCorners: List<PagePoint>? = null,
    val rotationQuarterTurns: Int? = null,
    val imageFilter: PageImageFilter? = null,
    val layoutTextEdited: Boolean? = null,
    val enhancedOCR: MiniCPMResult? = null,
    val oxrOCR: MiniCPMResult? = null,
) {
    fun enhancement(region: MiniCPMRegion): MiniCPMResult? = if (region.isOXR) oxrOCR else enhancedOCR
    fun withEnhancement(result: MiniCPMResult?, region: MiniCPMRegion) =
        if (region.isOXR) copy(oxrOCR = result) else copy(enhancedOCR = result)
}

@Serializable
enum class MiniCPMRegion(val apiURL: String) {
    china("https://api.modelbest.cn/v1/document-parse"),
    global("https://api.modelbest.ai/v1/document-parse"),
    oxrChina("https://free-oxr.somark.cn/api/v1/parse/sync"),
    oxrGlobal("https://free-oxr.somark.ai/api/v1/parse/sync");

    val isOXR get() = this == oxrChina || this == oxrGlobal
    val modelName get() = if (isOXR) "SoMark OXR 1.0" else "MiniCPM-OCR 1.0"
    val modelID get() = if (isOXR) "OXR-1.0" else "MiniCPM-OCR-1.0"
    val title get() = (if (isOXR) "OXR 免费体验" else "MiniCPM") + " · " + (if (this == china || this == oxrChina) "国内站" else "国际站")
    val host get() = java.net.URI(apiURL).host
    val keysURL get() = if (this == china) "https://platform.modelbest.cn/console/keys" else "https://platform.modelbest.ai/console/keys"
    val documentationURL get() = if (isOXR) "https://github.com/SoMarkAI/OXR/blob/main/README_CN.md#free-api"
        else "https://platform.modelbest.cn/console/docs/token-usage"
}

@Serializable
data class MiniCPMBlock(
    val order: Int,
    val label: String,
    val content: String,
    val bbox: List<Double>,
    val status: String,
    val format: String? = null,
)

@Serializable
data class MiniCPMResult(
    val recognizedAt: Long,
    val region: MiniCPMRegion,
    val markdown: String,
    val imageWidth: Int,
    val imageHeight: Int,
    val rotationAngle: Double,
    val blocks: List<MiniCPMBlock>,
    val totalTokens: Int? = null,
    val warnings: List<String>? = null,
) {
    val failedBlockCount get() = blocks.count { it.status == "failed" }

    val isValid: Boolean get() {
        if (markdown.toByteArray().size > 2_000_000 || blocks.size > 5000 || (warnings?.size ?: 0) > 100 ||
            warnings?.any { it.toByteArray().size > 2000 } == true || imageWidth !in 1..100000 || imageHeight !in 1..100000 ||
            !rotationAngle.isFinite() || kotlin.math.abs(rotationAngle) > 360 ||
            (totalTokens != null && totalTokens !in 0..100_000_000) || blocks.sumOf { it.content.length } > 4_000_000) return false
        return blocks.all { b ->
            b.order >= 0 && b.label.length <= 100 && b.content.length <= 1_000_000 && (b.format?.length ?: 0) <= 100 &&
                b.status in setOf("ok", "failed", "skipped_no_vlm", "skipped_seal") && b.bbox.size == 4 && b.bbox.all { it.isFinite() } &&
                b.bbox[0] >= -1 && b.bbox[1] >= -1 && b.bbox[2] >= b.bbox[0] && b.bbox[3] >= b.bbox[1] &&
                b.bbox[2] <= imageWidth + 1.0 && b.bbox[3] <= imageHeight + 1.0
        }
    }
}

@Serializable
enum class ScanWorkflow { documentScan, textRecognition }

@Serializable
data class ScanDocument(
    val id: String,
    val title: String,
    val createdAt: Long,
    val pages: List<ScanPage>,
    val watermarkText: String? = null,
    val pageOrder: List<String>? = null,
    val tags: List<String> = emptyList(),
    val workflow: ScanWorkflow = ScanWorkflow.textRecognition,
    val isFavorite: Boolean = false,
) {
    val recentDate get() = pages.maxOfOrNull { it.capturedAt } ?: createdAt

    fun exportSnapshot(first: Int, last: Int, name: String): ScanDocument {
        require(first in 1..last && last <= pages.size) { "请选择有效的页码范围。" }
        val selected = pages.subList(first - 1, last).toList()
        return copy(title = name.trim().ifBlank { title }, pages = selected, pageOrder = selected.map { it.id })
    }
}

@Serializable
enum class RecycleReason(val title: String) {
    userDeleted("手动删除"),
    duplicate("疑似重复"),
    obstructed("疑似手部遮挡"),
    documentDeleted("任务已删除"),
    replaced("裁剪、调整或补扫前的版本"),
}

@Serializable
data class RecycledScanItem(
    val id: String,
    val page: ScanPage,
    val documentID: String,
    val documentTitle: String,
    val originalIndex: Int,
    val deletedAt: Long,
    val reason: RecycleReason,
    val documentCreatedAt: Long,
    val watermarkText: String? = null,
    val documentPageOrder: List<String> = emptyList(),
    val documentTags: List<String>? = null,
    val documentWorkflow: ScanWorkflow = ScanWorkflow.textRecognition,
    val documentFavorite: Boolean = false,
)

@Serializable
data class LibraryIndex(
    val documents: List<ScanDocument>,
    val activeDocumentID: String? = null,
    val recycledItems: List<RecycledScanItem> = emptyList(),
)

enum class PDFPaper(val label: String, val width: Float, val height: Float) {
    A4("A4", 595.28f, 841.89f), A5("A5", 419.53f, 595.28f)
}

class ScanLibraryException(message: String) : Exception(message)

fun medianD(values: List<Double>): Double {
    if (values.isEmpty()) return 0.0
    val s = values.sorted()
    return s[s.size / 2]
}
