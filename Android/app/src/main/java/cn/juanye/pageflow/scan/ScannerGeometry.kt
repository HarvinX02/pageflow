package cn.juanye.pageflow.scan

import org.opencv.core.Mat
import org.opencv.core.MatOfInt
import org.opencv.core.MatOfPoint
import org.opencv.core.MatOfPoint2f
import org.opencv.core.Size
import org.opencv.imgproc.Imgproc
import kotlin.math.abs
import kotlin.math.acos
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

/** Axis-aligned normalized box, top-left origin. */
data class Box(val minX: Double, val minY: Double, val maxX: Double, val maxY: Double) {
    val width get() = maxX - minX
    val height get() = maxY - minY
    val midX get() = (minX + maxX) / 2
    val area get() = width * height
    fun inset(dx: Double, dy: Double) = Box(minX + dx, minY + dy, maxX - dx, maxY - dy)
    fun contains(p: P2) = p.x >= minX && p.x <= maxX && p.y >= minY && p.y <= maxY
}

class Quad(val corners: List<P2>) {
    val box = Box(corners.minOf { it.x }, corners.minOf { it.y }, corners.maxOf { it.x }, corners.maxOf { it.y })
    val topLeft get() = corners[0]
    val topRight get() = corners[1]
    val bottomRight get() = corners[2]
    val bottomLeft get() = corners[3]
}

/** Upright 8-bit luminance frame (row-major), used by every live-analysis step. */
class LumaFrame(val width: Int, val height: Int, val data: ByteArray) {
    fun at(x: Int, y: Int) = data[y * width + x].toInt() and 0xFF

    /** 3x3 average at a normalized point. */
    fun sample(p: P2): Int {
        val x = min(max((p.x * (width - 1)).toInt(), 1), width - 2)
        val y = min(max((p.y * (height - 1)).toInt(), 1), height - 2)
        var total = 0
        for (dy in -1..1) for (dx in -1..1) total += at(x + dx, y + dy)
        return total / 9
    }
}

object ScannerPageFingerprint {
    private fun blend(a: P2, b: P2, f: Double) = P2(a.x + (b.x - a.x) * f, a.y + (b.y - a.y) * f)

    /** 24 x 32 cell-averaged grid in page-relative coordinates. */
    fun sample(corners: List<P2>, frame: LumaFrame): IntArray? {
        if (corners.size != 4 || frame.width < 3 || frame.height < 3) return null
        val result = IntArray(24 * 32)
        var k = 0
        for (row in 0 until 32) for (column in 0 until 24) {
            var total = 0
            for (sy in 0 until 8) for (sx in 0 until 8) {
                val u = (column + (sx + 0.5) / 8) / 24 * 0.90 + 0.05
                val v = (row + (sy + 0.5) / 8) / 32 * 0.90 + 0.05
                val top = blend(corners[0], corners[1], u)
                val bottom = blend(corners[3], corners[2], u)
                total += frame.sample(blend(top, bottom, v))
            }
            result[k++] = total / 64
        }
        return result
    }
}

object ScannerVisualPageDetector {
    fun hasStructuredContent(s: IntArray, width: Int = 24, height: Int = 32): Boolean {
        if (width < 6 || height < 8 || s.size != width * height) return false
        val fc = max(1, width / 10); val lc = min(width - 2, width * 9 / 10)
        val fr = max(1, height / 10); val lr = min(height - 2, height * 9 / 10)
        val values = ArrayList<Double>()
        for (r in fr..lr) for (c in fc..lc) values.add(s[r * width + c].toDouble())
        val mean = values.average()
        val contrast = sqrt(values.sumOf { (it - mean) * (it - mean) } / values.size)
        var transitions = 0; var comparisons = 0; var dark = 0
        for (r in fr..lr) for (c in fc..lc) {
            val v = s[r * width + c].toDouble()
            if (v < mean - 14) dark++
            if (c < lc) { comparisons++; if (abs(v - s[r * width + c + 1]) >= 12) transitions++ }
            if (r < lr) { comparisons++; if (abs(v - s[(r + 1) * width + c]) >= 12) transitions++ }
        }
        val tr = transitions.toDouble() / max(1, comparisons)
        val dr = dark.toDouble() / values.size
        return (contrast >= 8 && tr >= 0.015 && dr >= 0.005) || (contrast >= 15 && tr >= 0.01)
    }
}

