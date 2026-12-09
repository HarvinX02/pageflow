package cn.juanye.pageflow.ocr

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Matrix
import android.graphics.Point
import cn.juanye.pageflow.model.NRect
import cn.juanye.pageflow.model.OCRPageAnalysis
import cn.juanye.pageflow.model.OCRTextLine
import cn.juanye.pageflow.model.medianD
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.Text
import com.google.mlkit.vision.text.TextRecognizer
import com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions
import org.opencv.android.Utils
import org.opencv.core.CvType
import org.opencv.core.Mat
import org.opencv.core.MatOfPoint2f
import org.opencv.core.Size
import org.opencv.imgproc.Imgproc
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt

enum class LocalOCREngine(val title: String, val short: String) {
    ppocrV5("PP-OCRv5 · 中文微调 / 英文通用", "PP-OCRv5"),
    mlkit("ML Kit 系统识别", "ML Kit");

    companion object {
        private const val KEY = "pageflow.ocr.localEngine.v1"
        fun current(context: Context): LocalOCREngine {
            val raw = context.getSharedPreferences("pageflow", Context.MODE_PRIVATE).getString(KEY, null)
            return entries.firstOrNull { it.name == raw } ?: ppocrV5
        }
        fun set(context: Context, engine: LocalOCREngine) {
            context.getSharedPreferences("pageflow", Context.MODE_PRIVATE).edit().putString(KEY, engine.name).apply()
        }
    }
}

/** One detected text line: four corners in NORMALIZED top-left coordinates (TL, TR, BR, BL). */
class DetectedLine(
    val text: String,
    val confidence: Float,
    val corners: List<DoubleArray>,
    /** Horizontal fractions [start, end) of each symbol along the line, when available. */
    val symbolSpans: List<Pair<Double, Double>>,
    /** Whether the symbol at i is followed by whitespace in the proposal string. */
    val symbolTexts: List<String>,
    val pixelWidth: Double,
    val pixelHeight: Double,
)

object TextRecognition {
    private val recognizer: TextRecognizer by lazy {
        com.google.mlkit.vision.text.TextRecognition.getClient(ChineseTextRecognizerOptions.Builder().build())
    }

    private fun mlkit(bitmap: Bitmap, rotation: Int = 0): Text =
        Tasks.await(recognizer.process(InputImage.fromBitmap(bitmap, rotation)))

    fun scaled(bitmap: Bitmap, maximumSide: Int): Bitmap {
        val scale = min(1.0, maximumSide.toDouble() / max(bitmap.width, bitmap.height))
        if (scale >= 1.0) return bitmap
        return Bitmap.createScaledBitmap(bitmap, max(1, (bitmap.width * scale).roundToInt()),
            max(1, (bitmap.height * scale).roundToInt()), true)
    }

