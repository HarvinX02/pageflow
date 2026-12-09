package cn.juanye.pageflow.ocr

import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import android.content.Context
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonPrimitive
import org.opencv.core.Mat
import org.opencv.core.Size
import org.opencv.imgproc.Imgproc
import java.nio.FloatBuffer
import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.min

data class PPOCRLineResult(val text: String, val confidence: Float)

class PPOCRException(message: String) : Exception(message)

/**
 * Port of PPOCRRecognizer.swift. Saved-page line recognition only; the caller supplies
 * upright line crops (BGR Mat, CV_8UC3) and splits long lines.
 */
class PPOCRRecognizer private constructor(context: Context) {
    companion object {
        const val INPUT_HEIGHT = 48
        const val MINIMUM_WIDTH = 320
        const val MAXIMUM_WIDTH = 1280
        const val VOCABULARY_COUNT = 18_385

        @Volatile private var instance: Result<PPOCRRecognizer>? = null

        fun shared(context: Context): PPOCRRecognizer {
            val existing = instance
            if (existing != null) return existing.getOrThrow()
            synchronized(this) {
                val again = instance
                if (again != null) return again.getOrThrow()
                val created = runCatching { PPOCRRecognizer(context.applicationContext) }
                instance = created
                return created.getOrThrow()
            }
        }

        fun containsCJK(text: String): Boolean = text.codePoints().anyMatch { v ->
            v == 0x3007 || v in 0x3400..0x4DBF || v in 0x4E00..0x9FFF || v in 0xF900..0xFAFF ||
                v in 0x20000..0x2EE5F || v in 0x2F800..0x2FA1F || v in 0x30000..0x3347F
        }

        /** Delivery-script rule; scores from different languages are not globally calibrated. */
        fun selectResult(chinese: PPOCRLineResult, english: () -> PPOCRLineResult): PPOCRLineResult {
            if (containsCJK(chinese.text)) return chinese
            val candidate = english()
            return if (candidate.confidence >= chinese.confidence) candidate else chinese
        }
    }

    private val lock = Any()
    private val env: OrtEnvironment = OrtEnvironment.getEnvironment()
    private val appContext = context
    private val characters: List<String>
    private val chinese: OrtSession
    private var english: Result<OrtSession>? = null

    init {
        val json = context.assets.open("PPOCRv5/characters.json").use { it.readBytes().decodeToString() }
        val array = Json.parseToJsonElement(json).jsonArray.map { it.jsonPrimitive.content }
        if (array.size != VOCABULARY_COUNT || array.last() != " " || array.drop(1).any { it.isEmpty() }) {
            throw PPOCRException("Invalid PP-OCR CTC vocabulary.")
        }
        characters = array
        chinese = makeSession("PPOCRv5/recognizer-cn.onnx")
    }

    private fun makeSession(asset: String): OrtSession {
        val bytes = appContext.assets.open(asset).use { it.readBytes() }
        val options = OrtSession.SessionOptions().apply {
            setIntraOpNumThreads(2)
            setOptimizationLevel(OrtSession.SessionOptions.OptLevel.ALL_OPT)
        }
        val session = env.createSession(bytes, options)
        if (session.inputNames.toList() != listOf("x")) throw PPOCRException("Invalid PP-OCR model: Expected input x")
        if (session.outputNames.size != 1) throw PPOCRException("Invalid PP-OCR model: Expected one probability output")
        return session
    }

    fun recognize(bgr: Mat): PPOCRLineResult = synchronized(lock) {
        val input = prepareInput(bgr)
        val primary = run(input, chinese)
        selectResult(primary) {
            if (english == null) english = runCatching { makeSession("PPOCRv5/recognizer-en.onnx") }
            run(input, english!!.getOrThrow())
        }
    }

    private class InputTensor(val data: FloatArray, val width: Int)