object ScannerCropGeometry {
    private fun blend(a: P2, b: P2, f: Double) = P2(a.x + (b.x - a.x) * f, a.y + (b.y - a.y) * f)

    fun singleLeaf(c: List<P2>, gutter: Double, aim: P2 = P2(0.5, 0.5)): List<P2>? {
        if (c.size != 4 || gutter <= 0.2 || gutter >= 0.8) return null
        val left = blend(c[0], c[3], 0.5); val right = blend(c[1], c[2], 0.5)
        if (right.x - left.x <= 0.1) return null
        val aimed = (aim.x - left.x) / (right.x - left.x)
        if (aimed < 0 || aimed > 1 || abs(aimed - gutter) <= 0.065) return null
        val cut = min(0.97, max(0.03, gutter + if (aimed < gutter) -0.015 else 0.015))
        val top = blend(c[0], c[1], cut); val bottom = blend(c[3], c[2], cut)
        return if (aimed < gutter) listOf(c[0], top, bottom, c[3]) else listOf(top, c[1], c[2], bottom)
    }

    fun singlePageRegion(c: List<P2>, gutter: Double?, aim: P2 = P2(0.5, 0.5)): List<P2>? {
        if (c.size != 4) return null
        if (gutter == null) return c
        return singleLeaf(c, gutter, aim)
    }

    /** Continuous dark binding in the 24 x 32 grid. */
    fun bindingFraction(s: IntArray): Double? {
        if (s.size != 24 * 32) return null
        var winner: Int? = null
        var best = 15.0
        for (column in 6..17) {
            var strong = 0; var score = 0.0
            for (row in 4 until 28) {
                val v = s[row * 24 + column].toDouble()
                val shoulders = (s[row * 24 + column - 3] + s[row * 24 + column + 3]) / 2.0
                val d = shoulders - v
                if (d > 14) strong++
                score += d / 24
            }
            if (strong >= 17 && score > best) { winner = column; best = score }
        }
        return winner?.let { (it + 0.5) / 24 * 0.90 + 0.05 }
    }
}

/**
 * Replacement for VNDetectRectanglesRequest: edge + brightness contours approximated to
 * convex quadrilaterals with near-right angles. Returns up to [maximum] quads, largest first.
 */
object PageDetector {
    fun detect(frame: LumaFrame, minimumSize: Double, maximum: Int = 8): List<Quad> {
        val gray = Mat(frame.height, frame.width, org.opencv.core.CvType.CV_8UC1)
        gray.put(0, 0, frame.data)
        val blurred = Mat()
        Imgproc.GaussianBlur(gray, blurred, Size(5.0, 5.0), 0.0)
        val candidates = ArrayList<Pair<Quad, Double>>()

        // Pass 1: edges.
        val histogram = IntArray(256)
        for (b in frame.data) histogram[b.toInt() and 0xFF]++
        var median = 0.0
        run { var acc = 0; for (i in 0 until 256) { acc += histogram[i]; if (acc * 2 >= frame.data.size) { median = i.toDouble(); return@run } } }
        val edges = Mat()
        Imgproc.Canny(blurred, edges, max(10.0, 0.5 * median), min(255.0, max(40.0, 1.2 * median)))
        Imgproc.dilate(edges, edges, Imgproc.getStructuringElement(Imgproc.MORPH_RECT, Size(3.0, 3.0)))
        collect(edges, frame, minimumSize, candidates)

        // Pass 2: bright paper against a darker background.
        val binary = Mat()
        Imgproc.threshold(blurred, binary, 0.0, 255.0, Imgproc.THRESH_BINARY or Imgproc.THRESH_OTSU)
        Imgproc.morphologyEx(binary, binary, Imgproc.MORPH_CLOSE,
            Imgproc.getStructuringElement(Imgproc.MORPH_RECT, Size(7.0, 7.0)))
        collect(binary, frame, minimumSize, candidates)

        gray.release(); blurred.release(); edges.release(); binary.release()

        val result = ArrayList<Quad>()
        for ((quad, _) in candidates.sortedByDescending { it.second }) {
            if (result.any { overlapRatio(it.box, quad.box) > 0.9 }) continue
            result.add(quad)
            if (result.size >= maximum) break
        }
        return result
    }