    fun rotate(bitmap: Bitmap, clockwiseQuarterTurns: Int): Bitmap {
        val turns = ((clockwiseQuarterTurns % 4) + 4) % 4
        if (turns == 0) return bitmap
        val m = Matrix().apply { postRotate(90f * turns) }
        return Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, m, true)
    }

    // ---------- Orientation ----------

    private class OrientationEvidence(val score: Double, val horizontalLines: Int, val meanConfidence: Double)

    private fun orientationEvidence(probe: Bitmap, rotation: Int): OrientationEvidence {
        val result = mlkit(probe, rotation)
        var weighted = 0.0
        val confidences = mutableListOf<Double>()
        for (line in result.textBlocks.flatMap { it.lines }) {
            val box = line.boundingBox ?: continue
            if (box.width() <= box.height() * 2.0 || charCount(line.text) < 4) continue
            val c = line.confidence.toDouble().coerceIn(0.0, 1.0)
            weighted += min(charCount(line.text), 60) * c * c
            confidences.add(c)
        }
        return OrientationEvidence(weighted, confidences.size, if (confidences.isEmpty()) 0.0 else confidences.average())
    }

    private fun textGeometry(bitmap: Bitmap): Pair<Int, Int> {
        val probe = scaled(bitmap, 1100)
        val lines = mlkit(probe).textBlocks.flatMap { it.lines }
        var horizontal = 0; var vertical = 0
        for (line in lines) {
            val pts = line.cornerPoints ?: continue
            if (pts.size != 4) continue
            val w = hypot((pts[1].x - pts[0].x).toDouble(), (pts[1].y - pts[0].y).toDouble())
            val h = hypot((pts[3].x - pts[0].x).toDouble(), (pts[3].y - pts[0].y).toDouble())
            val angle = abs(line.angle.toDouble()) % 180
            val sideways = angle in 45.0..135.0
            if (w > h * 2.5) { if (sideways) vertical++ else horizontal++ }
        }
        return horizontal to vertical
    }

    /** Returns the upright bitmap and the clockwise quarter turns applied. */
    fun captureUprightResult(bitmap: Bitmap): Pair<Bitmap, Int> {
        val (horizontal, vertical) = runCatching { textGeometry(bitmap) }.getOrDefault(0 to 0)
        if (vertical < 3 || vertical <= horizontal * 2) return bitmap to 0
        return runCatching { uprightResult(bitmap) }.getOrDefault(bitmap to 0)
    }

    private fun uprightResult(bitmap: Bitmap): Pair<Bitmap, Int> {
        val probe = scaled(bitmap, 1100)
        val initial = orientationEvidence(probe, 0)
        if (initial.horizontalLines >= 5 && initial.meanConfidence >= 0.78) return bitmap to 0
        var bestTurns = 0
        var best = initial
        for (turns in listOf(1, 3, 2)) {
            val candidate = orientationEvidence(probe, turns * 90)
            if (candidate.score > best.score) { best = candidate; bestTurns = turns }
        }
        if (bestTurns == 0 || best.horizontalLines < 3 || best.meanConfidence < 0.55 ||
            best.score <= max(initial.score * 1.5, initial.score + 25)) return bitmap to 0
        return rotate(bitmap, bestTurns) to bestTurns
    }

    // ---------- Page analysis ----------

    private fun detect(bitmap: Bitmap): List<DetectedLine> {
        val probe = scaled(bitmap, 2200)
        val text = mlkit(probe)
        val w = probe.width.toDouble(); val h = probe.height.toDouble()
        val scale = bitmap.width.toDouble() / probe.width
        val result = mutableListOf<DetectedLine>()
        for (line in text.textBlocks.flatMap { it.lines }) {
            val pts: Array<Point> = line.cornerPoints ?: continue
            if (pts.size != 4) continue
            val corners = pts.map { doubleArrayOf(it.x / w, it.y / h) }
            // Horizontal axis of the line, in pixels.
            val ox = pts[0].x.toDouble(); val oy = pts[0].y.toDouble()
            val ax = (pts[1].x - pts[0].x).toDouble(); val ay = (pts[1].y - pts[0].y).toDouble()
            val length = hypot(ax, ay)
            fun symbolGeometry(): Pair<List<Pair<Double, Double>>, List<String>>? {
                if (length <= 1) return null
                val spans = mutableListOf<Pair<Double, Double>>()
                val texts = mutableListOf<String>()
                for ((ei, element) in line.elements.withIndex()) {
                    val symbols = element.symbols
                    if (symbols.isEmpty()) return null
                    for ((si, symbol) in symbols.withIndex()) {
                        val sp = symbol.cornerPoints ?: symbol.boundingBox?.let {
                            arrayOf(Point(it.left, it.top), Point(it.right, it.top), Point(it.right, it.bottom), Point(it.left, it.bottom))
                        } ?: return null
                        val projections = sp.map { ((it.x - ox) * ax + (it.y - oy) * ay) / (length * length) }
                        spans.add(projections.min().coerceIn(0.0, 1.0) to projections.max().coerceIn(0.0, 1.0))
                        val trailingSpace = si == symbols.lastIndex && ei < line.elements.lastIndex
                        texts.add(symbol.text + if (trailingSpace) " " else "")
                    }
                }
                return spans to texts
            }
            val geometry = symbolGeometry()
            val spans = geometry?.first ?: emptyList()
            val texts = geometry?.second ?: emptyList()
            val edgeW = (hypot(ax, ay) + hypot((pts[2].x - pts[3].x).toDouble(), (pts[2].y - pts[3].y).toDouble())) / 2
            val edgeH = (hypot((pts[3].x - pts[0].x).toDouble(), (pts[3].y - pts[0].y).toDouble()) +
                hypot((pts[2].x - pts[1].x).toDouble(), (pts[2].y - pts[1].y).toDouble())) / 2
            result.add(DetectedLine(line.text, line.confidence.coerceIn(0f, 1f), corners, spans, texts,
                edgeW * scale, edgeH * scale))
        }
        return result
    }

    private fun meanConfidence(lines: List<DetectedLine>) = if (lines.isEmpty()) 0.0 else lines.map { it.confidence.toDouble() }.average()
    private fun recognitionScore(lines: List<DetectedLine>) = lines.sumOf { min(charCount(it.text), 80) * it.confidence.toDouble().pow(2) }

    fun analyze(context: Context, source: Bitmap, engine: LocalOCREngine): OCRPageAnalysis {
        var bitmap = source
        var detected = detect(bitmap)
        val confidence = meanConfidence(detected)
        val horizontal = detected.count { it.pixelWidth > it.pixelHeight * 2 }
        if ((horizontal < 3 && confidence < 0.80) || confidence < 0.55) {
            val (h, v) = runCatching { textGeometry(bitmap) }.getOrDefault(0 to 0)
            if (h + v >= 3) {
                val (upright, turns) = runCatching { uprightResult(bitmap) }.getOrDefault(bitmap to 0)
                if (turns != 0) {
                    val rescued = detect(upright)
                    if (recognitionScore(rescued) > recognitionScore(detected) * 1.10) {
                        bitmap = upright; detected = rescued
                    }
                }
            }
        }
        val slope = pageSlope(detected)
        val lines = if (engine == LocalOCREngine.ppocrV5) {
            PPOCRPageRecognition.lines(context, bitmap, detected)
        } else {
            detected.map { OCRTextLine(it.text, storedBox(it), it.confidence) }
        }
        val deskewed = lines.map { it.copy(box = it.box.offsetBy(0.0, -slope * (it.box.midX - 0.5))) }
        return OCRPageAnalysis(
            lines = deskewed,
            text = OCRParagraphFormatter.format(deskewed),
            rawText = OCRParagraphFormatter.rawText(deskewed),
            visualFingerprint = fingerprint(bitmap),
            firstParagraphEnd = OCRParagraphFormatter.firstParagraphEnd(deskewed),
            imageWidth = bitmap.width, imageHeight = bitmap.height,
        )
    }

    /** Vision-style bounding box (bottom-left origin), trimmed to the line's edge height. */
    fun storedBox(line: DetectedLine): NRect {
        val xs = line.corners.map { it[0] }; val ys = line.corners.map { it[1] }
        val minX = xs.min(); val maxX = xs.max(); val minYTop = ys.min(); val maxYTop = ys.max()
        val original = NRect(minX, 1 - maxYTop, maxX - minX, maxYTop - minYTop)
        val c = line.corners
        val edgeHeight = (hypot(c[0][0] - c[3][0], c[0][1] - c[3][1]) + hypot(c[1][0] - c[2][0], c[1][1] - c[2][1])) / 2
        val height = max(original.h * 0.45, min(original.h, edgeHeight))
        return NRect(original.minX, original.midY - height / 2, original.w, height)
    }

    private fun pageSlope(lines: List<DetectedLine>): Double {
        val slopes = lines.mapNotNull { line ->
            val bl = line.corners[3]; val br = line.corners[2]
            val dx = br[0] - bl[0]
            if (dx <= 0.12) return@mapNotNull null
            // Bottom-left origin: y grows upward.
            val slope = ((1 - br[1]) - (1 - bl[1])) / dx
            if (abs(slope) < 0.20) slope else null
        }
        return if (slopes.size >= 3) medianD(slopes) else 0.0
    }

    fun fingerprint(bitmap: Bitmap): List<Int> {
        val mat = Mat()
        Utils.bitmapToMat(bitmap, mat)
        val gray = Mat()
        Imgproc.cvtColor(mat, gray, Imgproc.COLOR_RGBA2GRAY)
        val small = Mat()
        Imgproc.resize(gray, small, Size(32.0, 32.0), 0.0, 0.0, Imgproc.INTER_AREA)
        val bytes = ByteArray(32 * 32)
        small.get(0, 0, bytes)
        mat.release(); gray.release(); small.release()
        return bytes.map { it.toInt() and 0xFF }
    }

    /** Text of the first lines of a small live frame; used only for the 8-character opening check. */
    fun liveOpening(bitmap: Bitmap): String? {
        val text = runCatching { mlkit(bitmap) }.getOrNull() ?: return null
        val lines = text.textBlocks.flatMap { it.lines }.filter {
            val b = it.boundingBox ?: return@filter false
            b.height() >= bitmap.height * 0.014
        }.sortedWith { a, b ->
            val ay = a.boundingBox!!.top; val by = b.boundingBox!!.top
            if (abs(ay - by) > bitmap.height * 0.025) ay.compareTo(by) else a.boundingBox!!.left.compareTo(b.boundingBox!!.left)
        }
        val joined = lines.take(12).joinToString("") { it.text }
        return joined.ifEmpty { null }
    }

    /** Normalized text-line boxes of a small live frame (geometry only). */
    fun liveTextBoxes(bitmap: Bitmap): List<cn.juanye.pageflow.scan.Box> {
        val text = runCatching { mlkit(bitmap) }.getOrNull() ?: return emptyList()
        val w = bitmap.width.toDouble(); val h = bitmap.height.toDouble()
        return text.textBlocks.flatMap { it.lines }.mapNotNull { line ->
            val b = line.boundingBox ?: return@mapNotNull null
            cn.juanye.pageflow.scan.Box(b.left / w, b.top / h, b.right / w, b.bottom / h)
        }
    }

    // ---------- Shared OpenCV helpers ----------

    fun bitmapToBgr(bitmap: Bitmap): Mat {
        val rgba = Mat()
        Utils.bitmapToMat(bitmap, rgba)
        val bgr = Mat()
        Imgproc.cvtColor(rgba, bgr, Imgproc.COLOR_RGBA2BGR)
        rgba.release()
        return bgr
    }

    /** Perspective crop. Points are pixel coordinates in TL, TR, BR, BL order. */
    fun warp(src: Mat, pts: List<DoubleArray>, outW: Int, outH: Int): Mat {
        val from = MatOfPoint2f(*pts.map { org.opencv.core.Point(it[0], it[1]) }.toTypedArray())
        val to = MatOfPoint2f(
            org.opencv.core.Point(0.0, 0.0), org.opencv.core.Point(outW.toDouble(), 0.0),
            org.opencv.core.Point(outW.toDouble(), outH.toDouble()), org.opencv.core.Point(0.0, outH.toDouble()))
        val m = Imgproc.getPerspectiveTransform(from, to)
        val out = Mat(outH, outW, CvType.CV_8UC3)
        Imgproc.warpPerspective(src, out, m, Size(outW.toDouble(), outH.toDouble()), Imgproc.INTER_CUBIC,
            org.opencv.core.Core.BORDER_REPLICATE)
        m.release(); from.release(); to.release()
        return out
    }
}

