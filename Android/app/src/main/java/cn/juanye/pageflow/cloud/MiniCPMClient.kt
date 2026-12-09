package cn.juanye.pageflow.cloud

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import cn.juanye.pageflow.model.MiniCPMBlock
import cn.juanye.pageflow.model.MiniCPMRegion
import cn.juanye.pageflow.model.MiniCPMResult
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.security.KeyStore
import java.util.UUID
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

class CloudOCRException(message: String) : Exception(message)

object CloudErrors {
    val consentRequired = CloudOCRException("请先允许将所选扫描页发送至当前识别服务。")
    val missingKey = CloudOCRException("请先在增强识别设置中保存当前站点的 API Key。")
    val invalidKey = CloudOCRException("API Key 格式不正确。")
    val imageTooLarge = CloudOCRException("此页图片超过 20 MiB，请缩小图片后重试。")
    val invalidResponse = CloudOCRException("云端返回的文档结果不完整或格式无效，请重试。")
    val unauthorized = CloudOCRException("API Key 无效或无模型权限，请检查所选站点与密钥。")
    val quota = CloudOCRException("云端额度不可用，请检查当前识别服务。")
    val rateLimited = CloudOCRException("云端请求受限，请稍后重试。")
    val server = CloudOCRException("云端服务暂不可用，请稍后重试。")
    val queueFull = CloudOCRException("增强识别最多排队 100 页，请等待或分批提交。")
    val incompleteDocument = CloudOCRException("部分页面尚未完成增强识别，请完成后再导出整个任务。")
}

data class CloudSettingsState(
    val region: MiniCPMRegion,
    val uploadAuthorized: Boolean,
    val automaticallyEnhance: Boolean,
    val credentialRevision: Int = 0,
)

/** Port of CloudOCRSettings. API keys are AES-GCM encrypted with a non-exportable Android Keystore key. */
class CloudOCRSettings(context: Context) {
    private val prefs = context.getSharedPreferences("pageflow.cloud", Context.MODE_PRIVATE)
    private val _state = MutableStateFlow(CloudSettingsState(
        region = MiniCPMRegion.entries.firstOrNull { it.name == prefs.getString("cloudOCR.region", null) } ?: MiniCPMRegion.china,
        uploadAuthorized = prefs.getInt("cloudOCR.consentVersion", 0) == 1,
        automaticallyEnhance = prefs.getInt("cloudOCR.consentVersion", 0) == 1 && prefs.getBoolean("cloudOCR.automatic", false),
    ))
    val state: StateFlow<CloudSettingsState> = _state
    val region get() = _state.value.region
    val isReady get() = region.isOXR || apiKey() != null

    /** Called whenever the service changes, so the library can cancel queued uploads. */
    var onRegionChanged: (() -> Unit)? = null

    fun setRegion(region: MiniCPMRegion) {
        if (region == this.region) return
        prefs.edit().putString("cloudOCR.region", region.name).apply()
        _state.value = _state.value.copy(region = region)
        revokeUploads()
    }

    fun setAutomaticallyEnhance(value: Boolean) {
        val v = value && _state.value.uploadAuthorized
        prefs.edit().putBoolean("cloudOCR.automatic", v).apply()
        _state.value = _state.value.copy(automaticallyEnhance = v)
    }

    fun authorizeUploads() {
        prefs.edit().putInt("cloudOCR.consentVersion", 1).apply()
        _state.value = _state.value.copy(uploadAuthorized = true)
    }

    fun revokeUploads() {
        prefs.edit().remove("cloudOCR.consentVersion").putBoolean("cloudOCR.automatic", false).apply()
        _state.value = _state.value.copy(uploadAuthorized = false, automaticallyEnhance = false)
        onRegionChanged?.invoke()
    }

    fun apiKey(region: MiniCPMRegion = this.region): String? {
        val stored = prefs.getString("key.${region.name}", null) ?: return null
        return runCatching {
            val bytes = Base64.decode(stored, Base64.NO_WRAP)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, secretKey(), GCMParameterSpec(128, bytes.copyOfRange(0, 12)))
            String(cipher.doFinal(bytes, 12, bytes.size - 12))
        }.getOrNull()
    }

    fun saveAPIKey(value: String, region: MiniCPMRegion = this.region) {
        val key = value.trim()
        if (key.toByteArray().size > 4096 || key.any { it.isWhitespace() }) throw CloudErrors.invalidKey
        if (key.isEmpty()) prefs.edit().remove("key.${region.name}").apply()
        else {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE, secretKey())
            val sealed = cipher.iv + cipher.doFinal(key.toByteArray())
            prefs.edit().putString("key.${region.name}", Base64.encodeToString(sealed, Base64.NO_WRAP)).apply()
        }
        _state.value = _state.value.copy(credentialRevision = _state.value.credentialRevision + 1)
    }

    private fun secretKey(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getEntry("pageflow.minicpm", null) as? KeyStore.SecretKeyEntry)?.let { return it.secretKey }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(KeyGenParameterSpec.Builder("pageflow.minicpm", KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256).build())
        return generator.generateKey()
    }
}

