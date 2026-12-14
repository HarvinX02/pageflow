package cn.juanye.pageflow.data

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.net.Uri
import android.os.ParcelFileDescriptor
import cn.juanye.pageflow.cloud.CloudErrors
import cn.juanye.pageflow.cloud.CloudOCRExportFormat
import cn.juanye.pageflow.cloud.CloudOCRExportPage
import cn.juanye.pageflow.cloud.CloudOCRExporter
import cn.juanye.pageflow.cloud.CloudOCRSettings
import cn.juanye.pageflow.cloud.MiniCPMClient
import cn.juanye.pageflow.image.ImageEditProcessing
import cn.juanye.pageflow.model.MiniCPMRegion
import cn.juanye.pageflow.model.MiniCPMResult
import cn.juanye.pageflow.image.PageImageProcessor
import cn.juanye.pageflow.model.LibraryIndex
import cn.juanye.pageflow.model.OCRPageAnalysis
import cn.juanye.pageflow.model.PageImageFilter
import cn.juanye.pageflow.model.PagePoint
import cn.juanye.pageflow.model.RecycleReason
import cn.juanye.pageflow.model.RecycledScanItem
import cn.juanye.pageflow.model.ScanDocument
import cn.juanye.pageflow.model.ScanLibraryException
import cn.juanye.pageflow.model.ScanPage
import cn.juanye.pageflow.model.ScanWorkflow
import cn.juanye.pageflow.ocr.LocalOCREngine
import cn.juanye.pageflow.ocr.MarginalTextDetector
import cn.juanye.pageflow.ocr.OCRParagraphFormatter
import cn.juanye.pageflow.ocr.PageDuplicateDetector
import cn.juanye.pageflow.ocr.TextRecognition
import cn.juanye.pageflow.scan.ScanCapturePayload
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File
import java.io.FileOutputStream
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.UUID
import java.util.concurrent.Executors
import kotlin.math.max
import kotlin.math.min

data class LibraryState(
    val documents: List<ScanDocument> = emptyList(),
    val recycledItems: List<RecycledScanItem> = emptyList(),
    val activeDocumentID: String? = null,
    val lastError: String? = null,
    val pendingCaptureCount: Int = 0,
    val runningOCR: Set<String> = emptySet(),
    val failedOCR: Set<String> = emptySet(),
    val replacementTargetPageID: String? = null,
    val operationMessage: String? = null,
    val revision: Int = 0,
    /** pageID -> "排队中" / "识别中" / failure message. */
    val cloudStates: Map<String, CloudOCRState> = emptyMap(),
) {
    val activeDocument get() = documents.firstOrNull { it.id == activeDocumentID }
    val activePages get() = activeDocument?.pages ?: emptyList()
}

sealed class CloudOCRState {
    data object Queued : CloudOCRState()
    data object Recognizing : CloudOCRState()
    data class Failed(val message: String) : CloudOCRState()

    val isPending get() = this !is Failed
    val title get() = when (this) { Queued -> "增强识别排队中"; Recognizing -> "增强识别中"; is Failed -> message }
}

@Serializable
private data class CaptureRecovery(
    val document: ScanDocument,
    val pages: List<ScanPage>,
    val replacementPageID: String? = null,
)

class ScanLibrary(private val context: Context) {
    companion object {
        val json = Json { ignoreUnknownKeys = true; encodeDefaults = false; explicitNulls = false }
        fun newID() = UUID.randomUUID().toString().uppercase()
    }

    private val root = File(context.filesDir, "PageFlow").apply { mkdirs() }
    val pagesDir = File(root, "Pages").apply { mkdirs() }
    private val indexFile = File(root, "library.json")

    private val _state = MutableStateFlow(LibraryState())
    val state: StateFlow<LibraryState> = _state
    private val s get() = _state.value

    private val main = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val storageDispatcher = Executors.newSingleThreadExecutor().asCoroutineDispatcher()
    private val ocrDispatcher = Executors.newSingleThreadExecutor().asCoroutineDispatcher()
    private val saveDispatcher = Executors.newSingleThreadExecutor().asCoroutineDispatcher()
    private val ocrTokens = HashMap<String, String>()
    val cloud = CloudOCRSettings(context)
    private val cloudDispatcher = Executors.newSingleThreadExecutor().asCoroutineDispatcher()
    private val cloudQueue = ArrayDeque<CloudJob>()
    private val cloudTokens = HashMap<String, String>()
    private var cloudWorker: Job? = null
    private var cloudRequest: Job? = null
    private var activeCloudPageID: String? = null
    private class CloudJob(val pageID: String, val imageFileName: String, val region: MiniCPMRegion, val token: String)
    private val pendingByDocument = HashMap<String, Int>()

    init {
        var documents = emptyList<ScanDocument>()
        var recycled = emptyList<RecycledScanItem>()
        var activeID: String? = null
        var error: String? = null
        if (indexFile.exists()) {
            try {
                val index = json.decodeFromString<LibraryIndex>(indexFile.readText())
                documents = index.documents; recycled = index.recycledItems; activeID = index.activeDocumentID
            } catch (e: Exception) {
                val backup = File(root, "library-corrupt-${newID()}.json")
                indexFile.renameTo(backup)
                error = "原扫描目录无法读取，已备份为 ${backup.name}。"
            }
        }
        // Recover captures that were written but never entered an index.
        val known = (documents.flatMap { d -> d.pages.map { it.id } } + recycled.map { it.page.id }).toMutableSet()
        val docs = documents.toMutableList()
        root.listFiles { f -> f.name.startsWith("pending-capture-") && f.name.endsWith(".json") }?.forEach { file ->
            val recovery = runCatching { json.decodeFromString<CaptureRecovery>(file.readText()) }.getOrNull()
            if (recovery != null) {
                val pages = recovery.pages.filter { it.id !in known && File(pagesDir, it.imageFileName).exists() }
                if (pages.isNotEmpty()) {
                    known += pages.map { it.id }
                    val i = docs.indexOfFirst { it.id == recovery.document.id }
                    if (i >= 0) docs[i] = docs[i].copy(pages = docs[i].pages + pages,
                        pageOrder = (docs[i].pageOrder ?: docs[i].pages.map { it.id }) + pages.map { it.id })
                    else docs.add(0, recovery.document.copy(pages = pages, pageOrder = pages.map { it.id }))
                }
            }
            file.delete()
        }
        _state.value = LibraryState(docs, recycled, activeID?.takeIf { id -> docs.any { it.id == id } } ?: docs.firstOrNull()?.id, error)
        cloud.onRegionChanged = { cancelCloudOCR(null) }
        if (docs.isEmpty()) createDocument() else saveIndex()
        for (page in docs.flatMap { it.pages }) if (page.recognizedText == null) scheduleOCR(page)
    }