/** Port of PPOCRPageRecognition.swift: ML Kit proposes geometry, the bundled models read the wording. */
object PPOCRPageRecognition {
    fun lines(context: Context, bitmap: Bitmap, detected: List<DetectedLine>): List<OCRTextLine> {
        if (detected.isEmpty()) return emptyList()
        val recognizer = PPOCRRecognizer.shared(context)
        val bgr = TextRecognition.bitmapToBgr(bitmap)
        val W = bitmap.width.toDouble(); val H = bitmap.height.toDouble()
        val result = mutableListOf<OCRTextLine>()
        try {
            for (line in detected) {
                val c = line.corners.map { doubleArrayOf(it[0] * W, it[1] * H) }
                val ranges = chunkRanges(line.symbolTexts)
                val canSplit = ranges.size > 1 && line.symbolSpans.size == line.symbolTexts.size
                val pieces: List<Pair<Double, Double>> = if (canSplit) ranges.map { r ->
                    line.symbolSpans[r.first].first to line.symbolSpans[r.last].second
                } else listOf(0.0 to 1.0)
                var text = ""
                var confidence = 1f
                for ((index, piece) in pieces.withIndex()) {
                    val quad = subQuad(c, piece.first, piece.second)
                    val crop = rectifiedCrop(bgr, quad, W, H) ?: continue
                    val value = try { recognizer.recognize(crop) } finally { crop.release() }
                    val wording = value.text.trim()
                    if (wording.isEmpty()) continue
                    text += wording
                    confidence = min(confidence, value.confidence)
                    if (canSplit && index < pieces.size - 1 && line.symbolTexts[ranges[index].last].endsWith(" ")) text += " "
                }
                if (text.isEmpty()) continue
                if (charCount(line.text) > 22 && !canSplit) confidence = min(confidence, 0.74f)
                result.add(OCRTextLine(text, TextRecognition.storedBox(line), confidence))
            }
        } finally {
            bgr.release()
        }
        return result
    }

