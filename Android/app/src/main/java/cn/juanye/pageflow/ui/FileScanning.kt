package cn.juanye.pageflow.ui

import android.graphics.Bitmap
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import cn.juanye.pageflow.Navigator
import cn.juanye.pageflow.Screen
import cn.juanye.pageflow.data.Exporters
import cn.juanye.pageflow.data.ImageWordExporter
import cn.juanye.pageflow.data.ScanLibrary
import cn.juanye.pageflow.image.ImageEditProcessing
import cn.juanye.pageflow.model.*
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.util.UUID

@Composable
fun HomeScreen(library: ScanLibrary, nav: Navigator) {
    var error by remember { mutableStateOf<String?>(null) }
    Column(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surface).statusBarsPadding().navigationBarsPadding().padding(24.dp), verticalArrangement = Arrangement.Center) {
        Text("卷页扫描", style = MaterialTheme.typography.headlineLarge)
        Text("选择你要使用的功能", modifier = Modifier.padding(vertical = 18.dp))
        listOf(ScanWorkflow.documentScan to "文件扫描", ScanWorkflow.textRecognition to "文字识别").forEach { (workflow, title) ->
            ElevatedCard(onClick = {
                runCatching { library.openWorkflow(workflow) }.onSuccess {
                    nav.push(if (workflow == ScanWorkflow.documentScan) Screen.FileScan else Screen.Scan)
                }.onFailure { error = it.message }
            }, modifier = Modifier.fillMaxWidth().padding(vertical = 10.dp)) {
                Column(Modifier.padding(24.dp)) {
                    Text(title, style = MaterialTheme.typography.headlineSmall)
                    Text(if (workflow == ScanWorkflow.documentScan) "完整保留文件 · 自动增强 · PDF / Word" else "连续扫描 · 本地识别 · 图文校对", modifier = Modifier.padding(top = 10.dp))
                }
            }
        }
    }
    ErrorDialog(error) { error = null }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun FileTasksScreen(library: ScanLibrary, nav: Navigator) {
    val state by library.state.collectAsState()
    Scaffold(topBar = { TopAppBar(title = { Text("文件扫描任务") }, navigationIcon = {
        TextButton(onClick = { nav.pop() }) { Text("返回") }
    }, actions = { TextButton(onClick = { library.createDocument(ScanWorkflow.documentScan); nav.pop() }) { Text("新建") } }) }) { padding ->
        LazyColumn(Modifier.padding(padding).fillMaxSize()) {
            itemsIndexed(state.documents.filter { it.workflow == ScanWorkflow.documentScan }, key = { _, d -> d.id }) { _, d ->
                ListItem(headlineContent = { Text(d.title) }, supportingContent = { Text("${d.pages.size} 页") },
                    modifier = Modifier.clickable { library.selectDocument(d.id); nav.pop() })
                HorizontalDivider()
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun FilePagesScreen(library: ScanLibrary, nav: Navigator) {
    val state by library.state.collectAsState()
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var enhanced by remember { mutableStateOf(false) }
    var menu by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    BackHandler(enabled = busy) { }
    fun export(word: Boolean) {
        val document = library.state.value.activeDocument ?: return
        menu = false; busy = true
        scope.launch {
            val result = runCatching {
                withContext(Dispatchers.IO) {
                    val pdf = Exporters.exportImagePDF(context, document, library, PDFPaper.A4)
                    val preview = File(Exporters.exportDir(context), "PageFlow-preview-${UUID.randomUUID()}.pdf")
                    pdf.copyTo(preview)
                    val output = if (word) ImageWordExporter.export(context, document, library) else preview
                    Screen.FileExport(preview.path, output.path, if (word) "application/vnd.openxmlformats-officedocument.wordprocessingml.document" else "application/pdf")
                }
            }
            busy = false
            result.onSuccess { nav.push(it) }.onFailure { error = it.message }
        }
    }
    Scaffold(topBar = { TopAppBar(title = { Text("已扫描文件") }, navigationIcon = {
        TextButton(enabled = !busy, onClick = { nav.pop() }) { Text("完成") }
    }, actions = { Box {
        TextButton(enabled = !busy && state.pendingCaptureCount == 0 && state.activePages.isNotEmpty(), onClick = { menu = true }) { Text("导出") }
        DropdownMenu(menu, { menu = false }) {
            DropdownMenuItem(text = { Text("预览并导出 PDF") }, onClick = { export(false) })
            DropdownMenuItem(text = { Text("预览并导出 Word · 扫描图片") }, onClick = { export(true) })
        }
    } }) }) { padding ->
        Column(Modifier.padding(padding).fillMaxSize()) {
            TabRow(if (enhanced) 1 else 0) {
                Tab(!enhanced, { if (!busy) enhanced = false }, text = { Text("原图预览") })
                Tab(enhanced, { if (!busy) enhanced = true }, text = { Text("画面增强") })
            }
            if (state.activePages.isEmpty()) Text("还没有扫描文件，返回扫描页点击开始。", Modifier.padding(24.dp))
            LazyColumn(Modifier.weight(1f), contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(20.dp)) {
                itemsIndexed(state.activePages, key = { _, p -> p.id }) { index, page ->
                    FileScanCard(library, page, index + 1, enhanced, nav, busy || state.pendingCaptureCount > 0)
                }
            }
        }
        BusyOverlay(if (busy) "正在准备导出预览…" else null)
    }
    ErrorDialog(error) { error = null }
}

@Composable
private fun FileScanCard(library: ScanLibrary, page: ScanPage, number: Int, enhanced: Boolean, nav: Navigator, busy: Boolean) {
    val context = LocalContext.current
    val originalPreview by produceState<File?>(null, page.id) {
        value = withContext(Dispatchers.IO) {
            runCatching {
                val image = ImageEditProcessing.render(library.sourceFile(page), page.cropCorners ?: PagePoint.fullPage,
                    page.rotationQuarterTurns ?: 0, PageImageFilter.original, maximumPixels = 12_000_000.0)
                try {
                    File(context.cacheDir, "file-original-${page.id}.jpg").apply {
                        outputStream().use { image.compress(Bitmap.CompressFormat.JPEG, 95, it) }
                    }
                } finally { image.recycle() }
            }.getOrNull()
        }
    }
    val file = if (enhanced) library.imageFile(page) else originalPreview
    Card(Modifier.fillMaxWidth()) {
        Column(Modifier.padding(12.dp)) {
            Text("第 $number 页", style = MaterialTheme.typography.titleMedium)
            if (file != null) FileImage(file, 1800, Modifier.fillMaxWidth().height(420.dp).clickable(enabled = !busy) {
                nav.push(Screen.FileImage(file.path, "第 $number 页 · ${if (enhanced) "画面增强" else "原图预览"}"))
            }) else Box(Modifier.fillMaxWidth().height(200.dp), contentAlignment = Alignment.Center) { Text("正在读取原图…") }
            Text("点击图片全屏查看 · 双指缩放 · 双击放大", style = MaterialTheme.typography.bodySmall)
            if (!enhanced) {
                TextButton(enabled = !busy, onClick = { nav.push(Screen.Crop(page.id)) }) { Text("手动裁剪") }
                Text("裁剪保存后，增强图和导出文件会同步更新。", style = MaterialTheme.typography.bodySmall)
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun FileImageScreen(screen: Screen.FileImage, nav: Navigator) {
    val bitmap by produceState<Bitmap?>(null, screen.path) { value = BitmapCache.load(File(screen.path), 5000) }
    Scaffold(topBar = { TopAppBar(title = { Text(screen.title) }, navigationIcon = { TextButton(onClick = { nav.pop() }) { Text("完成") } }) }) { padding ->
        bitmap?.let { ZoomableScanBitmap(it, Modifier.padding(padding).fillMaxSize()) }
    }
}

@Composable
private fun ZoomableScanBitmap(bitmap: Bitmap, modifier: Modifier) {
    var scale by remember(bitmap) { mutableFloatStateOf(1f) }
    var offset by remember(bitmap) { mutableStateOf(Offset.Zero) }
    BoxWithConstraints(modifier.background(Color.Black), contentAlignment = Alignment.Center) {
        val width = constraints.maxWidth.toFloat(); val height = constraints.maxHeight.toFloat()
        fun clamp(p: Offset) = Offset(p.x.coerceIn(-width * (scale - 1) / 2, width * (scale - 1) / 2),
            p.y.coerceIn(-height * (scale - 1) / 2, height * (scale - 1) / 2))
        Image(bitmap.asImageBitmap(), "扫描图片，可双指缩放和拖动", Modifier.fillMaxSize()
            .pointerInput(bitmap) { detectTapGestures(onDoubleTap = { scale = if (scale > 1f) 1f else 3f; offset = Offset.Zero }) }
            .pointerInput(bitmap) { detectTransformGestures { _, pan, zoom, _ -> scale = (scale * zoom).coerceIn(1f, 8f); offset = clamp(offset + pan) } }
            .graphicsLayer(scaleX = scale, scaleY = scale, translationX = offset.x, translationY = offset.y))
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun FileExportScreen(screen: Screen.FileExport, nav: Navigator) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var pageIndex by remember { mutableIntStateOf(0) }
    var error by remember { mutableStateOf<String?>(null) }
    var saving by remember { mutableStateOf(false) }
    val word = screen.mime != "application/pdf"
    val saveLauncher = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument(screen.mime)) { uri ->
        if (uri != null) {
            saving = true
            scope.launch {
                runCatching { withContext(Dispatchers.IO) {
                    context.contentResolver.openOutputStream(uri)?.use { target -> File(screen.exportPath).inputStream().use { it.copyTo(target) } }
                        ?: error("无法写入所选位置。")
                } }.onFailure { error = it.message }
                saving = false
            }
        }
    }
    data class Rendered(val bitmap: Bitmap, val count: Int)
    val rendered by produceState<Rendered?>(null, screen.pdfPath, pageIndex) {
        value = null
        runCatching { withContext(Dispatchers.IO) {
            ParcelFileDescriptor.open(File(screen.pdfPath), ParcelFileDescriptor.MODE_READ_ONLY).use { fd ->
                PdfRenderer(fd).use { renderer ->
                    renderer.openPage(pageIndex).use { page ->
                        val bitmap = Bitmap.createBitmap(1600, (1600.0 * page.height / page.width).toInt(), Bitmap.Config.ARGB_8888)
                        bitmap.eraseColor(android.graphics.Color.WHITE)
                        page.render(bitmap, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                        Rendered(bitmap, renderer.pageCount)
                    }
                }
            }
        } }.onSuccess { value = it }.onFailure { error = it.message }
    }
    var exportMenu by remember { mutableStateOf(false) }
    BackHandler(enabled = saving) { }
    Scaffold(topBar = { TopAppBar(title = { Text(if (word) "Word 图片内容预览" else "PDF 导出预览") }, navigationIcon = {
        TextButton(enabled = !saving, onClick = { nav.pop() }) { Text("返回") }
    }, actions = { Box {
        TextButton(enabled = rendered != null && !saving, onClick = { exportMenu = true }) { Text("确认导出") }
        DropdownMenu(exportMenu, { exportMenu = false }) {
            DropdownMenuItem(text = { Text("保存到文件") }, onClick = { exportMenu = false; saveLauncher.launch("PageFlow.${if (word) "docx" else "pdf"}") })
            DropdownMenuItem(text = { Text("分享") }, onClick = { exportMenu = false; runCatching { shareFiles(context, listOf(File(screen.exportPath)), screen.mime) }.onFailure { error = it.message } })
        }
    } }) }) { padding ->
        Column(Modifier.padding(padding).fillMaxSize()) {
            Text(if (word) "按扫描图片和分页预览，Word 阅读器的留白可能略有差异。" else "检查各页后，确认导出或返回继续调整。", modifier = Modifier.padding(10.dp), style = MaterialTheme.typography.bodySmall)
            val result = rendered
            if (result != null) {
                ZoomableScanBitmap(result.bitmap, Modifier.fillMaxWidth().weight(1f))
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                    TextButton(enabled = pageIndex > 0, onClick = { pageIndex-- }) { Text("上一页") }
                    Text("${pageIndex + 1} / ${result.count}")
                    TextButton(enabled = pageIndex + 1 < result.count, onClick = { pageIndex++ }) { Text("下一页") }
                }
            } else Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
        }
        BusyOverlay(if (saving) "正在保存文件…" else null)
    }
    ErrorDialog(error) { error = null }
}
