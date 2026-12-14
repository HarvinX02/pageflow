package cn.juanye.pageflow

import android.content.ContextWrapper
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.graphics.asAndroidBitmap
import cn.juanye.pageflow.data.*
import cn.juanye.pageflow.image.ImageEditProcessing
import cn.juanye.pageflow.model.*
import cn.juanye.pageflow.scan.ScanCapturePayload
import kotlinx.serialization.encodeToString
import org.junit.Assert.*
import org.junit.Test
import org.junit.Rule
import org.junit.runner.RunWith
import org.opencv.android.OpenCVLoader
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.zip.ZipFile
import javax.xml.parsers.DocumentBuilderFactory

@RunWith(AndroidJUnit4::class)
class FileScanningTest {
    @get:Rule val compose = createAndroidComposeRule<MainActivity>()
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext

    @Test fun legacyDocumentsDefaultToTextRecognition() {
        val old = """{"id":"old","title":"Old document","createdAt":0,"pages":[]}"""
        val document = ScanLibrary.json.decodeFromString<ScanDocument>(old)
        assertEquals(ScanWorkflow.textRecognition, document.workflow)
        assertFalse(document.isFavorite)
        val file = document.copy(workflow = ScanWorkflow.documentScan, isFavorite = true)
        assertEquals(file, ScanLibrary.json.decodeFromString<ScanDocument>(ScanLibrary.json.encodeToString(file)))
    }