    private fun overlapRatio(a: Box, b: Box): Double {
        val w = min(a.maxX, b.maxX) - max(a.minX, b.minX)
        val h = min(a.maxY, b.maxY) - max(a.minY, b.minY)
        if (w <= 0 || h <= 0) return 0.0
        return w * h / max(a.area, b.area)
    }

    private fun collect(binary: Mat, frame: LumaFrame, minimumSize: Double, out: MutableList<Pair<Quad, Double>>) {
        val contours = ArrayList<MatOfPoint>()
        val hierarchy = Mat()
        Imgproc.findContours(binary, contours, hierarchy, Imgproc.RETR_LIST, Imgproc.CHAIN_APPROX_SIMPLE)
        hierarchy.release()
        val W = frame.width.toDouble(); val H = frame.height.toDouble()
        val minSide = minimumSize * min(W, H)
        for (contour in contours) {
            val area = Imgproc.contourArea(contour)
            if (area < minSide * minSide * 0.8) { contour.release(); continue }
            val hullIdx = MatOfInt()
            Imgproc.convexHull(contour, hullIdx)
            val pts = contour.toArray()
            val hull = MatOfPoint2f(*hullIdx.toArray().map { pts[it] }.toTypedArray())
            val perimeter = Imgproc.arcLength(hull, true)
            val approx = MatOfPoint2f()
            var quad: Array<org.opencv.core.Point>? = null
            for (eps in doubleArrayOf(0.02, 0.035, 0.05)) {
                Imgproc.approxPolyDP(hull, approx, eps * perimeter, true)
                if (approx.total() == 4L) { quad = approx.toArray(); break }
            }
            hullIdx.release(); hull.release(); approx.release(); contour.release()
            val q = quad ?: continue
            if (!Imgproc.isContourConvex(MatOfPoint(*q))) continue
            if (!anglesOk(q)) continue
            val ordered = order(q.map { P2(it.x / W, it.y / H) })
            val bw = (ordered.maxOf { it.x } - ordered.minOf { it.x }) * W
            val bh = (ordered.maxOf { it.y } - ordered.minOf { it.y }) * H
            if (min(bw, bh) < minSide) continue
            // Reject the frame border itself.
            if (ordered.all { it.x < 0.01 || it.x > 0.99 || it.y < 0.01 || it.y > 0.99 }) continue
            val polyArea = AutoCaptureGate.pageArea(ordered)
            if (min(bw, bh) / max(1.0, max(bw, bh)) < 0.25) continue
            out.add(Quad(ordered) to polyArea)
        }
    }

    private fun anglesOk(q: Array<org.opencv.core.Point>): Boolean {
        for (i in 0 until 4) {
            val a = q[(i + 3) % 4]; val b = q[i]; val c = q[(i + 1) % 4]
            val v1x = a.x - b.x; val v1y = a.y - b.y; val v2x = c.x - b.x; val v2y = c.y - b.y
            val d = hypot(v1x, v1y) * hypot(v2x, v2y)
            if (d <= 0) return false
            val angle = Math.toDegrees(acos(((v1x * v2x + v1y * v2y) / d).coerceIn(-1.0, 1.0)))
            if (abs(angle - 90) > 30) return false
        }
        return true
    }

    /** TL, TR, BR, BL in top-left normalized coordinates. */
    fun order(p: List<P2>): List<P2> {
        val tl = p.minBy { it.x + it.y }
        val br = p.maxBy { it.x + it.y }
        val tr = p.minBy { it.y - it.x }
        val bl = p.maxBy { it.y - it.x }
        val set = setOf(tl, tr, br, bl)
        if (set.size == 4) return listOf(tl, tr, br, bl)
        // Degenerate (rotated ~45°): sort around the centroid.
        val cx = p.sumOf { it.x } / 4; val cy = p.sumOf { it.y } / 4
        val ring = p.sortedBy { kotlin.math.atan2(it.y - cy, it.x - cx) }
        val start = ring.indices.minBy { ring[it].x + ring[it].y }
        return List(4) { ring[(start + it) % 4] }
    }
}