    private fun run(input: InputTensor, session: OrtSession): PPOCRLineResult {
        val shape = longArrayOf(1, 3, INPUT_HEIGHT.toLong(), input.width.toLong())
        OnnxTensor.createTensor(env, FloatBuffer.wrap(input.data), shape).use { tensor ->
            session.run(mapOf("x" to tensor)).use { outputs ->
                val value = outputs.get(0) as? OnnxTensor ?: throw PPOCRException("Missing probability tensor")
                val outShape = value.info.shape.map { it.toInt() }
                val buffer = value.floatBuffer
                val probabilities = FloatArray(buffer.remaining()).also { buffer.get(it) }
                return decode(probabilities, outShape)
            }
        }
    }

    private fun prepareInput(image: Mat): InputTensor {
        if (image.width() <= 0 || image.height() <= 0) throw PPOCRException("Cannot prepare the PP-OCR line image.")
        val naturalWidth = INPUT_HEIGHT.toDouble() * image.width() / image.height()
        val contentWidth = max(1, min(MAXIMUM_WIDTH.toDouble(), ceil(naturalWidth)).toInt())
        val width = max(MINIMUM_WIDTH, contentWidth)
        // Extremely wide crops shrink in both dimensions; do not stretch the glyphs.
        val scale = min(INPUT_HEIGHT.toDouble() / image.height(), MAXIMUM_WIDTH.toDouble() / image.width())
        val scaledHeight = min(INPUT_HEIGHT.toDouble(), image.height() * scale)
        val contentHeight = max(1, ceil(scaledHeight).toInt())
        val resized = Mat()
        val shrinking = contentWidth < image.width() || contentHeight < image.height()
        Imgproc.resize(image, resized, Size(contentWidth.toDouble(), contentHeight.toDouble()), 0.0, 0.0,
            if (shrinking) Imgproc.INTER_AREA else Imgproc.INTER_CUBIC)
        val bytes = ByteArray(contentWidth * contentHeight * 3)
        resized.get(0, 0, bytes)
        resized.release()
        val plane = INPUT_HEIGHT * width
        // Padding stays 0 in normalized space (mid gray), as in the delivery preprocessing.
        val tensor = FloatArray(3 * plane)
        for (y in 0 until contentHeight) {
            for (x in 0 until contentWidth) {
                val p = (y * contentWidth + x) * 3
                val o = y * width + x
                tensor[o] = ((bytes[p].toInt() and 0xFF) / 255f - 0.5f) / 0.5f          // B
                tensor[plane + o] = ((bytes[p + 1].toInt() and 0xFF) / 255f - 0.5f) / 0.5f // G
                tensor[2 * plane + o] = ((bytes[p + 2].toInt() and 0xFF) / 255f - 0.5f) / 0.5f // R
            }
        }
        return InputTensor(tensor, width)
    }

    private fun decode(probabilities: FloatArray, shape: List<Int>): PPOCRLineResult {
        val classes = characters.size
        if (shape.size != 3 || shape[0] != 1 || shape[1] !in 1..MAXIMUM_WIDTH || shape[2] != classes ||
            probabilities.size != shape[1] * shape[2]) {
            throw PPOCRException("Invalid PP-OCR output: Expected [1, T, $classes]")
        }
        val text = StringBuilder()
        var previous = -1
        var confidenceSum = 0.0
        var selected = 0
        for (t in 0 until shape[1]) {
            val offset = t * classes
            var best = 0
            var score = -1f
            for (i in 0 until classes) {
                val p = probabilities[offset + i]
                if (!p.isFinite() || p < 0f || p > 1f) throw PPOCRException("Invalid PP-OCR output: probabilities")
                if (p > score) { best = i; score = p }
            }
            if (best != 0 && best != previous) {
                text.append(characters[best])
                confidenceSum += score
                selected++
            }
            // Blank breaks repetition, so A, blank, A decodes to AA.
            previous = best
        }
        return PPOCRLineResult(text.toString(), if (selected == 0) 0f else (confidenceSum / selected).toFloat())
    }
}
