package cn.juanye.pageflow.image

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import cn.juanye.pageflow.model.PageImageFilter
import cn.juanye.pageflow.model.PagePoint
import cn.juanye.pageflow.model.ScanLibraryException
import cn.juanye.pageflow.ocr.TextRecognition
import org.opencv.android.Utils
import org.opencv.core.Core
import org.opencv.core.CvType
import org.opencv.core.Mat
import org.opencv.core.Scalar
import org.opencv.core.Size
import org.opencv.imgproc.Imgproc
import java.io.File
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sqrt

/** Port of PageImageProcessor.swift. */
object PageImageProcessor {
    class PreparedPage(val image: Bitmap, val cornersInInput: List<PagePoint>)

    fun prepareWithRegions(image: Bitmap, splitSpread: Boolean): List<PreparedPage> {
        val (upright, turns) = TextRecognition.captureUprightResult(image)
        val w = upright.width.toDouble(); val h = upright.height.toDouble()
        fun inputCorners(x0: Int, y0: Int, x1: Int, y1: Int) = listOf(
            doubleArrayOf(x0 / w, y0 / h), doubleArrayOf(x1 / w, y0 / h),
            doubleArrayOf(x1 / w, y1 / h), doubleArrayOf(x0 / w, y1 / h),
        ).map { unrotatedPoint(it[0], it[1], turns) }
        if (!splitSpread || w / h <= 1.12) {
            return listOf(PreparedPage(upright, inputCorners(0, 0, upright.width, upright.height)))
        }
        val gutter = gutterPosition(upright) ?: (upright.width / 2)
        val x = max(1, min(upright.width - 1, gutter))
        return listOf(
            PreparedPage(Bitmap.createBitmap(upright, 0, 0, x, upright.height), inputCorners(0, 0, x, upright.height)),
            PreparedPage(Bitmap.createBitmap(upright, x, 0, upright.width - x, upright.height), inputCorners(x, 0, upright.width, upright.height)),
        )
    }

    fun unrotatedPoint(x: Double, y: Double, clockwiseQuarterTurns: Int): PagePoint = when (((clockwiseQuarterTurns % 4) + 4) % 4) {
        1 -> PagePoint(y, 1 - x)
        2 -> PagePoint(1 - x, 1 - y)
        3 -> PagePoint(1 - y, x)
        else -> PagePoint(x, y)
    }

    /** Projective mapping from the rectified green crop back to the original photo. */
    fun sourceCorners(points: List<PagePoint>, quad: List<PagePoint>): List<PagePoint> {
        if (quad.size != 4) return emptyList()
        val p0 = quad[0]; val p1 = quad[1]; val p2 = quad[2]; val p3 = quad[3]
        val dx1 = p1.x - p2.x; val dx2 = p3.x - p2.x
        val dy1 = p1.y - p2.y; val dy2 = p3.y - p2.y
        val dx3 = p0.x - p1.x + p2.x - p3.x
        val dy3 = p0.y - p1.y + p2.y - p3.y
        val det = dx1 * dy2 - dx2 * dy1
        val g: Double; val hh: Double
        if (abs(dx3) < 1e-10 && abs(dy3) < 1e-10) { g = 0.0; hh = 0.0 } else {
            if (abs(det) <= 1e-10) return emptyList()
            g = (dx3 * dy2 - dx2 * dy3) / det
            hh = (dx1 * dy3 - dx3 * dy1) / det
        }
        val a = p1.x - p0.x + g * p1.x
        val b = p3.x - p0.x + hh * p3.x
        val d = p1.y - p0.y + g * p1.y
        val e = p3.y - p0.y + hh * p3.y
        return points.map { p ->
            val div = g * p.x + hh * p.y + 1
            if (!div.isFinite() || abs(div) <= 1e-10) return emptyList()
            val x = (a * p.x + b * p.y + p0.x) / div
            val y = (d * p.x + e * p.y + p0.y) / div
            if (!x.isFinite() || !y.isFinite()) return emptyList()
            PagePoint(x.coerceIn(0.0, 1.0), y.coerceIn(0.0, 1.0))
        }
    }

