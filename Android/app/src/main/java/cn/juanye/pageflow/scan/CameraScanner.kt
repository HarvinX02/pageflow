package cn.juanye.pageflow.scan

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.SystemClock
import android.util.Size
import android.view.OrientationEventListener
import android.view.Surface
import androidx.camera.core.AspectRatio
import androidx.camera.core.Camera
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageCapture
import androidx.camera.core.ImageCaptureException
import androidx.camera.core.ImageProxy
import androidx.camera.core.Preview
import androidx.camera.core.resolutionselector.AspectRatioStrategy
import androidx.camera.core.resolutionselector.ResolutionSelector
import androidx.camera.core.resolutionselector.ResolutionStrategy
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.core.content.ContextCompat
import androidx.exifinterface.media.ExifInterface
import androidx.lifecycle.LifecycleOwner
import cn.juanye.pageflow.model.PagePoint
import cn.juanye.pageflow.ocr.TextRecognition
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.update
import org.opencv.android.Utils
import org.opencv.core.Core
import org.opencv.core.CvType
import org.opencv.core.Mat
import org.opencv.imgproc.Imgproc
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

enum class ScannerOrientationMode(val title: String) {
    automatic("自动方向"), portrait("固定竖屏"), landscapeLeft("固定横屏 · 左转"), landscapeRight("固定横屏 · 右转")
}

/** Original (upright JPEG), the perspective-corrected crop and the green corners in the original. */
class ScanCapturePayload(
    val originalJpeg: ByteArray,
    val croppedImage: Bitmap,
    /** Top-left origin, TL, TR, BR, BL. */
    val greenCorners: List<PagePoint>,
    val splitSpread: Boolean,
)

data class ScannerUiState(
    val statusText: String = "准备扫描",
    val isRunning: Boolean = false,
    val isCapturing: Boolean = false,
    /** Page outline in physical-upright normalized coordinates. */
    val outline: List<P2>? = null,
    /** Clockwise quarter turns from the portrait preview to the physical-upright frame. */
    val quarterTurns: Int = 0,
    val autoEnabled: Boolean = false,
    val scansSpread: Boolean = false,
    val orientationMode: ScannerOrientationMode = ScannerOrientationMode.automatic,
    /** Aspect (w / h) of the portrait analysis frame, for mapping the outline onto the preview. */
    val previewAspect: Double = 0.75,
)

class CameraScanner(private val context: Context) {
    private val _state = MutableStateFlow(ScannerUiState())
    val state: StateFlow<ScannerUiState> = _state

    var onCapture: ((ScanCapturePayload) -> Unit)? = null

    private val analysisExecutor = Executors.newSingleThreadExecutor()
    private val processingExecutor = Executors.newSingleThreadExecutor()
    private var camera: Camera? = null
    private var imageCapture: ImageCapture? = null
    private var provider: ProcessCameraProvider? = null
    private var orientationListener: OrientationEventListener? = null

    // ---- Analysis-thread state (only touched on analysisExecutor) ----
    private val gate = AutoCaptureGate()
    @Volatile private var autoEnabled = false
    @Volatile private var storageBusy = false
    @Volatile private var scansSpread = false
    @Volatile var documentScanEnabled = false
    @Volatile private var physicalTurns = 0
    @Volatile private var orientationMode = ScannerOrientationMode.automatic
    private var frameTurns = 0
    private var lastAnalyzed = Double.NEGATIVE_INFINITY
    private var lastLiveTextCheck = Double.NEGATIVE_INFINITY
    private var lastTextCheck = Double.NEGATIVE_INFINITY
    @Volatile private var lastLiveOpening: String? = null
    @Volatile private var textFallbackUntil = Double.NEGATIVE_INFINITY
    private val textProbeBusy = AtomicBoolean(false)
    private var missingRectangleFrames = 0
    private var lastOutcome: AutoCaptureGate.Outcome? = null
    private var lastReason: AutoCaptureGate.WaitingReason? = null
    private var lastHint: String? = null
    private var captureRegion: Region? = null
    private var lockedRegion: Region? = null
    private var lastDetected: AutoCaptureGate.Observation? = null
    private var detectionHint = "将书页放入取景框"
    @Volatile private var activeToken = 0L

    private class Region(val corners: List<P2>, val turns: Int, val timestamp: Double)

    private fun now() = SystemClock.elapsedRealtimeNanos() / 1e9

    // ---------------- Public control ----------------

