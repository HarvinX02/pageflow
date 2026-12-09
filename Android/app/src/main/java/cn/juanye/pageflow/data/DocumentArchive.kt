package cn.juanye.pageflow.data

import android.util.Base64
import cn.juanye.pageflow.image.ImageEditProcessing
import cn.juanye.pageflow.model.MiniCPMBlock
import cn.juanye.pageflow.model.MiniCPMRegion
import cn.juanye.pageflow.model.MiniCPMResult
import cn.juanye.pageflow.model.NPoint
import cn.juanye.pageflow.model.NRect
import cn.juanye.pageflow.model.OCRPageAnalysis
import cn.juanye.pageflow.model.OCRTextLine
import cn.juanye.pageflow.model.PageImageFilter
import cn.juanye.pageflow.model.PagePoint
import cn.juanye.pageflow.model.RecycleReason
import cn.juanye.pageflow.model.RecycledScanItem
import cn.juanye.pageflow.model.ScanDocument
import cn.juanye.pageflow.model.ScanPage
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonObjectBuilder
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.double
import kotlinx.serialization.json.float
import kotlinx.serialization.json.int
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import kotlinx.serialization.json.put
import java.io.BufferedOutputStream
import java.io.File
import java.io.FileOutputStream
import java.io.InputStream
import java.security.MessageDigest

class ArchiveException(reason: String) : Exception("备份文件无效：$reason")

/**
 * Port of DocumentArchive.swift: versioned JSON Lines, chunked assets with SHA-256.
 * The JSON follows the iOS Codable encoding exactly (Date = seconds since 2001-01-01,
 * CGRect = [[x,y],[w,h]], Data = base64), so backups move between iPhone and Android.
 */
object DocumentArchive {
    class Asset(val name: String, val byteCount: Long, val sha256: String)
    class Package(val document: ScanDocument, val recycledItems: List<RecycledScanItem>, val assets: List<Asset>, val directory: File)

    private const val CHUNK = 256 * 1024
    private const val MAX_MANIFEST = 64 * 1024 * 1024
    private const val REFERENCE_DATE_SECONDS = 978_307_200.0

    fun isSafeAssetName(name: String) = name.isNotEmpty() && name.length <= 180 && name != "." && name != ".." &&
        name.all { it in 'a'..'z' || it in 'A'..'Z' || it in '0'..'9' || it == '.' || it == '_' || it == '-' }

    fun files(page: ScanPage): Set<String> = setOfNotNull(page.imageFileName,
        page.imageFileName.substringBeforeLast('.') + "-thumb.jpg", page.sourceImageFileName)

    // ---------------- Write ----------------

    fun write(document: ScanDocument, recycledItems: List<RecycledScanItem>, pagesDir: File, destination: File) {
        val pages = document.pages + recycledItems.map { it.page }
        val required = pages.flatMap { listOfNotNull(it.imageFileName, it.sourceImageFileName) }.toSet()
        val assets = ArrayList<Asset>()
        for (name in pages.flatMap { files(it) }.toSortedSet()) {
            if (!isSafeAssetName(name)) throw ArchiveException("资源文件名不合法")
            val file = File(pagesDir, name)
            if (!file.isFile) { if (name in required) throw ArchiveException("扫描原图不存在"); continue }
            if (file.length() <= 0) throw ArchiveException("资源不是普通文件")
            assets.add(Asset(name, file.length(), hashFile(file)))
        }
        val manifest = buildJsonObject {
            put("format", "PageFlowBackup")
            put("version", 1)
            put("document", encodeDocument(document))
            put("recycledItems", JsonArray(recycledItems.map { encodeRecycled(it) }))
            put("assets", buildJsonArray { assets.forEach { a -> add(buildJsonObject {
                put("name", a.name); put("byteCount", a.byteCount); put("sha256", a.sha256) }) } })
        }.toString().toByteArray()
        if (manifest.size > MAX_MANIFEST) throw ArchiveException("这本书的元数据过大，请分任务备份")
        destination.parentFile?.mkdirs()
        try {
            BufferedOutputStream(FileOutputStream(destination), 1 shl 20).use { out ->
                out.write(manifest); out.write('\n'.code)
                val buffer = ByteArray(CHUNK)
                for (asset in assets) {
                    var offset = 0L
                    File(pagesDir, asset.name).inputStream().use { input ->
                        while (true) {
                            val n = readFully(input, buffer)
                            if (n <= 0) break
                            val record = buildJsonObject {
                                put("name", asset.name); put("offset", offset)
                                put("data", Base64.encodeToString(buffer, 0, n, Base64.NO_WRAP))
                            }.toString().toByteArray()
                            out.write(record); out.write('\n'.code)
                            offset += n
                        }
                    }
                    if (offset != asset.byteCount) throw ArchiveException("资源在备份中发生变化")
                }
                out.write("{\"complete\":true}\n".toByteArray())
            }
        } catch (e: Exception) {
            destination.delete(); throw e
        }
    }

