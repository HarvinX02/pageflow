package cn.juanye.pageflow.cloud

import android.annotation.SuppressLint
import android.content.Context
import android.os.ParcelFileDescriptor
import android.print.PdfPrinter
import android.print.PrintAttributes
import android.view.View
import android.webkit.WebView
import android.webkit.WebViewClient
import cn.juanye.pageflow.model.MiniCPMResult
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.put
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import kotlin.coroutines.resume
import kotlin.coroutines.suspendCoroutine

enum class CloudOCRExportFormat(val title: String, val fileExtension: String, val mime: String) {
    pdf("增强 PDF", "pdf", "application/pdf"),
    html("网页文档 · HTML", "html", "text/html"),
    markdown("Markdown", "md", "text/markdown"),
    json("结构化数据 · JSON", "json", "application/json"),
}

data class CloudOCRExportPage(val pageNumber: Int, val result: MiniCPMResult)

/** Port of CloudOCRExporter.swift. */
object CloudOCRExporter {
    private val prettyJson = Json { prettyPrint = true }

    private fun iso(ms: Long) = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.US).apply { timeZone = TimeZone.getTimeZone("UTC") }.format(Date(ms))

    /** Same shape as the iOS JSON export: {model, title, pages:[{pageNumber, result}]} with ISO-8601 dates. */
    private fun documentJson(pages: List<CloudOCRExportPage>, title: String, isoDates: Boolean): JsonObject {
        val models = pages.map { it.result.region.modelID }.toSet()
        return buildJsonObject {
            put("model", if (models.size == 1) models.first() else "mixed")
            put("title", title)
            put("pages", buildJsonArray {
                for (page in pages) add(buildJsonObject {
                    put("pageNumber", page.pageNumber)
                    val result = Json.encodeToJsonElement(page.result).jsonObject.toMutableMap()
                    if (isoDates) result["recognizedAt"] = JsonPrimitive(iso(page.result.recognizedAt))
                    put("result", JsonObject(result.toSortedMap()))
                })
            })
        }
    }

    fun markdown(pages: List<CloudOCRExportPage>): String = pages.joinToString("\n\n---\n\n") { page ->
        val heading = if (pages.size > 1) "## 第 ${page.pageNumber} 页\n\n" else ""
        val warning = if (page.result.failedBlockCount > 0) "> 部分区域识别失败，请对照原图。\n\n" else ""
        val notices = (page.result.warnings ?: emptyList()).joinToString("") { "> " + it.replace("\n", " ") + "\n\n" }
        heading + warning + notices + page.result.markdown
    }

    fun html(context: Context, pages: List<CloudOCRExportPage>, title: String): String {
        val script = context.assets.open("CloudOCRWeb/preview.js").use { it.readBytes().decodeToString() }
            .replace(Regex("</script", RegexOption.IGNORE_CASE), "<\\\\/script")
        val css = context.assets.open("CloudOCRWeb/katex.css").use { it.readBytes().decodeToString() }
        val payload = documentJson(pages, title, isoDates = false).toString()
            .replace("<", "\\u003c").replace(">", "\\u003e").replace("&", "\\u0026")
        return """<!doctype html><html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; font-src data:; img-src data:; connect-src 'none'; base-uri 'none'; form-action 'none'">
<style>$css
*{box-sizing:border-box}html{color-scheme:light}body{margin:0;padding:18px;color:#202428;background:#fff;font:16px/1.65 sans-serif;letter-spacing:0}
section{max-width:900px;margin:0 auto 32px;break-after:page}h2{font-size:16px;color:#59616a;margin:0 0 18px}p{overflow-wrap:anywhere}
.document-body{overflow-x:auto}table{border-collapse:collapse;max-width:100%;margin:12px 0}td,th{border:1px solid #b9c0c8;padding:6px 10px;overflow-wrap:anywhere}
th{background:#eef3f0}pre{white-space:pre-wrap;overflow-wrap:anywhere}img,svg{max-width:100%}.katex-display{overflow-x:auto;overflow-y:hidden;padding:6px 0}.warning{color:#a53a26;font-size:14px}
@media print{body{padding:0}section{max-width:none;margin:0;break-after:page}.document-body{overflow:visible}thead{display:table-header-group}tr,pre,.katex-display{break-inside:avoid}img{max-height:770px;object-fit:contain;break-inside:avoid}section:last-child{break-after:auto}}
</style></head><body><main id="content"></main>
<script type="application/json" id="ocr-data">$payload</script><script>$script</script>
</body></html>"""
    }

    /** Must be called from the main thread (WebView). */
    suspend fun write(context: Context, pages: List<CloudOCRExportPage>, title: String, format: CloudOCRExportFormat, destination: File) {
        destination.parentFile?.mkdirs()
        when (format) {
            CloudOCRExportFormat.markdown -> withContext(Dispatchers.IO) { destination.writeText(markdown(pages)) }
            CloudOCRExportFormat.json -> withContext(Dispatchers.IO) {
                val doc = documentJson(pages, title, isoDates = true)
                destination.writeText(prettyJson.encodeToString(JsonObject.serializer(), JsonObject(doc.toSortedMap())))
            }
            CloudOCRExportFormat.html -> {
                val source = withContext(Dispatchers.IO) { html(context, pages, title) }
                destination.writeText(CloudOCRRenderer.staticHTML(context, source))
            }
            CloudOCRExportFormat.pdf -> {
                val source = withContext(Dispatchers.IO) { html(context, pages, title) }
                CloudOCRRenderer.pdf(context, source, destination)
            }
        }
    }
}