    @Test fun captureCropExportAndBackupUseEnhancedImagesWithoutOCR() {
        assertTrue(OpenCVLoader.initLocal())
        val testDirectory = File(context.cacheDir, "workflow-test-${UUID.randomUUID()}").apply { mkdirs() }
        val isolated = object : ContextWrapper(context) { override fun getFilesDir() = testDirectory }
        lateinit var library: ScanLibrary
        var textID: String? = null
        instrumentation.runOnMainSync {
            library = ScanLibrary(isolated)
            textID = library.state.value.activeDocumentID
            library.openWorkflow(ScanWorkflow.documentScan)
        }
        assertNotEquals(textID, library.state.value.activeDocumentID)
        val original = Bitmap.createBitmap(600, 800, Bitmap.Config.ARGB_8888)
        Canvas(original).apply {
            drawColor(Color.rgb(225, 225, 215))
            val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.BLACK; textSize = 36f }
            drawText("Contract 123456", 80f, 140f, paint)
            paint.color = Color.RED; paint.style = Paint.Style.STROKE; paint.strokeWidth = 8f
            drawCircle(470f, 670f, 65f, paint)
        }
        val bytes = ByteArrayOutputStream().also { original.compress(Bitmap.CompressFormat.JPEG, 95, it) }.toByteArray()
        repeat(2) {
            val saved = CountDownLatch(1)
            var captureResult: Result<Int>? = null
            instrumentation.runOnMainSync {
                library.enqueueCapture(ScanCapturePayload(bytes, original.copy(Bitmap.Config.ARGB_8888, false), PagePoint.fullPage, true)) {
                    captureResult = it; saved.countDown()
                }
            }
            assertTrue("Capture timed out", saved.await(90, TimeUnit.SECONDS))
            assertEquals(1, captureResult!!.getOrThrow())
        }
        assertEquals(2, library.state.value.activePages.size)
        assertTrue(library.state.value.runningOCR.isEmpty())
        assertTrue(library.state.value.cloudStates.isEmpty())
        val first = library.state.value.activePages.first()
        assertEquals(PageImageFilter.enhanced, first.imageFilter)
        assertNull(first.recognizedText)
        assertTrue(library.sourceFile(first).isFile)
        val crop = listOf(PagePoint(.1, .1), PagePoint(.9, .1), PagePoint(.9, .9), PagePoint(.1, .9))
        val cropped = CountDownLatch(1)
        var cropResult: Result<String>? = null
        instrumentation.runOnMainSync {
            library.enqueueImageEdit(first.id, corners = crop) { cropResult = it; cropped.countDown() }
        }
        assertTrue("Crop timed out", cropped.await(90, TimeUnit.SECONDS))
        cropResult!!.getOrThrow()
        val document = library.state.value.activeDocument!!
        val selection = document.exportSnapshot(2, 2, "第二页")
        assertEquals("第二页", selection.title)
        assertEquals(listOf(document.pages[1]), selection.pages)
        assertEquals(2, document.pages.size)
        assertTrue(runCatching { document.exportSnapshot(0, 1, "") }.isFailure)
        assertTrue(runCatching { document.exportSnapshot(1, 3, "") }.isFailure)
        assertEquals(crop, document.pages.first().cropCorners)
        assertEquals(first.sourceImageFileName, document.pages.first().sourceImageFileName)
        assertTrue(library.state.value.runningOCR.isEmpty())
        val rendered = ImageEditProcessing.render(library.sourceFile(document.pages.first()), crop, 0, PageImageFilter.original)
        assertEquals(480, rendered.width)
        assertEquals(640, rendered.height)
        rendered.recycle()
        val pdf = Exporters.exportImagePDF(context, document, library, PDFPaper.A4)
        ParcelFileDescriptor.open(pdf, ParcelFileDescriptor.MODE_READ_ONLY).use { fd ->
            PdfRenderer(fd).use { renderer ->
                assertEquals(2, renderer.pageCount)
                renderer.openPage(0).use { page ->
                    val preview = Bitmap.createBitmap(595, 842, Bitmap.Config.ARGB_8888)
                    page.render(preview, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                    assertNotEquals("PDF must contain the scan", 0, preview.getPixel(280, 400))
                    preview.recycle()
                }
            }
        }
        val word = ImageWordExporter.export(context, document, library)
        ZipFile(word).use { zip ->
            val builder = DocumentBuilderFactory.newInstance().apply { isNamespaceAware = true }.newDocumentBuilder()
            val xml = zip.getInputStream(zip.getEntry("word/document.xml")).use { builder.parse(it) }
            assertEquals(2, xml.getElementsByTagNameNS("http://schemas.openxmlformats.org/wordprocessingml/2006/main", "drawing").length)
            assertEquals(1, xml.getElementsByTagNameNS("http://schemas.openxmlformats.org/wordprocessingml/2006/main", "pageBreakBefore").length)
            document.pages.forEachIndexed { i, page ->
                val embedded = zip.getInputStream(zip.getEntry("word/media/page${i + 1}.jpg")).use { it.readBytes() }
                assertArrayEquals(library.imageFile(page).readBytes(), embedded)
            }
        }
        val backup = File(testDirectory, "document.pageflow")
        DocumentArchive.write(document, library.state.value.recycledItems, library.pagesDir, backup)
        val restored = backup.inputStream().use { DocumentArchive.read(it, File(testDirectory, "restore").apply { mkdirs() }) }
        assertEquals(ScanWorkflow.documentScan, restored.document.workflow)
        assertEquals(ScanWorkflow.documentScan, restored.recycledItems.first().documentWorkflow)
        instrumentation.runOnMainSync {
            library.openWorkflow(ScanWorkflow.textRecognition)
            assertEquals(textID, library.state.value.activeDocumentID)
            library.openWorkflow(ScanWorkflow.documentScan)
            assertEquals(document.id, library.state.value.activeDocumentID)
            library.toggleFavorite(document.id)
            library.startNewScan(ScanWorkflow.documentScan)
            val draft = library.state.value.activeDocumentID
            assertNotEquals(document.id, draft)
            library.startNewScan(ScanWorkflow.documentScan)
            assertEquals(draft, library.state.value.activeDocumentID)
            assertTrue(library.state.value.documents.first { it.id == document.id }.isFavorite)
        }
        original.recycle()
    }

    @Test fun homeScreenShowsBothWorkflows() {
        compose.onNodeWithText("文件扫描").assertIsDisplayed()
        compose.onNodeWithText("文字识别").assertIsDisplayed()
        compose.onNodeWithText("文件导入").assertIsDisplayed()
        compose.onNodeWithText("相册导入").assertIsDisplayed()
        compose.onNodeWithText("最近文档").assertIsDisplayed()
        val screenshot = compose.onRoot().captureToImage().asAndroidBitmap()
        assertTrue(screenshot.width > 300)
        val output = File(context.getExternalFilesDir(null), "review-home.png")
        output.outputStream().use { screenshot.compress(Bitmap.CompressFormat.PNG, 100, it) }
        compose.onNodeWithContentDescription("设置").performClick()
        compose.onNodeWithText("外观").assertIsDisplayed()
        compose.onNodeWithText("返回").performClick()
        compose.onNodeWithText("查看全部 ›").performClick()
        compose.onNodeWithText("收藏").performClick()
        compose.onNodeWithText("我的文档").assertIsDisplayed()
    }
}