    private fun readFully(input: InputStream, buffer: ByteArray): Int {
        var total = 0
        while (total < buffer.size) {
            val n = input.read(buffer, total, buffer.size - total)
            if (n < 0) break
            total += n
        }
        return total
    }

    private fun hashFile(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input -> val b = ByteArray(CHUNK); while (true) { val n = input.read(b); if (n < 0) break; digest.update(b, 0, n) } }
        return digest.digest().joinToString("") { "%02x".format(it) }
    }

    // ---------------- Read ----------------

    fun read(input: InputStream, directory: File): Package {
        val reader = Lines(input)
        val first = reader.next(MAX_MANIFEST) ?: throw ArchiveException("文件为空")
        val manifest = try { Json.parseToJsonElement(first.decodeToString()).jsonObject } catch (e: Exception) { throw ArchiveException("清单无法读取") }
        if (manifest["format"]?.jsonPrimitive?.content != "PageFlowBackup" || manifest["version"]?.jsonPrimitive?.intOrNull != 1) {
            throw ArchiveException("格式或版本不受支持")
        }
        val (document, recycled, assets) = try {
            Triple(decodeDocument(manifest["document"]!!.jsonObject),
                manifest["recycledItems"]!!.jsonArray.map { decodeRecycled(it.jsonObject) },
                manifest["assets"]!!.jsonArray.map { val o = it.jsonObject
                    Asset(o["name"]!!.jsonPrimitive.content, o["byteCount"]!!.jsonPrimitive.long, o["sha256"]!!.jsonPrimitive.content) })
        } catch (e: ArchiveException) { throw e } catch (e: Exception) { throw ArchiveException("清单字段不完整") }
        if (assets.size > 40000 || document.pages.size + recycled.size > 10000) throw ArchiveException("页数或资源数超出限制")
        val names = assets.map { it.name }
        val nameSet = names.toSet()
        if (nameSet.size != names.size || !names.all(::isSafeAssetName) ||
            !assets.all { it.byteCount in 1..(512L * 1024 * 1024) && it.sha256.length == 64 }) throw ArchiveException("重复资源、非法名称或文件长度")
        val allPages = document.pages + recycled.map { it.page }
        if (allPages.map { it.id }.toSet().size != allPages.size || recycled.map { it.id }.toSet().size != recycled.size ||
            !recycled.all { it.documentID == document.id } ||
            !allPages.all { p -> isSafeAssetName(p.imageFileName) && p.imageFileName in nameSet &&
                (p.sourceImageFileName?.let { isSafeAssetName(it) && it in nameSet } ?: true) &&
                (p.cropCorners?.let { ImageEditProcessing.validCorners(it) } ?: true) &&
                (p.enhancedOCR?.isValid != false) && (p.oxrOCR?.isValid != false) }) throw ArchiveException("页面引用或裁剪信息不完整")
        directory.mkdirs()
        try {
            for (asset in assets) {
                val destination = File(directory, asset.name)
                if (destination.exists()) throw ArchiveException("暂存目录冲突")
                val digest = MessageDigest.getInstance("SHA-256")
                var offset = 0L
                FileOutputStream(destination).use { out ->
                    while (offset < asset.byteCount) {
                        val line = reader.next(CHUNK * 2) ?: throw ArchiveException("资源意外截断")
                        val chunk = Json.parseToJsonElement(line.decodeToString()).jsonObject
                        val data = Base64.decode(chunk["data"]!!.jsonPrimitive.content, Base64.DEFAULT)
                        if (chunk["name"]?.jsonPrimitive?.content != asset.name || chunk["offset"]?.jsonPrimitive?.long != offset ||
                            data.isEmpty() || data.size > CHUNK || offset + data.size > asset.byteCount) throw ArchiveException("资源顺序或长度不正确")
                        out.write(data); digest.update(data); offset += data.size
                    }
                }
                if (digest.digest().joinToString("") { "%02x".format(it) } != asset.sha256.lowercase()) throw ArchiveException("文件校验失败")
            }
            val end = reader.next(1024) ?: throw ArchiveException("备份结束标记不正确")
            if (Json.parseToJsonElement(end.decodeToString()).jsonObject["complete"]?.jsonPrimitive?.booleanOrNull != true ||
                reader.next(1024) != null) throw ArchiveException("备份结束标记不正确")
            return Package(document, recycled, assets, directory)
        } catch (e: Exception) {
            directory.deleteRecursively()
            throw if (e is ArchiveException) e else ArchiveException(e.message ?: "无法读取")
        }
    }

    private class Lines(val input: InputStream) {
        private var buffer = ByteArray(1 shl 16)
        private var start = 0
        private var end = 0
        private var atEnd = false

        fun next(maximum: Int): ByteArray? {
            var scanFrom = start
            while (true) {
                for (i in scanFrom until end) if (buffer[i] == '\n'.code.toByte()) {
                    if (i - start > maximum) throw ArchiveException("记录过长")
                    val line = buffer.copyOfRange(start, i)
                    start = i + 1
                    return line
                }
                scanFrom = end
                if (end - start > maximum) throw ArchiveException("记录过长")
                if (atEnd) { if (end > start) throw ArchiveException("记录缺少结束换行"); return null }
                if (start > 0) { System.arraycopy(buffer, start, buffer, 0, end - start); end -= start; scanFrom -= start; start = 0 }
                if (end == buffer.size) buffer = buffer.copyOf(buffer.size * 2)
                val n = input.read(buffer, end, buffer.size - end)
                if (n < 0) atEnd = true else end += n
            }
        }
    }

    // ---------------- iOS Codable encoding ----------------

    private fun date(ms: Long) = ms / 1000.0 - REFERENCE_DATE_SECONDS
    private fun ms(seconds: Double) = ((seconds + REFERENCE_DATE_SECONDS) * 1000).toLong()
    private fun JsonObjectBuilder.putOpt(key: String, value: JsonElement?) { if (value != null) put(key, value) }
    private fun JsonObject.opt(key: String): JsonElement? = this[key]?.takeIf { it !is JsonNull }
    private fun strings(list: List<String>) = JsonArray(list.map { JsonPrimitive(it) })

    private fun encodeLine(l: OCRTextLine) = buildJsonObject {
        put("text", l.text)
        put("box", buildJsonArray { add(buildJsonArray { add(JsonPrimitive(l.box.x)); add(JsonPrimitive(l.box.y)) }); add(buildJsonArray { add(JsonPrimitive(l.box.w)); add(JsonPrimitive(l.box.h)) }) })
        put("confidence", l.confidence)
        put("alternatives", strings(l.alternatives))
    }

    private fun decodeLine(o: JsonObject): OCRTextLine {
        val box = o["box"]!!.jsonArray
        val origin = box[0].jsonArray; val size = box[1].jsonArray
        return OCRTextLine(o["text"]!!.jsonPrimitive.content,
            NRect(origin[0].jsonPrimitive.double, origin[1].jsonPrimitive.double, size[0].jsonPrimitive.double, size[1].jsonPrimitive.double),
            o.opt("confidence")?.jsonPrimitive?.float ?: 1f,
            o.opt("alternatives")?.jsonArray?.map { it.jsonPrimitive.content } ?: emptyList())
    }

    private fun encodeAnalysis(a: OCRPageAnalysis) = buildJsonObject {
        put("lines", JsonArray(a.lines.map { encodeLine(it) }))
        put("text", a.text); put("rawText", a.rawText)
        put("visualFingerprint", JsonArray(a.visualFingerprint.map { JsonPrimitive(it) }))
        putOpt("firstParagraphEnd", a.firstParagraphEnd?.let { buildJsonArray { add(JsonPrimitive(it.x)); add(JsonPrimitive(it.y)) } })
        if (a.imageWidth != null && a.imageHeight != null) put("imageSize", buildJsonArray { add(JsonPrimitive(a.imageWidth.toDouble())); add(JsonPrimitive(a.imageHeight.toDouble())) })
    }

    private fun decodeAnalysis(o: JsonObject): OCRPageAnalysis {
        val size = o.opt("imageSize")?.jsonArray
        val end = o.opt("firstParagraphEnd")?.jsonArray
        return OCRPageAnalysis(o["lines"]!!.jsonArray.map { decodeLine(it.jsonObject) }, o["text"]!!.jsonPrimitive.content,
            o["rawText"]!!.jsonPrimitive.content, o.opt("visualFingerprint")?.jsonArray?.map { it.jsonPrimitive.int } ?: emptyList(),
            end?.let { NPoint(it[0].jsonPrimitive.double, it[1].jsonPrimitive.double) },
            size?.get(0)?.jsonPrimitive?.double?.toInt(), size?.get(1)?.jsonPrimitive?.double?.toInt())
    }

    private fun encodeResult(r: MiniCPMResult) = buildJsonObject {
        put("recognizedAt", date(r.recognizedAt)); put("region", r.region.name); put("markdown", r.markdown)
        put("imageWidth", r.imageWidth); put("imageHeight", r.imageHeight); put("rotationAngle", r.rotationAngle)
        put("blocks", JsonArray(r.blocks.map { b -> buildJsonObject {
            put("order", b.order); put("label", b.label); put("content", b.content)
            put("bbox", JsonArray(b.bbox.map { JsonPrimitive(it) })); put("status", b.status); putOpt("format", b.format?.let { JsonPrimitive(it) })
        } }))
        putOpt("totalTokens", r.totalTokens?.let { JsonPrimitive(it) })
        putOpt("warnings", r.warnings?.let { strings(it) })
    }

    private fun decodeResult(o: JsonObject) = MiniCPMResult(
        ms(o["recognizedAt"]!!.jsonPrimitive.double), MiniCPMRegion.valueOf(o["region"]!!.jsonPrimitive.content),
        o["markdown"]!!.jsonPrimitive.content, o["imageWidth"]!!.jsonPrimitive.int, o["imageHeight"]!!.jsonPrimitive.int,
        o["rotationAngle"]!!.jsonPrimitive.double,
        o["blocks"]!!.jsonArray.map { val b = it.jsonObject
            MiniCPMBlock(b["order"]!!.jsonPrimitive.int, b["label"]!!.jsonPrimitive.content, b["content"]!!.jsonPrimitive.content,
                b["bbox"]!!.jsonArray.map { v -> v.jsonPrimitive.double }, b["status"]!!.jsonPrimitive.content, b.opt("format")?.jsonPrimitive?.content) },
        o.opt("totalTokens")?.jsonPrimitive?.intOrNull, o.opt("warnings")?.jsonArray?.map { it.jsonPrimitive.content })

    private fun encodePage(p: ScanPage) = buildJsonObject {
        put("id", p.id); put("capturedAt", date(p.capturedAt)); put("imageFileName", p.imageFileName)
        putOpt("recognizedText", p.recognizedText?.let { JsonPrimitive(it) })
        putOpt("analysis", p.analysis?.let { encodeAnalysis(it) })
        put("isTextManuallyEdited", p.isTextManuallyEdited); put("autoReviewPending", p.autoReviewPending)
        putOpt("sourceImageFileName", p.sourceImageFileName?.let { JsonPrimitive(it) })
        putOpt("cropCorners", p.cropCorners?.let { c -> JsonArray(c.map { buildJsonObject { put("x", it.x); put("y", it.y) } }) })
        putOpt("rotationQuarterTurns", p.rotationQuarterTurns?.let { JsonPrimitive(it) })
        putOpt("imageFilter", p.imageFilter?.let { JsonPrimitive(it.name) })
        putOpt("layoutTextEdited", p.layoutTextEdited?.let { JsonPrimitive(it) })
        putOpt("enhancedOCR", p.enhancedOCR?.let { encodeResult(it) })
        putOpt("oxrOCR", p.oxrOCR?.let { encodeResult(it) })
    }

    private fun decodePage(o: JsonObject) = ScanPage(
        id = o["id"]!!.jsonPrimitive.content, capturedAt = ms(o["capturedAt"]!!.jsonPrimitive.double),
        imageFileName = o["imageFileName"]!!.jsonPrimitive.content,
        recognizedText = o.opt("recognizedText")?.jsonPrimitive?.content,
        analysis = o.opt("analysis")?.let { decodeAnalysis(it.jsonObject) },
        isTextManuallyEdited = o.opt("isTextManuallyEdited")?.jsonPrimitive?.boolean ?: false,
        autoReviewPending = false,
        sourceImageFileName = o.opt("sourceImageFileName")?.jsonPrimitive?.content,
        cropCorners = o.opt("cropCorners")?.jsonArray?.map { val c = it.jsonObject; PagePoint(c["x"]!!.jsonPrimitive.double, c["y"]!!.jsonPrimitive.double) },
        rotationQuarterTurns = o.opt("rotationQuarterTurns")?.jsonPrimitive?.int,
        imageFilter = o.opt("imageFilter")?.jsonPrimitive?.content?.let { PageImageFilter.valueOf(it) },
        layoutTextEdited = o.opt("layoutTextEdited")?.jsonPrimitive?.boolean,
        enhancedOCR = o.opt("enhancedOCR")?.let { decodeResult(it.jsonObject) },
        oxrOCR = o.opt("oxrOCR")?.let { decodeResult(it.jsonObject) },
    )

    private fun encodeDocument(d: ScanDocument) = buildJsonObject {
        put("id", d.id); put("title", d.title); put("createdAt", date(d.createdAt))
        put("pages", JsonArray(d.pages.map { encodePage(it) }))
        putOpt("watermarkText", d.watermarkText?.let { JsonPrimitive(it) })
        putOpt("pageOrder", d.pageOrder?.let { strings(it) })
        put("tags", strings(d.tags))
        put("workflow", d.workflow.name)
    }

    private fun decodeDocument(o: JsonObject) = ScanDocument(
        o["id"]!!.jsonPrimitive.content, o["title"]!!.jsonPrimitive.content, ms(o["createdAt"]!!.jsonPrimitive.double),
        o["pages"]!!.jsonArray.map { decodePage(it.jsonObject) }, o.opt("watermarkText")?.jsonPrimitive?.content,
        o.opt("pageOrder")?.jsonArray?.map { it.jsonPrimitive.content }, o.opt("tags")?.jsonArray?.map { it.jsonPrimitive.content } ?: emptyList(),
        o.opt("workflow")?.jsonPrimitive?.content?.let { cn.juanye.pageflow.model.ScanWorkflow.valueOf(it) } ?: cn.juanye.pageflow.model.ScanWorkflow.textRecognition)

    private fun encodeRecycled(r: RecycledScanItem) = buildJsonObject {
        put("id", r.id); put("page", encodePage(r.page)); put("documentID", r.documentID); put("documentTitle", r.documentTitle)
        put("originalIndex", r.originalIndex); put("deletedAt", date(r.deletedAt)); put("reason", r.reason.name)
        put("documentCreatedAt", date(r.documentCreatedAt)); putOpt("watermarkText", r.watermarkText?.let { JsonPrimitive(it) })
        put("documentPageOrder", strings(r.documentPageOrder)); putOpt("documentTags", r.documentTags?.let { strings(it) })
        put("documentWorkflow", r.documentWorkflow.name)
    }

    private fun decodeRecycled(o: JsonObject) = RecycledScanItem(
        o["id"]!!.jsonPrimitive.content, decodePage(o["page"]!!.jsonObject), o["documentID"]!!.jsonPrimitive.content,
        o["documentTitle"]!!.jsonPrimitive.content, o["originalIndex"]!!.jsonPrimitive.int, ms(o["deletedAt"]!!.jsonPrimitive.double),
        RecycleReason.valueOf(o["reason"]!!.jsonPrimitive.content), ms(o["documentCreatedAt"]!!.jsonPrimitive.double),
        o.opt("watermarkText")?.jsonPrimitive?.content, o["documentPageOrder"]!!.jsonArray.map { it.jsonPrimitive.content },
        o.opt("documentTags")?.jsonArray?.map { it.jsonPrimitive.content },
        o.opt("documentWorkflow")?.jsonPrimitive?.content?.let { cn.juanye.pageflow.model.ScanWorkflow.valueOf(it) } ?: cn.juanye.pageflow.model.ScanWorkflow.textRecognition)
}