    // ---------------- Helpers ----------------

    private fun update(block: (LibraryState) -> LibraryState) {
        _state.value = block(_state.value).let { it.copy(revision = it.revision + 1) }
    }

    private fun updateDocument(id: String, block: (ScanDocument) -> ScanDocument) = update { st ->
        st.copy(documents = st.documents.map { if (it.id == id) block(it) else it })
    }

    fun setError(message: String?) = update { it.copy(lastError = message) }

    fun imageFile(page: ScanPage) = File(pagesDir, page.imageFileName)
    fun thumbnailFile(page: ScanPage) = File(pagesDir, page.imageFileName.removeSuffix(".jpg") + "-thumb.jpg")
    fun sourceFile(page: ScanPage) = File(pagesDir, page.sourceImageFileName ?: page.imageFileName)

    private fun saveIndex() {
        val st = s
        val snapshot = LibraryIndex(st.documents, st.activeDocumentID, st.recycledItems)
        main.launch(saveDispatcher) {
            val text = json.encodeToString(snapshot)
            val tmp = File(root, "library.json.tmp")
            FileOutputStream(tmp).use { it.write(text.toByteArray()); it.fd.sync() }
            if (!tmp.renameTo(indexFile)) { indexFile.delete(); tmp.renameTo(indexFile) }
        }
    }