    fun bind(owner: LifecycleOwner, previewView: PreviewView) {
        val future = ProcessCameraProvider.getInstance(context)
        future.addListener({
            val cameraProvider = future.get()
            provider = cameraProvider
            val selector = ResolutionSelector.Builder()
                .setAspectRatioStrategy(AspectRatioStrategy.RATIO_4_3_FALLBACK_AUTO_STRATEGY)
                .build()
            val preview = Preview.Builder().setResolutionSelector(selector).setTargetRotation(Surface.ROTATION_0).build()
            preview.setSurfaceProvider(previewView.surfaceProvider)
            val analysis = ImageAnalysis.Builder()
                .setResolutionSelector(ResolutionSelector.Builder()
                    .setAspectRatioStrategy(AspectRatioStrategy.RATIO_4_3_FALLBACK_AUTO_STRATEGY)
                    .setResolutionStrategy(ResolutionStrategy(Size(640, 480), ResolutionStrategy.FALLBACK_RULE_CLOSEST_HIGHER_THEN_LOWER))
                    .build())
                .setTargetRotation(Surface.ROTATION_0)
                .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
                .build()
            analysis.setAnalyzer(analysisExecutor) { image -> analyze(image) }
            val capture = ImageCapture.Builder()
                .setCaptureMode(ImageCapture.CAPTURE_MODE_MINIMIZE_LATENCY)
                .setResolutionSelector(ResolutionSelector.Builder()
                    .setAspectRatioStrategy(AspectRatioStrategy.RATIO_4_3_FALLBACK_AUTO_STRATEGY)
                    .setResolutionStrategy(ResolutionStrategy(Size(4032, 3024), ResolutionStrategy.FALLBACK_RULE_CLOSEST_LOWER_THEN_HIGHER))
                    .build())
                .setTargetRotation(Surface.ROTATION_0)
                .setJpegQuality(95)
                .build()
            imageCapture = capture
            try {
                cameraProvider.unbindAll()
                camera = cameraProvider.bindToLifecycle(owner, CameraSelector.DEFAULT_BACK_CAMERA, preview, analysis, capture)
                activeToken++
                analysisExecutor.execute { resetAnalysis(full = true) }
                _state.update { it.copy(isRunning = true, statusText = if (autoEnabled) "将书页放入取景框" else "扫描已暂停") }
            } catch (e: Exception) {
                _state.update { it.copy(isRunning = false, statusText = "无法配置相机：${e.message}") }
            }
        }, ContextCompat.getMainExecutor(context))
        startOrientation()
    }

    fun unbind() {
        activeToken++
        orientationListener?.disable()
        provider?.unbindAll()
        _state.update { it.copy(isRunning = false, outline = null, isCapturing = false) }
    }

    fun setAutoEnabled(enabled: Boolean) {
        autoEnabled = enabled
        _state.update { it.copy(autoEnabled = enabled) }
        analysisExecutor.execute {
            if (!enabled) {
                gate.pause(); captureRegion = null; lastDetected = null; lastLiveOpening = null; lastOutcome = null
                _state.update { it.copy(outline = null) }
            }
            status(if (storageBusy) "正在保存扫描页" else if (enabled) "将书页放入取景框" else "扫描已暂停")
        }
    }

    fun setStorageBusy(busy: Boolean) {
        if (storageBusy == busy) return
        storageBusy = busy
        analysisExecutor.execute {
            if (!busy) lastOutcome = null
            status(if (busy) "正在保存扫描页" else if (autoEnabled) "将书页放入取景框" else "自动扫描已暂停")
        }
    }

    fun setScansSpread(enabled: Boolean) {
        scansSpread = enabled
        _state.update { it.copy(scansSpread = enabled) }
        analysisExecutor.execute { resetAnalysis(full = true) }
    }

    fun setOrientationMode(mode: ScannerOrientationMode) {
        orientationMode = mode
        _state.update { it.copy(orientationMode = mode) }
        applyOrientation()
    }

    fun captureManually() {
        if (storageBusy) return
        analysisExecutor.execute {
            val region = captureRegion
            if (region == null || now() - region.timestamp >= 0.6) {
                status(if (scansSpread) "请先让绿框完整框住书页" else "请将取景中心对准书脊一侧的单页")
                return@execute
            }
            if (!gate.beginManualCapture(now())) {
                status("请稍候，每次扫描后至少间隔 1.5 秒")
                return@execute
            }
            status("正在扫描")
            requestPhoto(region)
        }
    }

    // ---------------- Orientation ----------------