object CloudOCRRenderer {
    private const val WIDTH = 539

    suspend fun staticHTML(context: Context, source: String): String = withDocument(context, source) { view ->
        val raw = evaluate(view, """(function(){
            const copy = document.documentElement.cloneNode(true);
            copy.querySelectorAll('script').forEach(n => n.remove());
            copy.querySelector('meta[http-equiv="Content-Security-Policy"]').content =
              "default-src 'none'; script-src 'none'; style-src 'unsafe-inline'; font-src data:; img-src data:; connect-src 'none'; base-uri 'none'; form-action 'none'";
            return '<!doctype html>' + copy.outerHTML; })()""")
        val html = runCatching { Json.decodeFromString<String>(raw) }.getOrNull()
        if (html.isNullOrEmpty()) throw CloudErrors.invalidResponse
        html
    }

    suspend fun pdf(context: Context, source: String, destination: File) = withDocument(context, source) { view ->
        evaluate(view, """(function(){ document.body.style.padding = '0';
            document.querySelectorAll('table, .katex-display').forEach(e => { if (e.scrollWidth > $WIDTH) e.style.zoom = String($WIDTH / e.scrollWidth); });
            return true; })()""")
        val attributes = PrintAttributes.Builder()
            .setMediaSize(PrintAttributes.MediaSize.ISO_A4)
            .setResolution(PrintAttributes.Resolution("pdf", "pdf", 300, 300))
            .setMinMargins(PrintAttributes.Margins(389, 500, 389, 500))
            .build()
        val ok = try {
            val adapter = view.createPrintDocumentAdapter("PageFlow")
            withTimeout(120_000) {
                suspendCoroutine { continuation ->
                    val fd = ParcelFileDescriptor.open(destination, ParcelFileDescriptor.MODE_CREATE or ParcelFileDescriptor.MODE_TRUNCATE or ParcelFileDescriptor.MODE_READ_WRITE)
                    PdfPrinter.print(adapter, attributes, fd) { success ->
                        runCatching { fd.close() }
                        continuation.resume(success)
                    }
                }
            }
        } catch (e: Throwable) {
            if (e is kotlinx.coroutines.CancellationException && e !is kotlinx.coroutines.TimeoutCancellationException) throw e
            false
        }
        if (!ok || destination.length() == 0L) drawnPdf(context, view, destination)
        if (destination.length() == 0L) { destination.delete(); throw CloudOCRException("增强 PDF 生成失败，请重试。") }
    }

    /** Fallback when the print adapter cannot be driven silently: draw the laid-out page into A4 sheets. */
    private suspend fun drawnPdf(context: Context, view: WebView, destination: File) {
        val density = context.resources.displayMetrics.density
        val cssHeight = evaluate(view, "document.documentElement.scrollHeight").toDoubleOrNull() ?: 0.0
        val w = view.width
        val h = kotlin.math.max(view.height, (cssHeight * density).toInt())
        view.measure(View.MeasureSpec.makeMeasureSpec(w, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(h, View.MeasureSpec.EXACTLY))
        view.layout(0, 0, w, h)
        delay(400)
        val scale = 539f / w
        val sliceHeight = (770f / scale).toInt()
        val pdf = android.graphics.pdf.PdfDocument()
        try {
            var offset = 0
            var number = 1
            while (offset < h && number <= 2000) {
                val page = pdf.startPage(android.graphics.pdf.PdfDocument.PageInfo.Builder(595, 842, number).create())
                val canvas = page.canvas
                canvas.translate(28f, 36f)
                canvas.clipRect(0f, 0f, 539f, 770f)
                canvas.scale(scale, scale)
                canvas.translate(0f, -offset.toFloat())
                view.draw(canvas)
                pdf.finishPage(page)
                offset += sliceHeight; number++
            }
            withContext(Dispatchers.IO) { destination.outputStream().use { pdf.writeTo(it) } }
        } finally { pdf.close() }
    }

    private suspend fun evaluate(view: WebView, script: String): String = suspendCoroutine { c ->
        view.evaluateJavascript(script) { c.resume(it ?: "null") }
    }

    @SuppressLint("SetJavaScriptEnabled")
    private suspend fun <T> withDocument(context: Context, source: String, output: suspend (WebView) -> T): T {
        val view = WebView(context)
        try {
            view.settings.javaScriptEnabled = true
            view.settings.allowFileAccess = false
            view.settings.allowContentAccess = false
            view.settings.blockNetworkLoads = true
            view.webViewClient = object : WebViewClient() {
                override fun shouldOverrideUrlLoading(view: WebView?, request: android.webkit.WebResourceRequest?) = true
            }
            val density = context.resources.displayMetrics.density
            val w = (WIDTH * density).toInt(); val h = (770 * density).toInt()
            view.measure(View.MeasureSpec.makeMeasureSpec(w, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(h, View.MeasureSpec.EXACTLY))
            view.layout(0, 0, w, h)
            view.loadDataWithBaseURL(null, source, "text/html", "utf-8", null)
            try {
                withTimeout(60_000) {
                    while (evaluate(view, "window.pageflowPreviewReady === true") != "true") delay(100)
                }
            } catch (e: Exception) { throw CloudOCRException("增强文档排版超时，请分批导出后重试。") }
            runCatching {
                withTimeout(15_000) {
                    evaluate(view, """(function(){ document.fonts.ready.then(()=>{ window.__pfFonts = true; }); return true; })()""")
                    while (evaluate(view, "window.__pfFonts === true") != "true") delay(100)
                }
            }
            return output(view)
        } finally {
            view.stopLoading()
            view.destroy()
        }
    }
}