    private fun gutterPosition(bitmap: Bitmap): Int? {
        val width = 256; val height = 128
        val small = Bitmap.createScaledBitmap(bitmap, width, height, true)
        val px = IntArray(width * height); small.getPixels(px, 0, width, 0, 0, width, height)
        if (small !== bitmap) small.recycle()
        val samples = IntArray(px.size) { val c = px[it]; ((c shr 16 and 0xFF) * 77 + (c shr 8 and 0xFF) * 150 + (c and 0xFF) * 29) shr 8 }
        val fraction = gutterFraction(samples, width, height) ?: return null
        return max(1, min(bitmap.width - 1, (fraction * bitmap.width).toInt()))
    }

    fun gutterFraction(s: IntArray, width: Int, height: Int): Double? {
        if (width <= 32 || height <= 32 || s.size != width * height) return null
        val firstRow = max(8, height / 8); val lastRow = min(height - 8, height * 7 / 8)
        val firstCol = max(8, width * 28 / 100); val lastCol = min(width - 8, width * 72 / 100)
        if (firstCol > lastCol || firstRow >= lastRow) return null
        fun avg(x: Int, y: Int, r: Int): Double {
            var t = 0.0; var n = 0
            for (o in -r..r) { val c = x + o; if (c < 0 || c >= width) continue; t += s[y * width + c]; n++ }
            return t / max(1, n)
        }
        var winner: Int? = null
        var best = 0.0
        val center = width / 2.0
        val rowCount = lastRow - firstRow
        for (x in firstCol..lastCol) {
            var strong = 0; var moderate = 0; var score = 0.0
            for (y in firstRow until lastRow) {
                val shoulders = (avg(x - 14, y, 2) + avg(x + 14, y, 2)) / 2
                val diff = shoulders - avg(x, y, 1)
                if (diff > 10) strong++
                if (diff > 4) moderate++
                score += max(0.0, diff)
            }
            if (strong < (rowCount * 0.34).toInt() || moderate < (rowCount * 0.58).toInt()) continue
            val candidate = score + strong * 3.0 + moderate - abs(x - center) * 0.04
            if (candidate > best) { best = candidate; winner = x }
        }
        return winner?.let { (it + 0.5) / width }
    }
}

/** Port of ImageEditProcessing.swift. */
object ImageEditProcessing {
    fun validCorners(p: List<PagePoint>): Boolean {
        if (p.size != 4 || p.any { !it.x.isFinite() || !it.y.isFinite() || it.x !in 0.0..1.0 || it.y !in 0.0..1.0 }) return false
        val signs = ArrayList<Double>(); var twice = 0.0
        for (i in 0 until 4) {
            val a = p[i]; val b = p[(i + 1) % 4]; val c = p[(i + 2) % 4]
            signs.add((b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x))
            twice += a.x * b.y - b.x * a.y
        }
        return abs(twice) >= 0.004 && (signs.all { it > 0.00001 } || signs.all { it < -0.00001 })
    }