    private var pendingTurns: Int? = null
    private var pendingSince = 0.0

    private fun startOrientation() {
        if (orientationListener != null) { orientationListener?.enable(); return }
        orientationListener = object : OrientationEventListener(context) {
            override fun onOrientationChanged(orientation: Int) {
                if (orientation == ORIENTATION_UNKNOWN) { pendingTurns = null; return }
                // Ignore diagonal readings; keep the last reliable direction.
                val nearest = ((orientation + 45) / 90) % 4
                val offset = kotlin.math.abs(orientation - nearest * 90).let { min(it, 360 - it) }
                if (offset > 30) { pendingTurns = null; return }
                if (nearest == physicalTurns) { pendingTurns = null; return }
                val t = now()
                if (pendingTurns != nearest) { pendingTurns = nearest; pendingSince = t; return }
                if (t - pendingSince < 0.25) return
                pendingTurns = null
                physicalTurns = nearest
                applyOrientation()
            }
        }.also { if (it.canDetectOrientation()) it.enable() }
    }

    private fun resolvedTurns(): Int = when (orientationMode) {
        ScannerOrientationMode.automatic -> if (physicalTurns == 2) 0 else physicalTurns
        ScannerOrientationMode.portrait -> 0
        // Home side on the right = top of the phone to the left = rotated counter-clockwise.
        ScannerOrientationMode.landscapeLeft -> 3
        ScannerOrientationMode.landscapeRight -> 1
    }

    private fun applyOrientation() {
        val turns = resolvedTurns()
        analysisExecutor.execute {
            // Freeze coordinates while a photo is in flight.
            if (lockedRegion != null) return@execute
            if (turns == frameTurns) return@execute
            frameTurns = turns
            gate.pause(); captureRegion = null; lastDetected = null
            lastTextCheck = Double.NEGATIVE_INFINITY; lastLiveTextCheck = Double.NEGATIVE_INFINITY
            lastLiveOpening = null; textFallbackUntil = Double.NEGATIVE_INFINITY
            missingRectangleFrames = 0; lastOutcome = null
            _state.update { it.copy(outline = null, quarterTurns = turns) }
        }
    }

    // ---------------- Analysis ----------------

    private fun resetAnalysis(full: Boolean) {
        if (full) gate.reset() else gate.pause()
        captureRegion = null; lastDetected = null; lockedRegion = null
        lastAnalyzed = Double.NEGATIVE_INFINITY
        lastTextCheck = Double.NEGATIVE_INFINITY; lastLiveTextCheck = Double.NEGATIVE_INFINITY
        lastLiveOpening = null; textFallbackUntil = Double.NEGATIVE_INFINITY
        missingRectangleFrames = 0; lastOutcome = null
        _state.update { it.copy(outline = null) }
    }

    private fun status(text: String) {
        if (_state.value.statusText != text) _state.update { it.copy(statusText = text) }
    }

    /** Copies the Y plane and rotates it into the physical-upright frame. */
    private fun uprightLuma(image: ImageProxy, extraTurns: Int): LumaFrame {
        val plane = image.planes[0]
        val w = image.width; val h = image.height
        val rowStride = plane.rowStride
        val buffer = plane.buffer
        val raw = ByteArray(w * h)
        if (rowStride == w) buffer.get(raw, 0, w * h)
        else for (y in 0 until h) { buffer.position(y * rowStride); buffer.get(raw, y * w, w) }
        val turns = ((image.imageInfo.rotationDegrees / 90 + extraTurns) % 4 + 4) % 4
        if (turns == 0) return LumaFrame(w, h, raw)
        val src = Mat(h, w, CvType.CV_8UC1); src.put(0, 0, raw)
        val dst = Mat()
        Core.rotate(src, dst, when (turns) { 1 -> Core.ROTATE_90_CLOCKWISE; 2 -> Core.ROTATE_180; else -> Core.ROTATE_90_COUNTERCLOCKWISE })
        val out = ByteArray(dst.cols() * dst.rows()); dst.get(0, 0, out)
        val frame = LumaFrame(dst.cols(), dst.rows(), out)
        src.release(); dst.release()
        return frame
    }

    private val fullFrame = listOf(P2(0.04, 0.04), P2(0.96, 0.04), P2(0.96, 0.96), P2(0.04, 0.96))