    /** Keep word boundaries when possible; at most 22 symbols per recognition crop. */
    fun chunkRanges(symbols: List<String>, maximum: Int = 22): List<IntRange> {
        val result = mutableListOf<IntRange>()
        var start = 0
        while (start < symbols.size) {
            var end = min(symbols.size, start + maximum)
            if (end < symbols.size) {
                val minimum = start + maximum / 2
                var boundary = end
                while (boundary > minimum) {
                    if (symbols[boundary - 1].endsWith(" ")) { end = boundary; break }
                    boundary--
                }
            }
            result.add(start until end)
            start = end
        }
        return result
    }

    private fun lerp(a: DoubleArray, b: DoubleArray, t: Double) = doubleArrayOf(a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t)

    private fun subQuad(c: List<DoubleArray>, f0: Double, f1: Double): List<DoubleArray> {
        if (f0 <= 0.0 && f1 >= 1.0) return c
        // Small overlap so a glyph cut by an imprecise symbol box is still complete.
        val a = (f0 - 0.004).coerceAtLeast(0.0); val b = (f1 + 0.004).coerceAtMost(1.0)
        return listOf(lerp(c[0], c[1], a), lerp(c[0], c[1], b), lerp(c[3], c[2], b), lerp(c[3], c[2], a))
    }

