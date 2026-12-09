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
import cn.juanye.pageflow.data.*
import cn.juanye.pageflow.image.ImageEditProcessing
import cn.juanye.pageflow.model.*
import cn.juanye.pageflow.scan.ScanCapturePayload
import kotlinx.serialization.encodeToString
import org.junit.Assert.*
import org.junit.Test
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
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext

    @Test fun legacyDocumentsDefaultToTextRecognition() {
        val old = """{"id":"old","title":"Old document","createdAt":0,"pages":[]}"""
        val document = ScanLibrary.json.decodeFromString<ScanDocument>(old)
        assertEquals(ScanWorkflow.textRecognition, document.workflow)
        val file = document.copy(workflow = ScanWorkflow.documentScan)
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
        }
        original.recycle()
    }

    @Test fun homeScreenShowsBothWorkflows() {
        val activity = instrumentation.startActivitySync(Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        instrumentation.waitForIdleSync()
        // Wait for Compose semantics to reach Android accessibility.
        val end = System.currentTimeMillis() + 15000
        var found = false
        while (System.currentTimeMillis() < end) {
            val root = instrumentation.uiAutomation.rootInActiveWindow
            if (root != null && root.findAccessibilityNodeInfosByText("文件扫描").isNotEmpty() && root.findAccessibilityNodeInfosByText("文字识别").isNotEmpty()) { found = true; break }
            Thread.sleep(200)
        }
        assertTrue("Both workflow choices must be visible", found)
        val screenshot = instrumentation.uiAutomation.takeScreenshot()
        assertNotNull(screenshot)
        val output = File(context.getExternalFilesDir(null), "review-home.png")
        output.outputStream().use { screenshot.compress(Bitmap.CompressFormat.PNG, 100, it) }
        instrumentation.runOnMainSync { activity.finish() }
    }
}