    private fun analyze(image: ImageProxy) {
        try {
            val token = activeToken
            val timestamp = now()
            if (timestamp - lastAnalyzed < (if (autoEnabled) 0.10 else 0.25)) return
            lastAnalyzed = timestamp
            val turns = frameTurns
            val portraitAspect = if (image.imageInfo.rotationDegrees % 180 == 0) image.width.toDouble() / image.height
                else image.height.toDouble() / image.width
            if (kotlin.math.abs(_state.value.previewAspect - portraitAspect) > 0.001) _state.update { it.copy(previewAspect = portraitAspect) }
            val frame = uprightLuma(image, turns)
            image.close()
            process(frame, timestamp, turns, token)
        } catch (e: Exception) {
            // A failed frame is retried on the next interval.
        } finally {
            runCatching { image.close() }
        }
    }

    private fun process(luma: LumaFrame, timestamp: Double, turns: Int, token: Long) {
        val aspect = luma.width.toDouble() / luma.height
        detectionHint = if (scansSpread) "未找到完整书页边界，请调整书本位置" else "未找到单页边界，请将取景中心对准目标纸页"
        val quads = PageDetector.detect(luma, if (scansSpread) 0.16 else 0.20)
        var frame: AutoCaptureGate.Observation? = null
        var detectedBoundary = false
        val selection = selectPage(quads, aspect, luma)
        if (selection != null) {
            val fp = ScannerPageFingerprint.sample(selection.first, luma)
            if (fp != null) {
                frame = AutoCaptureGate.Observation(timestamp, selection.first, fp)
                detectedBoundary = selection.second
            }
        }
        missingRectangleFrames = if (frame == null) missingRectangleFrames + 1 else 0
        if (frame == null && scansSpread) {
            if (missingRectangleFrames >= 2 && timestamp - lastTextCheck >= 0.9) {
                lastTextCheck = timestamp
                textProbe(luma, forFallback = true)
            }
            if (timestamp < textFallbackUntil) {
                ScannerPageFingerprint.sample(fullFrame, luma)?.let {
                    frame = AutoCaptureGate.Observation(timestamp, fullFrame, it)
                }
            }
        }
        // Brief rectangle dropouts must not restart a stable page's timer (220 ms, content-checked).
        val previous = lastDetected
        if (!detectedBoundary && previous != null && timestamp - previous.timestamp <= 0.22) {
            val fp = ScannerPageFingerprint.sample(previous.corners, luma)
            if (fp != null && AutoCaptureGate.fingerprintDistance(fp, previous.fingerprint) < 0.035) {
                frame = AutoCaptureGate.Observation(timestamp, previous.corners, fp)
            }
        }
        if (detectedBoundary) lastDetected = frame
        val current = frame
        if (!documentScanEnabled && current != null && timestamp - lastLiveTextCheck >= 0.35) {
            lastLiveTextCheck = timestamp
            textProbe(luma, forFallback = false)
        }
        current?.textOpening = lastLiveOpening

        captureRegion = current?.let { Region(it.corners, turns, timestamp) }
        val outline = lockedRegion?.corners ?: current?.corners
        _state.update { it.copy(outline = outline) }
        val outcome = gate.observe(current, autoEnabled && !storageBusy)
        if (outcome != lastOutcome || gate.waitingReason != lastReason || detectionHint != lastHint) {
            lastOutcome = outcome; lastReason = gate.waitingReason; lastHint = detectionHint
            val message = if (storageBusy) "正在保存扫描页" else when (gate.waitingReason) {
                AutoCaptureGate.WaitingReason.noPage -> detectionHint
                AutoCaptureGate.WaitingReason.pageTooSmall -> "书页在画面中偏小，请靠近一些"
                AutoCaptureGate.WaitingReason.cornersMoving -> "纸页边缘仍在移动，请短暂保持稳定"
                AutoCaptureGate.WaitingReason.contentsMoving -> "纸页内容仍在变化，请等翻页结束"
                AutoCaptureGate.WaitingReason.focusing -> "对焦时画面仍在变化，请保持距离；持续等待可点补扫"
                AutoCaptureGate.WaitingReason.stabilizing -> "已找到书页，正在确认稳定"
                AutoCaptureGate.WaitingReason.unchangedPage -> if (autoEnabled) "与上一页相同，请翻页；重复扫描可点补扫" else "扫描已暂停"
                AutoCaptureGate.WaitingReason.disabled -> "扫描已暂停，点击开始扫描"
                AutoCaptureGate.WaitingReason.capturing -> "正在扫描"
                AutoCaptureGate.WaitingReason.coolingDown -> "已扫描，1.5 秒间隔中，继续翻页"
            }
            status(message)
        }
        val region = captureRegion
        if (outcome == AutoCaptureGate.Outcome.captureNow && region != null && token == activeToken) requestPhoto(region)
    }