/** Port of MiniCPMClient (MiniCPMOCR.swift). Redirects are never followed. */
object MiniCPMClient {
    const val MAXIMUM_IMAGE_BYTES = 20 * 1024 * 1024
    private const val MAXIMUM_RESPONSE_BYTES = 12 * 1024 * 1024
    private val json = Json { ignoreUnknownKeys = true }

    fun recognize(imageFile: File, region: MiniCPMRegion, apiKey: String): MiniCPMResult {
        val size = imageFile.length()
        if (size <= 0 || size > MAXIMUM_IMAGE_BYTES) throw CloudErrors.imageTooLarge
        return recognize(imageFile.readBytes(), region, apiKey)
    }

    fun recognize(image: ByteArray, region: MiniCPMRegion, apiKey: String): MiniCPMResult {
        if (!region.isOXR && apiKey.isEmpty()) throw CloudErrors.missingKey
        if (image.isEmpty() || image.size > MAXIMUM_IMAGE_BYTES) throw CloudErrors.imageTooLarge
        if (region.isOXR) return recognizeOXR(image, region)
        val body = buildJsonObject {
            put("model", "MiniCPM-OCR-1.0")
            put("image", Base64.encodeToString(image, Base64.NO_WRAP))
            put("upright", false)
            put("recognize_seal", true)
        }.toString().toByteArray()
        val data = post(region.apiURL, "application/json", body, mapOf("Authorization" to "Bearer $apiKey"))
        val root = try { json.parseToJsonElement(String(data)).jsonObject } catch (e: Exception) { throw CloudErrors.invalidResponse }
        try {
            val markdown = root["choices"]!!.jsonArray[0].jsonObject["message"]!!.jsonObject["content"]!!.jsonPrimitive.content
            val ocr = root["ocr"]!!.jsonObject
            val blocks = ocr["blocks"]!!.jsonArray.map { blockOf(it.jsonObject) }
            val rotation = (ocr["rotation"] as? JsonObject)?.get("total_angle")?.let { (it as? JsonPrimitive)?.content?.toDoubleOrNull() } ?: 0.0
            val tokens = (root["usage"] as? JsonObject)?.get("total_tokens")?.jsonPrimitive?.intOrNull
            val result = MiniCPMResult(System.currentTimeMillis(), region, markdown, ocr["image_width"]!!.jsonPrimitive.int,
                ocr["image_height"]!!.jsonPrimitive.int, rotation, blocks, tokens)
            if (!result.isValid) throw CloudErrors.invalidResponse
            return result
        } catch (e: CloudOCRException) { throw e } catch (e: Exception) { throw CloudErrors.invalidResponse }
    }

    private fun blockOf(o: JsonObject) = MiniCPMBlock(
        order = o["order"]!!.jsonPrimitive.int, label = o["label"]!!.jsonPrimitive.content,
        content = o["content"]!!.jsonPrimitive.content, bbox = o["bbox"]!!.jsonArray.map { it.jsonPrimitive.double },
        status = o["status"]!!.jsonPrimitive.content,
        format = (o["format"] as? JsonPrimitive)?.takeIf { it !is JsonNull }?.content,
    )

    private fun recognizeOXR(image: ByteArray, region: MiniCPMRegion): MiniCPMResult {
        val boundary = "PageFlow-${UUID.randomUUID()}"
        val out = ByteArrayOutputStream()
        fun field(name: String, value: String) =
            out.write("--$boundary\r\nContent-Disposition: form-data; name=\"$name\"\r\n\r\n$value\r\n".toByteArray())
        field("api_key", "dummy")
        field("output_formats", "markdown")
        field("output_formats", "json")
        field("feature_config", "{\"keep_header_footer\":true}")
        field("element_formats", "{\"image\":\"base64\",\"formula\":\"latex\",\"table\":\"html\",\"cs\":\"image\"}")
        val png = image.size > 4 && image[0] == 0x89.toByte() && image[1] == 0x50.toByte()
        out.write(("--$boundary\r\nContent-Disposition: form-data; name=\"file\"; filename=\"page.${if (png) "png" else "jpg"}\"\r\n" +
            "Content-Type: image/${if (png) "png" else "jpeg"}\r\n\r\n").toByteArray())
        out.write(image)
        out.write("\r\n--$boundary--\r\n".toByteArray())
        val data = post(region.apiURL, "multipart/form-data; boundary=$boundary", out.toByteArray(), emptyMap())
        val root = try { json.parseToJsonElement(String(data)).jsonObject } catch (e: Exception) { throw CloudErrors.invalidResponse }
        val code = (root["code"] as? JsonPrimitive)?.intOrNull ?: throw CloudErrors.invalidResponse
        if (code != 0) throw CloudErrors.server
        val result = try {
            val payload = root["data"]!!.jsonObject
            if (payload["error"].let { it != null && it !is JsonNull }) throw CloudErrors.invalidResponse
            val outputs = payload["result"]!!.jsonObject["outputs"]!!.jsonObject
            val pages = outputs["json"]!!.jsonObject["pages"]!!.jsonArray
            if (pages.size != 1) throw CloudErrors.invalidResponse
            val page = pages[0].jsonObject
            val size = page["page_size"]!!.jsonObject
            val blocks = page["blocks"]!!.jsonArray.map { e ->
                val b = e.jsonObject
                MiniCPMBlock(b["idx"]!!.jsonPrimitive.int, b["type"]!!.jsonPrimitive.content, b["content"]!!.jsonPrimitive.content,
                    b["bbox"]!!.jsonArray.map { it.jsonPrimitive.double }, "ok", b["format"]!!.jsonPrimitive.content)
            }
            val warnings = (root["warnings"] as? JsonArray)?.map { it.jsonPrimitive.content }
            MiniCPMResult(System.currentTimeMillis(), region, outputs["markdown"]!!.jsonPrimitive.content,
                size["w"]!!.jsonPrimitive.int, size["h"]!!.jsonPrimitive.int, 0.0, blocks, null, warnings)
        } catch (e: CloudOCRException) { throw e } catch (e: Exception) { throw CloudErrors.invalidResponse }
        if (!result.isValid) throw CloudErrors.invalidResponse
        return embedOXRPictures(result, image)
    }