    private fun defaultTitle(time: Long) = "扫描 " + SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.CHINA).format(Date(time))

    private fun newDocument(workflow: ScanWorkflow = ScanWorkflow.textRecognition): ScanDocument {
        val time = System.currentTimeMillis()
        return ScanDocument(newID(), defaultTitle(time), time, emptyList(), workflow = workflow)
    }

    private fun recycleItem(page: ScanPage, document: ScanDocument, index: Int, reason: RecycleReason) = RecycledScanItem(
        id = newID(), page = page, documentID = document.id, documentTitle = document.title, originalIndex = index,
        deletedAt = System.currentTimeMillis(), reason = reason, documentCreatedAt = document.createdAt,
        watermarkText = document.watermarkText, documentPageOrder = document.pageOrder ?: document.pages.map { it.id },
        documentTags = document.tags,
        documentWorkflow = document.workflow,
        documentFavorite = document.isFavorite,
    )

    private fun cleanedText(text: String, watermark: String?): String =
        if (watermark.isNullOrEmpty()) text else text.replace(watermark, "", ignoreCase = true).trim()

    // ---------------- Documents ----------------

    fun createDocument(workflow: ScanWorkflow = ScanWorkflow.textRecognition): String {
        val document = newDocument(workflow)
        update { it.copy(documents = listOf(document) + it.documents, activeDocumentID = document.id) }
        saveIndex()
        return document.id
    }

    fun startNewScan(workflow: ScanWorkflow) {
        check(s.pendingCaptureCount == 0) { "请等待扫描页保存完成。" }
        cancelReplacement()
        val draft = s.documents.firstOrNull {
            it.workflow == workflow && it.pages.isEmpty() && it.tags.isEmpty() && !it.isFavorite &&
                it.pageOrder.isNullOrEmpty() && it.watermarkText == null && it.title == defaultTitle(it.createdAt)
        }
        if (draft != null) selectDocument(draft.id) else createDocument(workflow)
    }

    fun toggleFavorite(id: String) {
        updateDocument(id) { it.copy(isFavorite = !it.isFavorite) }
        saveIndex()
    }

    fun openWorkflow(workflow: ScanWorkflow) {
        check(s.pendingCaptureCount == 0) { "请等待扫描页保存完成。" }
        cancelReplacement()
        if (s.activeDocument?.workflow == workflow) return
        s.documents.firstOrNull { it.workflow == workflow }?.let { selectDocument(it.id) }
            ?: createDocument(workflow)
    }

    fun selectDocument(id: String) {
        if (s.documents.none { it.id == id }) return
        update { it.copy(activeDocumentID = id) }
        saveIndex()
    }

    fun removeDocument(id: String) {
        val document = s.documents.firstOrNull { it.id == id } ?: throw ScanLibraryException("扫描任务已不存在。")
        if ((pendingByDocument[id] ?: 0) > 0) throw ScanLibraryException("扫描页仍在保存，请稍后再试。")
        update { st ->
            val items = document.pages.mapIndexed { i, p -> recycleItem(p, document, i, RecycleReason.documentDeleted) }
            var docs = st.documents.filter { it.id != id }
            var active = if (st.activeDocumentID == id) docs.firstOrNull()?.id else st.activeDocumentID
            if (docs.isEmpty()) { val d = newDocument(); docs = listOf(d); active = d.id }
            st.copy(documents = docs, activeDocumentID = active, recycledItems = st.recycledItems + items,
                failedOCR = st.failedOCR - document.pages.map { it.id }.toSet())
        }
        document.pages.forEach { ocrTokens.remove(it.id) }
        cancelCloudOCR(document.pages.map { it.id }.toSet())
        saveIndex()
    }

    fun renameDocument(id: String, title: String) {
        val trimmed = title.trim()
        if (trimmed.isEmpty()) return
        updateDocument(id) { it.copy(title = trimmed) }
        saveIndex()
    }

    fun updateTags(id: String, tags: List<String>) {
        val cleaned = LinkedHashSet<String>()
        for (t in tags) { val x = t.trim().take(40); if (x.isNotEmpty()) cleaned += x; if (cleaned.size == 30) break }
        updateDocument(id) { it.copy(tags = cleaned.toList()) }
        saveIndex()
    }

    fun searchDocuments(query: String): List<ScanDocument> {
        val terms = query.split(Regex("\\s+")).filter { it.isNotEmpty() }
        if (terms.isEmpty()) return s.documents
        return s.documents.filter { d ->
            val text = (listOf(d.title) + d.tags + d.pages.mapNotNull { it.recognizedText }).joinToString("\n")
            terms.all { text.contains(it, ignoreCase = true) }
        }
    }

    // ---------------- Capture ----------------

    fun requestReplacement(pageID: String) {
        if (s.activePages.none { it.id == pageID } || s.pendingCaptureCount > 0) throw ScanLibraryException("所选扫描页已变化，请重新选择。")
        update { it.copy(replacementTargetPageID = pageID) }
    }

    fun cancelReplacement() = update { it.copy(replacementTargetPageID = null) }

    /** Saves a camera capture (optionally split into two leaves) and queues OCR. */
    fun enqueueCapture(payload: ScanCapturePayload, onDone: (Result<Int>) -> Unit) {
        val replacementID = s.replacementTargetPageID
        val document = (if (replacementID == null) s.activeDocument else s.documents.firstOrNull { d -> d.pages.any { it.id == replacementID } })
            ?: return onDone(Result.failure(ScanLibraryException("请先新建扫描文档。")))
        if (s.pendingCaptureCount >= 4) {
            setError("扫描处理稍慢，请等已扫描页面保存后继续翻页。")
            return onDone(Result.failure(ScanLibraryException("扫描处理稍慢，请等已扫描页面保存后继续翻页。")))
        }
        beginPending(document.id)
        main.launch {
            val result = runCatching {
                withContext(storageDispatcher) {
                    val sourceName = "source-${newID()}.jpg"
                    File(pagesDir, sourceName).writeBytes(payload.originalJpeg)
                    if (document.workflow == ScanWorkflow.documentScan) {
                        val id = newID()
                        val page = ScanPage(id = id, capturedAt = System.currentTimeMillis(), imageFileName = "$id.jpg",
                            sourceImageFileName = sourceName, cropCorners = payload.greenCorners, imageFilter = PageImageFilter.enhanced)
                        val recoveryFile = File(root, "pending-capture-${newID()}.json")
                        recoveryFile.writeText(json.encodeToString(CaptureRecovery(document.copy(pages = emptyList()), listOf(page), replacementID)))
                        val enhanced = ImageEditProcessing.render(File(pagesDir, sourceName), payload.greenCorners, 0, PageImageFilter.enhanced)
                        try { writePageImage(enhanced, page) } finally { enhanced.recycle(); payload.croppedImage.recycle() }
                        return@withContext listOf(page) to recoveryFile
                    }
                    val prepared = PageImageProcessor.prepareWithRegions(payload.croppedImage, payload.splitSpread && replacementID == null)
                    val recoveryFile = File(root, "pending-capture-${newID()}.json")
                    val pages = ArrayList<ScanPage>()
                    for (leaf in prepared) {
                        val id = newID()
                        val page = ScanPage(
                            id = id, capturedAt = System.currentTimeMillis(), imageFileName = "$id.jpg",
                            autoReviewPending = replacementID == null, sourceImageFileName = sourceName,
                            cropCorners = PageImageProcessor.sourceCorners(leaf.cornersInInput, payload.greenCorners).takeIf { it.size == 4 },
                        )
                        recoveryFile.writeText(json.encodeToString(CaptureRecovery(document.copy(pages = emptyList()), pages + page, replacementID)))
                        writePageImage(leaf.image, page)
                        pages.add(page)
                    }
                    pages to recoveryFile
                }
            }
            endPending(document.id)
            result.onSuccess { (pages, recoveryFile) ->
                insertPreparedPages(document.id, pages, replacementID)
                saveIndex()
                recoveryFile.delete()
                if (replacementID != null) update { it.copy(replacementTargetPageID = null) }
                pages.forEach { scheduleOCR(it) }
                onDone(Result.success(pages.size))
            }.onFailure {
                setError("保存扫描页失败：${it.message}")
                onDone(Result.failure(it))
            }
        }
    }

    private fun beginPending(documentID: String) {
        pendingByDocument[documentID] = (pendingByDocument[documentID] ?: 0) + 1
        update { it.copy(pendingCaptureCount = it.pendingCaptureCount + 1) }
    }

    private fun endPending(documentID: String) {
        pendingByDocument[documentID] = max(0, (pendingByDocument[documentID] ?: 1) - 1)
        update { it.copy(pendingCaptureCount = max(0, it.pendingCaptureCount - 1)) }
    }

    private fun writePageImage(image: Bitmap, page: ScanPage) {
        FileOutputStream(imageFile(page)).use { image.compress(Bitmap.CompressFormat.JPEG, 93, it) }
        val scale = min(1.0, 320.0 / max(image.width, image.height))
        val thumb = Bitmap.createScaledBitmap(image, max(1, (image.width * scale).toInt()), max(1, (image.height * scale).toInt()), true)
        FileOutputStream(thumbnailFile(page)).use { thumb.compress(Bitmap.CompressFormat.JPEG, 78, it) }
        if (thumb !== image) thumb.recycle()
    }

    private fun insertPreparedPages(documentID: String, pages: List<ScanPage>, replacing: String?) = update { st ->
        val docs = st.documents.toMutableList()
        val di = docs.indexOfFirst { it.id == documentID }
        if (di < 0) return@update st
        val d = docs[di]
        var recycled = st.recycledItems
        val position = replacing?.let { r -> d.pages.indexOfFirst { it.id == r } } ?: -1
        val newDoc = if (position >= 0) {
            recycled = recycled + recycleItem(d.pages[position], d, position, RecycleReason.replaced)
            val order = (d.pageOrder ?: d.pages.map { it.id }).toMutableList()
            val at = min((order.indexOf(replacing).takeIf { it >= 0 } ?: position) + 1, order.size)
            order.addAll(at, pages.map { it.id })
            d.copy(pages = d.pages.toMutableList().apply { removeAt(position); addAll(position, pages) }, pageOrder = order)
        } else {
            d.copy(pages = d.pages + pages, pageOrder = (d.pageOrder ?: d.pages.map { it.id }) + pages.map { it.id })
        }
        docs[di] = newDoc
        st.copy(documents = docs, recycledItems = recycled)
    }.also { replacing?.let { ocrTokens.remove(it); cancelCloudOCR(setOf(it)) } }

    // ---------------- OCR ----------------

    private fun scheduleOCR(page: ScanPage) {
        if (s.documents.any { it.workflow == ScanWorkflow.documentScan && it.pages.any { p -> p.id == page.id } }) return
        val token = newID()
        ocrTokens[page.id] = token
        update { it.copy(runningOCR = it.runningOCR + page.id) }
        val file = imageFile(page)
        val engine = LocalOCREngine.current(context)
        main.launch {
            val result = withContext(ocrDispatcher) {
                runCatching {
                    val bitmap = BitmapFactory.decodeFile(file.path) ?: throw ScanLibraryException("无法读取扫描图像。")
                    try { TextRecognition.analyze(context, bitmap, engine) } finally { bitmap.recycle() }
                }
            }
            finishOCR(page.id, token, result)
        }
    }

    private fun finishOCR(pageID: String, token: String, result: Result<OCRPageAnalysis>) {
        update { it.copy(runningOCR = it.runningOCR - pageID) }
        if (ocrTokens[pageID] != token) return
        ocrTokens.remove(pageID)
        val st = s
        val di = st.documents.indexOfFirst { d -> d.pages.any { it.id == pageID } }
        if (di < 0) return
        val document = st.documents[di]
        val pi = document.pages.indexOfFirst { it.id == pageID }
        val page = document.pages[pi]
        if (page.recognizedText != null || page.isTextManuallyEdited) return
        result.onSuccess { analysis ->
            val shouldReview = page.autoReviewPending
            val updated = page.copy(analysis = analysis, autoReviewPending = false,
                recognizedText = cleanedText(analysis.text, document.watermarkText))
            val previous = document.pages.take(pi).takeLast(2).mapNotNull { it.analysis }
            val duplicate = shouldReview && previous.any {
                PageDuplicateDetector.isRecentDuplicate(analysis, it) || PageDuplicateDetector.isDuplicate(analysis, it)
            }
            update { cur ->
                val docs = cur.documents.toMutableList()
                val i = docs.indexOfFirst { it.id == document.id }
                if (i < 0) return@update cur
                var d = docs[i]
                var recycled = cur.recycledItems
                d = d.copy(pages = d.pages.map { if (it.id == pageID) updated else it })
                if (duplicate) {
                    val at = d.pages.indexOfFirst { it.id == pageID }
                    recycled = recycled + recycleItem(updated, d, at, RecycleReason.duplicate)
                    d = d.copy(pages = d.pages.filter { it.id != pageID })
                }
                docs[i] = reformatted(d)
                cur.copy(documents = docs, recycledItems = recycled, failedOCR = cur.failedOCR - pageID)
            }
            saveIndex()
            if (duplicate) cancelCloudOCR(setOf(pageID)) else automaticallyEnhance(pageID)
        }.onFailure { e ->
            update { it.copy(failedOCR = it.failedOCR + pageID, lastError = "第 ${pi + 1} 页文字识别失败：${e.message}") }
            automaticallyEnhance(pageID)
        }
    }

    private fun reformatted(d: ScanDocument): ScanDocument {
        val repeated = MarginalTextDetector.repeatedTexts(d.pages.mapNotNull { it.analysis })
        return d.copy(pages = d.pages.map { p ->
            val a = p.analysis
            if (p.isTextManuallyEdited || p.recognizedText == null || a == null) p
            else p.copy(recognizedText = cleanedText(OCRParagraphFormatter.format(a.lines, repeated), d.watermarkText))
        })
    }

    fun retryOCR(pageID: String) {
        val page = s.documents.flatMap { it.pages }.firstOrNull { it.id == pageID } ?: return
        val reset = page.copy(recognizedText = null, isTextManuallyEdited = false, layoutTextEdited = null, autoReviewPending = false)
        update { st -> st.copy(failedOCR = st.failedOCR - pageID, documents = st.documents.map { d -> d.copy(pages = d.pages.map { if (it.id == pageID) reset else it }) }) }
        saveIndex()
        scheduleOCR(reset)
    }

    fun reprocessActiveDocumentOCR() {
        val d = s.activeDocument ?: return
        val pages = d.pages.filter { !it.isTextManuallyEdited }.map { it.copy(recognizedText = null, autoReviewPending = false) }
        val ids = pages.associateBy { it.id }
        updateDocument(d.id) { doc -> doc.copy(pages = doc.pages.map { ids[it.id] ?: it }) }
        update { it.copy(failedOCR = it.failedOCR - ids.keys) }
        saveIndex()
        pages.forEach { scheduleOCR(it) }
    }

    fun updateRecognizedText(pageID: String, text: String) {
        update { st -> st.copy(documents = st.documents.map { d -> d.copy(pages = d.pages.map {
            if (it.id == pageID) it.copy(recognizedText = text, isTextManuallyEdited = true, layoutTextEdited = false, autoReviewPending = false) else it
        }) }) }
        ocrTokens.remove(pageID)
        saveIndex()
    }

    fun updateOCRLine(pageID: String, index: Int, text: String) {
        val d = s.documents.firstOrNull { doc -> doc.pages.any { it.id == pageID } } ?: return
        val page = d.pages.first { it.id == pageID }
        val analysis = page.analysis ?: return
        if (index !in analysis.lines.indices) return
        val lines = analysis.lines.toMutableList()
        lines[index] = lines[index].copy(text = text.trim(), confidence = 1f, alternatives = emptyList())
        val updatedText = OCRParagraphFormatter.format(lines)
        val updated = page.copy(analysis = analysis.copy(lines = lines, text = updatedText),
            recognizedText = cleanedText(updatedText, d.watermarkText), isTextManuallyEdited = true,
            layoutTextEdited = true, autoReviewPending = false)
        updateDocument(d.id) { doc -> doc.copy(pages = doc.pages.map { if (it.id == pageID) updated else it }) }
        ocrTokens.remove(pageID)
        saveIndex()
    }

    fun removeWatermarkText(phrase: String) {
        val trimmed = phrase.trim()
        val d = s.activeDocument ?: return
        if (trimmed.isEmpty()) return
        updateDocument(d.id) { doc -> reformatted(doc.copy(watermarkText = trimmed)).let { r ->
            r.copy(pages = r.pages.map { p -> if (p.isTextManuallyEdited) p.copy(recognizedText = p.recognizedText?.let { cleanedText(it, trimmed) }) else p })
        } }
        saveIndex()
    }

    fun clearWatermarkText() {
        val d = s.activeDocument ?: return
        updateDocument(d.id) { reformatted(it.copy(watermarkText = null)) }
        saveIndex()
    }

    // ---------------- Pages / recycle bin ----------------

    fun removePages(ids: Set<String>) {
        val d = s.activeDocument ?: throw ScanLibraryException("请先新建扫描文档。")
        if ((pendingByDocument[d.id] ?: 0) > 0) throw ScanLibraryException("扫描页仍在保存，请稍后再试。")
        if (ids.isEmpty()) return
        update { st ->
            val order = d.pageOrder ?: d.pages.map { it.id }
            val base = d.copy(pageOrder = order)
            val items = d.pages.mapIndexedNotNull { i, p -> if (p.id in ids) recycleItem(p, base, i, RecycleReason.userDeleted) else null }
            val newDoc = reformatted(base.copy(pages = d.pages.filter { it.id !in ids }))
            st.copy(documents = st.documents.map { if (it.id == d.id) newDoc else it },
                recycledItems = st.recycledItems + items, failedOCR = st.failedOCR - ids)
        }
        ids.forEach { ocrTokens.remove(it) }
        cancelCloudOCR(ids)
        saveIndex()
    }

    fun movePage(from: Int, to: Int) {
        val d = s.activeDocument ?: return
        if (from !in d.pages.indices || to !in d.pages.indices || from == to) return
        val pages = d.pages.toMutableList().apply { add(to, removeAt(from)) }
        // Keep recycled pages' positions: rebuild order with live pages in the new order.
        val live = pages.map { it.id }
        val oldOrder = d.pageOrder ?: d.pages.map { it.id }
        val liveSet = live.toSet()
        val iterator = live.iterator()
        val order = oldOrder.map { if (it in liveSet) iterator.next() else it }
        updateDocument(d.id) { reformatted(it.copy(pages = pages, pageOrder = order)) }
        saveIndex()
    }

    fun restoreItems(ids: Set<String>) {
        val selected = s.recycledItems.filter { it.id in ids }
        if (selected.size != ids.size) throw ScanLibraryException("所选扫描页已变化，请重新选择。")
        if (!selected.all { imageFile(it.page).exists() }) throw ScanLibraryException("扫描原图不存在，无法恢复。")
        val needsOCR = ArrayList<ScanPage>()
        update { st ->
            val docs = st.documents.toMutableList()
            for (item in selected.sortedBy { it.originalIndex }) {
                if (docs.none { it.id == item.documentID }) {
                    docs.add(0, ScanDocument(item.documentID, item.documentTitle, item.documentCreatedAt, emptyList(),
                        item.watermarkText, item.documentPageOrder, item.documentTags ?: emptyList(), item.documentWorkflow, item.documentFavorite))
                }
                val i = docs.indexOfFirst { it.id == item.documentID }
                val d = docs[i]
                val page = item.page.copy(autoReviewPending = false)
                val order = (d.pageOrder ?: d.pages.map { it.id }).toMutableList()
                for (id in item.documentPageOrder) if (id !in order) order.add(id)
                if (page.id !in order) order.add(min(item.originalIndex, order.size), page.id)
                val pages = if (d.pages.any { it.id == page.id }) d.pages
                    else (d.pages + page).sortedBy { p -> order.indexOf(p.id).let { if (it < 0) Int.MAX_VALUE else it } }
                docs[i] = d.copy(pages = pages, pageOrder = order)
                if (page.recognizedText == null) needsOCR.add(page)
            }
            val touched = selected.map { it.documentID }.toSet()
            st.copy(documents = docs.map { if (it.id in touched) reformatted(it) else it },
                recycledItems = st.recycledItems.filter { it.id !in ids },
                activeDocumentID = selected.firstOrNull()?.documentID ?: st.activeDocumentID)
        }
        saveIndex()
        needsOCR.forEach { scheduleOCR(it) }
    }

    fun permanentlyDelete(ids: Set<String>) {
        val removed = s.recycledItems.filter { it.id in ids }
        update { st -> st.copy(recycledItems = st.recycledItems.filter { it.id !in ids }) }
        saveIndex()
        val retained = referencedFileNames()
        val names = removed.flatMap { filesFor(it.page) }.toSet() - retained
        main.launch(storageDispatcher) { names.forEach { File(pagesDir, it).delete() } }
    }

    private fun filesFor(p: ScanPage) = listOfNotNull(p.imageFileName, p.imageFileName.removeSuffix(".jpg") + "-thumb.jpg", p.sourceImageFileName)

    private fun referencedFileNames(): Set<String> =
        (s.documents.flatMap { it.pages } + s.recycledItems.map { it.page }).flatMap { filesFor(it) }.toSet()

    // ---------------- Image edits ----------------

    fun enqueueImageEdit(pageID: String, corners: List<PagePoint>? = null, quarterTurns: Int? = null,
                         filter: PageImageFilter? = null, onDone: (Result<String>) -> Unit) {
        val d = s.documents.firstOrNull { doc -> doc.pages.any { it.id == pageID } }
            ?: return onDone(Result.failure(ScanLibraryException("所选扫描页已变化，请重新选择。")))
        if ((pendingByDocument[d.id] ?: 0) > 0) return onDone(Result.failure(ScanLibraryException("扫描页仍在保存，请稍后再试。")))
        val old = d.pages.first { it.id == pageID }
        val originalName = old.sourceImageFileName ?: old.imageFileName
        val sourceValid = File(pagesDir, originalName).exists()
        val sourceName = if (sourceValid) originalName else old.imageFileName
        val chosenCorners = corners ?: (if (sourceValid) old.cropCorners else null) ?: PagePoint.fullPage
        if (!ImageEditProcessing.validCorners(chosenCorners)) return onDone(Result.failure(ScanLibraryException("请让四角按顺序围成完整区域，避免交叉或裁剪范围过小。")))
        val turns = (((quarterTurns ?: old.rotationQuarterTurns ?: 0) % 4) + 4) % 4
        val chosenFilter = if (d.workflow == ScanWorkflow.documentScan) PageImageFilter.enhanced else filter ?: old.imageFilter ?: PageImageFilter.original
        beginPending(d.id)
        main.launch {
            val result = runCatching {
                withContext(storageDispatcher) {
                    val image = ImageEditProcessing.render(File(pagesDir, sourceName), chosenCorners, turns, chosenFilter)
                    val id = newID()
                    val page = ScanPage(id = id, capturedAt = old.capturedAt, imageFileName = "$id.jpg",
                        recognizedText = if (old.isTextManuallyEdited) old.recognizedText else null,
                        isTextManuallyEdited = old.isTextManuallyEdited, sourceImageFileName = sourceName,
                        cropCorners = chosenCorners, rotationQuarterTurns = turns, imageFilter = chosenFilter, layoutTextEdited = false)
                    writePageImage(image, page)
                    image.recycle()
                    page
                }
            }
            endPending(d.id)
            result.onSuccess { page ->
                insertPreparedPages(d.id, listOf(page), pageID)
                saveIndex()
                if (page.recognizedText == null) scheduleOCR(page) else automaticallyEnhance(page.id)
                onDone(Result.success(page.id))
            }.onFailure { onDone(Result.failure(it)) }
        }
    }

    // ---------------- Import ----------------

    data class ImportSummary(val importedPages: Int, val failures: List<String>)

    fun enqueueImport(uris: List<Uri>, workflow: ScanWorkflow = ScanWorkflow.textRecognition, onDone: (ImportSummary) -> Unit) {
        val documentID = createDocument(workflow)
        val document = s.documents.first { it.id == documentID }
        beginPending(documentID)
        update { it.copy(operationMessage = "正在导入") }
        main.launch {
            var imported = 0
            val failures = ArrayList<String>()
            for ((index, uri) in uris.withIndex()) {
                update { it.copy(operationMessage = "正在导入 ${index + 1} / ${uris.size}") }
                val pages = runCatching {
                    withContext(storageDispatcher) {
                        val type = context.contentResolver.getType(uri) ?: ""
                        val bitmaps: Sequence<Bitmap> = if (type == "application/pdf") pdfPages(uri) else sequenceOf(decodeUri(uri))
                        val out = ArrayList<ScanPage>()
                        for (bitmap in bitmaps) {
                            val id = newID()
                            val sourceName = "source-${newID()}.jpg"
                            val fileScan = workflow == ScanWorkflow.documentScan
                            try {
                                val source = File(pagesDir, sourceName)
                                FileOutputStream(source).use { check(bitmap.compress(Bitmap.CompressFormat.JPEG, 95, it)) }
                                val page = ScanPage(id = id, capturedAt = System.currentTimeMillis(), imageFileName = "$id.jpg",
                                    sourceImageFileName = sourceName, cropCorners = PagePoint.fullPage,
                                    imageFilter = if (fileScan) PageImageFilter.enhanced else null)
                                if (fileScan) {
                                    val enhanced = ImageEditProcessing.render(source, PagePoint.fullPage, 0, PageImageFilter.enhanced)
                                    try { writePageImage(enhanced, page) } finally { enhanced.recycle() }
                                } else writePageImage(bitmap, page)
                                out.add(page)
                            } finally { bitmap.recycle() }
                        }
                        out
                    }
                }
                pages.onSuccess { list ->
                    insertPreparedPages(document.id, list, null)
                    saveIndex()
                    list.forEach { scheduleOCR(it) }
                    imported += list.size
                }.onFailure { failures.add("第 ${index + 1} 项：${it.message ?: "无法读取"}") }
            }
            endPending(documentID)
            update { it.copy(operationMessage = null) }
            onDone(ImportSummary(imported, failures))
        }
    }

    private fun decodeUri(uri: Uri): Bitmap {
        val bytes = context.contentResolver.openInputStream(uri)?.use { it.readBytes() } ?: throw ScanLibraryException("无法读取文件")
        val bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size) ?: throw ScanLibraryException("不是可识别的图片")
        val turns = runCatching {
            when (androidx.exifinterface.media.ExifInterface(bytes.inputStream()).getAttributeInt(
                androidx.exifinterface.media.ExifInterface.TAG_ORIENTATION, 1)) { 6 -> 1; 3 -> 2; 8 -> 3; else -> 0 }
        }.getOrDefault(0)
        return TextRecognition.rotate(bitmap, turns)
    }

    private fun pdfPages(uri: Uri): Sequence<Bitmap> = sequence {
        val fd: ParcelFileDescriptor = context.contentResolver.openFileDescriptor(uri, "r") ?: throw ScanLibraryException("无法读取 PDF")
        fd.use { descriptor ->
            PdfRenderer(descriptor).use { renderer ->
                for (i in 0 until renderer.pageCount) {
                    val bitmap = renderer.openPage(i).use { page ->
                        val scale = min(3.0, 2400.0 / max(page.width, page.height))
                        val b = Bitmap.createBitmap(max(1, (page.width * scale).toInt()), max(1, (page.height * scale).toInt()), Bitmap.Config.ARGB_8888)
                        b.eraseColor(Color.WHITE)
                        page.render(b, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                        b
                    }
                    yield(bitmap)
                }
            }
        }
    }

    // ---------------- Cloud enhancement (MiniCPM / OXR) ----------------

    fun enhancePages(ids: Set<String>, replacingResults: Boolean = false) {
        val pages = s.documents.flatMap { it.pages }.filter { it.id in ids }
        if (pages.isEmpty() || pages.size != ids.size) throw ScanLibraryException("所选扫描页已变化，请重新选择。")
        enqueueCloudOCR(pages, replacingResults)
    }

    private fun enqueueCloudOCR(pages: List<ScanPage>, replacingResults: Boolean) {
        val settings = cloud.state.value
        if (!settings.uploadAuthorized) throw CloudErrors.consentRequired
        if (!cloud.isReady) throw CloudErrors.missingKey
        val candidates = pages.filter { s.cloudStates[it.id]?.isPending != true && (replacingResults || it.enhancement(settings.region) == null) }
        val pending = s.cloudStates.values.count { it.isPending }
        if (pending + candidates.size > 100) throw CloudErrors.queueFull
        val states = s.cloudStates.toMutableMap()
        for (page in candidates) {
            val token = newID()
            cloudTokens[page.id] = token
            states[page.id] = CloudOCRState.Queued
            cloudQueue.addLast(CloudJob(page.id, page.imageFileName, settings.region, token))
        }
        update { it.copy(cloudStates = states) }
        startCloudWorker()
    }

    private fun automaticallyEnhance(pageID: String) {
        if (s.documents.any { it.workflow == ScanWorkflow.documentScan && it.pages.any { p -> p.id == pageID } }) return
        val settings = cloud.state.value
        val page = s.documents.flatMap { it.pages }.firstOrNull { it.id == pageID } ?: return
        if (!settings.automaticallyEnhance || !settings.uploadAuthorized || page.enhancement(settings.region) != null) return
        try { enqueueCloudOCR(listOf(page), false) }
        catch (e: Exception) { update { it.copy(cloudStates = it.cloudStates + (pageID to CloudOCRState.Failed(e.message ?: "增强识别失败"))) } }
    }

    fun cancelCloudOCR(ids: Set<String>?) {
        val targets = ids ?: (s.cloudStates.keys + cloudTokens.keys)
        cloudQueue.removeAll { it.pageID in targets }
        targets.forEach { cloudTokens.remove(it) }
        update { it.copy(cloudStates = it.cloudStates - targets) }
        if (activeCloudPageID != null && activeCloudPageID in targets) cloudRequest?.cancel()
    }

    fun clearCloudFailure(pageID: String) = update { st ->
        if (st.cloudStates[pageID] is CloudOCRState.Failed) st.copy(cloudStates = st.cloudStates - pageID) else st
    }

    private fun startCloudWorker() {
        if (cloudWorker?.isActive == true || cloudQueue.isEmpty()) return
        cloudWorker = main.launch {
            while (cloudQueue.isNotEmpty()) {
                val job = cloudQueue.removeFirst()
                if (cloudTokens[job.pageID] != job.token) continue
                val settings = cloud.state.value
                val page = s.documents.flatMap { it.pages }.firstOrNull { it.id == job.pageID }
                if (!settings.uploadAuthorized || job.region != settings.region || page == null || page.imageFileName != job.imageFileName) {
                    cloudTokens.remove(job.pageID)
                    update { it.copy(cloudStates = it.cloudStates - job.pageID) }
                    continue
                }
                activeCloudPageID = job.pageID
                update { it.copy(cloudStates = it.cloudStates + (job.pageID to CloudOCRState.Recognizing)) }
                val key = cloud.apiKey(job.region) ?: ""
                val file = imageFile(page)
                val request = main.async(cloudDispatcher) { MiniCPMClient.recognize(file, job.region, key) }
                cloudRequest = request
                val result = runCatching { request.await() }
                cloudRequest = null
                activeCloudPageID = null
                result.onSuccess { finishCloudOCR(it, job) }.onFailure { e ->
                    if (cloudTokens[job.pageID] == job.token) {
                        cloudTokens.remove(job.pageID)
                        val message = if (e is kotlinx.coroutines.CancellationException) "增强识别已取消" else (e.message ?: "增强识别失败")
                        update { it.copy(cloudStates = it.cloudStates + (job.pageID to CloudOCRState.Failed(message))) }
                    }
                }
            }
        }
    }

    private fun finishCloudOCR(result: MiniCPMResult, job: CloudJob) {
        if (cloudTokens[job.pageID] != job.token) return
        cloudTokens.remove(job.pageID)
        update { it.copy(cloudStates = it.cloudStates - job.pageID) }
        val settings = cloud.state.value
        if (!settings.uploadAuthorized || job.region != settings.region) return
        update { st -> st.copy(documents = st.documents.map { d -> d.copy(pages = d.pages.map {
            if (it.id == job.pageID && it.imageFileName == job.imageFileName) it.withEnhancement(result, job.region) else it
        }) }) }
        saveIndex()
    }

    /** Main thread: the PDF/HTML renderers use a WebView. */
    suspend fun exportEnhanced(pageIDs: Set<String>?, format: CloudOCRExportFormat): File {
        val document = s.activeDocument ?: throw ScanLibraryException("请先新建扫描文档。")
        val region = cloud.region
        val selected = document.pages.withIndex().filter { pageIDs?.contains(it.value.id) ?: true }
        if (selected.isEmpty()) throw ScanLibraryException("当前文档还没有扫描页。")
        if (selected.any { it.value.enhancement(region) == null }) throw CloudErrors.incompleteDocument
        val pages = selected.map { CloudOCRExportPage(it.index + 1, it.value.enhancement(region)!!) }
        val name = document.title.replace(Regex("[\\\\/:*?\"<>|\\s]+"), "_").take(60).ifEmpty { "PageFlow" }
        val file = File(Exporters.exportDir(context), "$name-增强.${format.fileExtension}")
        CloudOCRExporter.write(context, pages, document.title, format, file)
        return file
    }

    // ---------------- Backup / restore ----------------

    suspend fun backupDocument(documentID: String): File {
        if (s.pendingCaptureCount > 0) throw ScanLibraryException("扫描页仍在保存，请稍后再试。")
        val document = s.documents.firstOrNull { it.id == documentID } ?: throw ScanLibraryException("扫描任务已不存在。")
        val recycled = s.recycledItems.filter { it.documentID == documentID }
        update { it.copy(operationMessage = "正在备份原图和文字") }
        try {
            val name = document.title.replace(Regex("[\\\\/:*?\"<>|\\s]+"), "_").take(60).ifEmpty { "PageFlow" }
            val file = File(Exporters.exportDir(context), "$name.pageflowbackup")
            withContext(storageDispatcher) { DocumentArchive.write(document, recycled, pagesDir, file) }
            return file
        } finally { update { it.copy(operationMessage = null) } }
    }

    suspend fun restoreBackup(uri: Uri): String {
        if (s.pendingCaptureCount > 0) throw ScanLibraryException("扫描页仍在保存，请稍后再试。")
        update { it.copy(operationMessage = "正在验证和恢复备份") }
        val staging = File(root, "restore-staging-${newID()}")
        try {
            val (document, recycled) = withContext(storageDispatcher) {
                val pkg = context.contentResolver.openInputStream(uri)?.use { DocumentArchive.read(it.buffered(1 shl 20), staging) }
                    ?: throw ScanLibraryException("无法读取备份文件")
                val allPages = pkg.document.pages + pkg.recycledItems.map { it.page }
                val pageIDs = allPages.associate { it.id to newID() }
                val files = pkg.assets.associate { it.name to "restored-${newID()}.jpg" }.toMutableMap()
                for (page in allPages) {
                    val thumb = page.imageFileName.substringBeforeLast('.') + "-thumb.jpg"
                    val newImage = files[page.imageFileName]
                    if (files[thumb] != null && newImage != null) files[thumb] = newImage.removeSuffix(".jpg") + "-thumb.jpg"
                }
                fun mapped(p: ScanPage) = p.copy(id = pageIDs.getValue(p.id), imageFileName = files.getValue(p.imageFileName),
                    autoReviewPending = false, sourceImageFileName = p.sourceImageFileName?.let { files[it] })
                val id = newID()
                val order = (pkg.document.pageOrder ?: allPages.map { it.id }).mapNotNull { pageIDs[it] }.toMutableList()
                for (v in allPages.mapNotNull { pageIDs[it.id] }) if (v !in order) order.add(v)
                val document = pkg.document.copy(id = id, title = pkg.document.title + " · 恢复", pages = pkg.document.pages.map(::mapped), pageOrder = order)
                val recycled = pkg.recycledItems.map { it.copy(id = newID(), page = mapped(it.page), documentID = id,
                    documentTitle = document.title, documentCreatedAt = document.createdAt, documentPageOrder = order, documentTags = document.tags) }
                for ((old, new) in files) File(staging, old).copyTo(File(pagesDir, new), overwrite = false)
                // Backups made without thumbnails still need grid previews.
                for (page in document.pages + recycled.map { it.page }) if (!thumbnailFile(page).exists()) {
                    ImageEditProcessing.decodeSampled(imageFile(page), 640)?.let { b ->
                        val scale = min(1.0, 320.0 / max(b.width, b.height))
                        val t = Bitmap.createScaledBitmap(b, max(1, (b.width * scale).toInt()), max(1, (b.height * scale).toInt()), true)
                        FileOutputStream(thumbnailFile(page)).use { t.compress(Bitmap.CompressFormat.JPEG, 78, it) }
                    }
                }
                document to recycled
            }
            update { it.copy(documents = listOf(document) + it.documents, recycledItems = it.recycledItems + recycled, activeDocumentID = document.id) }
            saveIndex()
            document.pages.filter { it.recognizedText == null }.forEach { scheduleOCR(it) }
            return document.id
        } finally {
            staging.deleteRecursively()
            update { it.copy(operationMessage = null) }
        }
    }

    fun isBusy(documentID: String) = (pendingByDocument[documentID] ?: 0) > 0
}