    /** Asynchronous ML Kit pass on the small live frame: 8-character opening + text-geometry fallback. */
    private fun textProbe(luma: LumaFrame, forFallback: Boolean) {
        if (!textProbeBusy.compareAndSet(false, true)) return
        val pixels = IntArray(luma.width * luma.height)
        for (i in pixels.indices) { val v = luma.data[i].toInt() and 0xFF; pixels[i] = (0xFF shl 24) or (v shl 16) or (v shl 8) or v }
        val bitmap = Bitmap.createBitmap(pixels, luma.width, luma.height, Bitmap.Config.ARGB_8888)
        processingExecutor.execute {
            try {
                if (forFallback) {
                    val boxes = TextRecognition.liveTextBoxes(bitmap)
                    val wide = boxes.filter { it.width >= 0.06 && it.height >= 0.008 }
                    val ok = wide.size >= 5 && (wide.maxOf { it.maxX } - wide.minOf { it.minX }) >= 0.25 &&
                        (wide.maxOf { it.maxY } - wide.minOf { it.minY }) >= 0.24
                    textFallbackUntil = if (ok) now() + 1.3 else Double.NEGATIVE_INFINITY
                } else {
                    lastLiveOpening = TextRecognition.liveOpening(bitmap)
                }
            } finally {
                textProbeBusy.set(false)
            }
        }
    }

    private fun selectPage(quads: List<Quad>, aspect: Double, luma: LumaFrame): Pair<List<P2>, Boolean>? {
        if (documentScanEnabled) {
            val paper = quads.filter { it.box.contains(P2(0.5, 0.5)) && it.box.area >= 0.12 }
                .maxByOrNull { it.box.area } ?: return null
            val corners = paper.corners
            val x0 = corners.minOf { it.x }; val x1 = corners.maxOf { it.x }
            val y0 = corners.minOf { it.y }; val y1 = corners.maxOf { it.y }
            val dx = (x1 - x0) * 0.03; val dy = (y1 - y0) * 0.03
            val left = (x0 - dx).coerceAtLeast(0.0); val right = (x1 + dx).coerceAtMost(1.0)
            val top = (y0 - dy).coerceAtLeast(0.0); val bottom = (y1 + dy).coerceAtMost(1.0)
            return listOf(P2(left, top), P2(right, top), P2(right, bottom), P2(left, bottom)) to true
        }
        fun visualFallback(): Pair<List<P2>, Boolean>? {
            val fp = ScannerPageFingerprint.sample(fullFrame, luma) ?: return null
            return if (ScannerVisualPageDetector.hasStructuredContent(fp)) fullFrame to false else null
        }
        if (quads.isEmpty()) {
            detectionHint = "未找到书页边界，正在寻找图案或符号页面"
            return visualFallback()
        }
        if (!scansSpread) {
            val center = P2(0.5, 0.5)
            val leaves = quads.filter {
                val b = it.box
                b.inset(b.width * 0.065, b.height * 0.04).contains(center) && b.width * aspect / b.height <= 1.15 && b.area >= 0.12
            }
            leaves.maxByOrNull { it.box.area }?.let { return it.corners to true }
            val book = quads.filter { it.box.contains(center) }.maxByOrNull { it.box.area }
            if (book != null) {
                val values = ScannerPageFingerprint.sample(book.corners, luma)
                val gutter = values?.let { ScannerCropGeometry.bindingFraction(it) }
                ScannerCropGeometry.singlePageRegion(book.corners, gutter)?.let { return it to true }
                detectionHint = "书脊位于取景中心，请将中心移向要扫描的一页"
                return visualFallback()
            }
            detectionHint = "已找到纸页，请将目标页移到取景中心"
            return visualFallback()
        }
        var bestPair: List<P2>? = null
        var bestScore = 0.0
        for (i in quads.indices) for (j in i + 1 until quads.size) {
            val pair = listOf(quads[i], quads[j]).sortedBy { it.box.midX }
            val left = pair[0]; val right = pair[1]
            val a = left.box; val b = right.box
            val overlapY = max(0.0, min(a.maxY, b.maxY) - max(a.minY, b.minY))
            val overlapX = max(0.0, min(a.maxX, b.maxX) - max(a.minX, b.minX))
            val gap = b.minX - a.maxX
            if (overlapY < min(a.height, b.height) * 0.55 || overlapX > min(a.width, b.width) * 0.25 ||
                gap > 0.16 || min(a.width, b.width) < max(a.width, b.width) * 0.45) continue
            val score = (b.maxX - a.minX) * overlapY
            if (score > bestScore) { bestScore = score; bestPair = listOf(left.topLeft, right.topRight, right.bottomRight, left.bottomLeft) }
        }
        bestPair?.let { return it to true }
        quads.firstOrNull { it.box.width * aspect > it.box.height * 1.27 }?.let { return it.corners to true }
        return fullFrame to false
    }