    fun decodeSampled(file: File, maximumSide: Int): Bitmap? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.path, bounds)
        if (bounds.outWidth <= 0) return null
        var sample = 1
        while (max(bounds.outWidth, bounds.outHeight) / (sample * 2) >= maximumSide) sample *= 2
        return BitmapFactory.decodeFile(file.path, BitmapFactory.Options().apply { inSampleSize = sample })
    }

    fun render(source: File, corners: List<PagePoint>, quarterTurns: Int, filter: PageImageFilter, maximumPixels: Double = 20_000_000.0): Bitmap {
        if (!validCorners(corners)) throw ScanLibraryException("无法保存这张扫描图像。")
        val bitmap = BitmapFactory.decodeFile(source.path) ?: throw ScanLibraryException("无法保存这张扫描图像。")
        val W = bitmap.width.toDouble(); val H = bitmap.height.toDouble()
        val pts = corners.map { doubleArrayOf(it.x * W, it.y * H) }
        var outW = ((hypot(pts[1][0] - pts[0][0], pts[1][1] - pts[0][1]) + hypot(pts[2][0] - pts[3][0], pts[2][1] - pts[3][1])) / 2)
        var outH = ((hypot(pts[3][0] - pts[0][0], pts[3][1] - pts[0][1]) + hypot(pts[2][0] - pts[1][0], pts[2][1] - pts[1][1])) / 2)
        val scale = min(1.0, sqrt(maximumPixels / (outW * outH)))
        outW *= scale; outH *= scale
        val bgr = TextRecognition.bitmapToBgr(bitmap); bitmap.recycle()
        var mat = TextRecognition.warp(bgr, pts, max(2, outW.roundToInt()), max(2, outH.roundToInt())); bgr.release()
        val turns = ((quarterTurns % 4) + 4) % 4
        if (turns != 0) {
            val r = Mat()
            Core.rotate(mat, r, when (turns) { 1 -> Core.ROTATE_90_CLOCKWISE; 2 -> Core.ROTATE_180; else -> Core.ROTATE_90_COUNTERCLOCKWISE })
            mat.release(); mat = r
        }
        val filtered = applyFilter(mat, filter); if (filtered !== mat) mat.release()
        val rgba = Mat(); Imgproc.cvtColor(filtered, rgba, if (filtered.channels() == 1) Imgproc.COLOR_GRAY2RGBA else Imgproc.COLOR_BGR2RGBA)
        filtered.release()
        val out = Bitmap.createBitmap(rgba.cols(), rgba.rows(), Bitmap.Config.ARGB_8888)
        Utils.matToBitmap(rgba, out); rgba.release()
        return out
    }

    private fun applyFilter(bgr: Mat, filter: PageImageFilter): Mat = when (filter) {
        PageImageFilter.original -> bgr
        PageImageFilter.grayscale -> Mat().also { Imgproc.cvtColor(bgr, it, Imgproc.COLOR_BGR2GRAY) }
        PageImageFilter.blackAndWhite -> {
            val gray = Mat(); Imgproc.cvtColor(bgr, gray, Imgproc.COLOR_BGR2GRAY)
            // Contrast 1.8 around mid-gray, like CIColorControls.
            val out = Mat(); gray.convertTo(out, CvType.CV_8UC1, 1.8, -0.8 * 127.5); gray.release(); out
        }
        PageImageFilter.enhanced -> {
            // Even out illumination (paper-white normalization), then a light contrast lift.
            val lab = Mat(); Imgproc.cvtColor(bgr, lab, Imgproc.COLOR_BGR2Lab)
            val channels = ArrayList<Mat>(); Core.split(lab, channels)
            val l = channels[0]
            val background = Mat()
            val k = max(15.0, (min(l.cols(), l.rows()) / 12).toDouble()).let { if (it.toInt() % 2 == 0) it + 1 else it }
            Imgproc.morphologyEx(l, background, Imgproc.MORPH_CLOSE, Imgproc.getStructuringElement(Imgproc.MORPH_RECT, Size(9.0, 9.0)))
            Imgproc.GaussianBlur(background, background, Size(k, k), 0.0)
            val lf = Mat(); l.convertTo(lf, CvType.CV_32F)
            val bf = Mat(); background.convertTo(bf, CvType.CV_32F)
            Core.add(bf, Scalar(1.0), bf)
            Core.divide(lf, bf, lf, 255.0)
            val normalized = Mat()
            lf.convertTo(normalized, CvType.CV_8U)
            Core.addWeighted(normalized, 0.82, l, 0.18, 0.0, l)
            normalized.release()
            l.convertTo(l, CvType.CV_8U, 1.14, 0.018 * 255 - 0.14 * 127.5)
            val softened = Mat()
            Imgproc.GaussianBlur(l, softened, Size(0.0, 0.0), 1.0)
            Core.addWeighted(l, 1.45, softened, -0.45, 0.0, l)
            softened.release()
            Core.merge(channels, lab)
            val out = Mat(); Imgproc.cvtColor(lab, out, Imgproc.COLOR_Lab2BGR)
            val hsv = Mat(); Imgproc.cvtColor(out, hsv, Imgproc.COLOR_BGR2HSV)
            val hsvChannels = ArrayList<Mat>(); Core.split(hsv, hsvChannels)
            hsvChannels[1].convertTo(hsvChannels[1], CvType.CV_8U, 1.08)
            Core.merge(hsvChannels, hsv); Imgproc.cvtColor(hsv, out, Imgproc.COLOR_HSV2BGR)
            hsvChannels.forEach { it.release() }; hsv.release()
            lab.release(); background.release(); lf.release(); bf.release(); channels.forEach { it.release() }
            out
        }
    }
}