    /** Some OXR servers return local asset paths; embed crops from the retained input instead. */
    private fun embedOXRPictures(result: MiniCPMResult, image: ByteArray): MiniCPMResult {
        val labels = setOf("Picture", "Chemical Structure")
        if (result.blocks.none { it.label in labels }) return result
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(image, 0, image.size, options)
        var sample = 1
        while (max(options.outWidth, options.outHeight) / (sample * 2) >= 1600) sample *= 2
        val decoded = BitmapFactory.decodeByteArray(image, 0, image.size, BitmapFactory.Options().apply { inSampleSize = sample })
            ?: throw CloudErrors.invalidResponse
        val scale = min(1.0, 1600.0 / max(decoded.width, decoded.height))
        val preview = if (scale < 1) Bitmap.createScaledBitmap(decoded, (decoded.width * scale).roundToInt(), (decoded.height * scale).roundToInt(), true) else decoded
        var markdown = result.markdown
        val blocks = result.blocks.toMutableList()
        for (i in blocks.indices) {
            val block = blocks[i]
            if (block.label !in labels) continue
            val sx = preview.width.toDouble() / result.imageWidth
            val sy = preview.height.toDouble() / result.imageHeight
            val x0 = (block.bbox[0] * sx).toInt().coerceIn(0, preview.width)
            val y0 = (block.bbox[1] * sy).toInt().coerceIn(0, preview.height)
            val x1 = kotlin.math.ceil(block.bbox[2] * sx).toInt().coerceIn(0, preview.width)
            val y1 = kotlin.math.ceil(block.bbox[3] * sy).toInt().coerceIn(0, preview.height)
            val original = block.content.trim()
            if (x1 <= x0 || y1 <= y0 || original.isEmpty() || !markdown.contains(original)) throw CloudErrors.invalidResponse
            val crop = Bitmap.createBitmap(preview, x0, y0, x1 - x0, y1 - y0)
            val bytes = ByteArrayOutputStream().also { crop.compress(Bitmap.CompressFormat.JPEG, 80, it) }.toByteArray()
            val content = "![](data:image/jpeg;base64,${Base64.encodeToString(bytes, Base64.NO_WRAP)})"
            markdown = markdown.replace(original, content)
            blocks[i] = block.copy(content = content, format = "markdown")
        }
        val portable = result.copy(markdown = markdown, blocks = blocks)
        if (!portable.isValid) throw CloudErrors.invalidResponse
        return portable
    }

    private fun post(url: String, contentType: String, body: ByteArray, headers: Map<String, String>): ByteArray {
        val connection = URL(url).openConnection() as HttpURLConnection
        try {
            connection.instanceFollowRedirects = false
            connection.useCaches = false
            connection.connectTimeout = 30_000
            connection.readTimeout = 120_000
            connection.requestMethod = "POST"
            connection.doOutput = true
            connection.setRequestProperty("Content-Type", contentType)
            headers.forEach { (k, v) -> connection.setRequestProperty(k, v) }
            connection.setFixedLengthStreamingMode(body.size)
            try { connection.outputStream.use { it.write(body) } } catch (e: IOException) { throw CloudErrors.server }
            when (connection.responseCode) {
                200 -> Unit
                401, 403 -> throw CloudErrors.unauthorized
                402 -> throw CloudErrors.quota
                429 -> throw CloudErrors.rateLimited
                else -> throw CloudErrors.server
            }
            val out = ByteArrayOutputStream()
            connection.inputStream.use { input ->
                val buffer = ByteArray(64 * 1024)
                while (true) {
                    val n = input.read(buffer)
                    if (n < 0) break
                    out.write(buffer, 0, n)
                    if (out.size() > MAXIMUM_RESPONSE_BYTES) throw CloudErrors.invalidResponse
                }
            }
            return out.toByteArray()
        } catch (e: CloudOCRException) { throw e
        } catch (e: IOException) { throw CloudOCRException("网络请求失败：${e.message ?: "请检查网络后重试"}")
        } finally { connection.disconnect() }
    }

}