    // ---------------- Capture ----------------

    private fun requestPhoto(region: Region) {
        val capture = imageCapture ?: run { gate.finishCapture(false, now()); return }
        val token = activeToken
        lockedRegion = region
        _state.update { it.copy(outline = region.corners, isCapturing = true) }
        capture.takePicture(processingExecutor, object : ImageCapture.OnImageCapturedCallback() {
            override fun onCaptureSuccess(image: ImageProxy) {
                val payload = try { correctedPage(image, region) } catch (e: Throwable) { null } finally { image.close() }
                finish(payload, null, token)
            }
            override fun onError(exception: ImageCaptureException) { finish(null, exception.message, token) }
        })
    }

    private fun finish(payload: ScanCapturePayload?, error: String?, token: Long) {
        analysisExecutor.execute {
            if (token != activeToken) return@execute
            lockedRegion = null
            gate.finishCapture(payload != null, now())
            _state.update { it.copy(isCapturing = false) }
            if (payload != null) {
                ContextCompat.getMainExecutor(context).execute { onCapture?.invoke(payload) }
                status(if (storageBusy) "正在保存扫描页" else "已扫描，翻页继续")
            } else {
                status(if (storageBusy) "正在保存扫描页" else (error ?: "没有收到扫描图像"))
            }
            applyOrientation()
        }
    }

    private fun correctedPage(image: ImageProxy, region: Region): ScanCapturePayload? {
        val buffer = image.planes[0].buffer
        val jpeg = ByteArray(buffer.remaining()).also { buffer.get(it) }
        val exifTurns = runCatching {
            when (ExifInterface(ByteArrayInputStream(jpeg)).getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)) {
                ExifInterface.ORIENTATION_ROTATE_90 -> 1
                ExifInterface.ORIENTATION_ROTATE_180 -> 2
                ExifInterface.ORIENTATION_ROTATE_270 -> 3
                else -> 0
            }
        }.getOrDefault(0)
        // If CameraX did not write EXIF, the pixel data still needs imageInfo's rotation.
        val baseTurns = if (exifTurns != 0) exifTurns else image.imageInfo.rotationDegrees / 90
        val decoded = BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size) ?: return null
        val upright = TextRecognition.rotate(decoded, baseTurns + region.turns)
        if (upright !== decoded) decoded.recycle()
        val W = upright.width.toDouble(); val H = upright.height.toDouble()
        val c = region.corners
        val pts = c.map { doubleArrayOf(it.x * W, it.y * H) }
        val outW = ((hypot(pts[1][0] - pts[0][0], pts[1][1] - pts[0][1]) + hypot(pts[2][0] - pts[3][0], pts[2][1] - pts[3][1])) / 2).roundToInt()
        val outH = ((hypot(pts[3][0] - pts[0][0], pts[3][1] - pts[0][1]) + hypot(pts[2][0] - pts[1][0], pts[2][1] - pts[1][1])) / 2).roundToInt()
        if (outW <= 100 || outH <= 100) return null
        val rgba = Mat(); Utils.bitmapToMat(upright, rgba)
        val bgr = Mat(); Imgproc.cvtColor(rgba, bgr, Imgproc.COLOR_RGBA2BGR); rgba.release()
        val warped = TextRecognition.warp(bgr, pts, outW, outH); bgr.release()
        val out = Mat(); Imgproc.cvtColor(warped, out, Imgproc.COLOR_BGR2RGBA); warped.release()
        val cropped = Bitmap.createBitmap(outW, outH, Bitmap.Config.ARGB_8888)
        Utils.matToBitmap(out, cropped); out.release()
        val stream = ByteArrayOutputStream()
        upright.compress(Bitmap.CompressFormat.JPEG, 92, stream)
        upright.recycle()
        return ScanCapturePayload(stream.toByteArray(), cropped, c.map { PagePoint(it.x, it.y) }, scansSpread)
    }
}