    private fun rectifiedCrop(bgr: Mat, q: List<DoubleArray>, W: Double, H: Double): Mat? {
        val tl = q[0]; val tr = q[1]; val br = q[2]; val bl = q[3]
        val hx = ((tr[0] - tl[0]) + (br[0] - bl[0])) / 2; val hy = ((tr[1] - tl[1]) + (br[1] - bl[1])) / 2
        val vx = ((bl[0] - tl[0]) + (br[0] - tr[0])) / 2; val vy = ((bl[1] - tl[1]) + (br[1] - tr[1])) / 2
        val hl = hypot(hx, hy); val vl = hypot(vx, vy)
        if (hl < 2 || vl < 2) return null
        val hp = min(0.015, 2 / max(1.0, hl)); val vp = min(0.10, 3 / max(1.0, vl))
        fun e(p: DoubleArray, sx: Int, sy: Int) = doubleArrayOf(
            (p[0] + hx * sx * hp + vx * sy * vp).coerceIn(0.0, W),
            (p[1] + hy * sx * hp + vy * sy * vp).coerceIn(0.0, H))
        val pts = listOf(e(tl, -1, -1), e(tr, 1, -1), e(br, 1, 1), e(bl, -1, 1))
        val outW = max(2, hypot(pts[1][0] - pts[0][0], pts[1][1] - pts[0][1]).roundToInt())
        val outH = max(2, hypot(pts[3][0] - pts[0][0], pts[3][1] - pts[0][1]).roundToInt())
        return TextRecognition.warp(bgr, pts, outW, outH)
    }
}
