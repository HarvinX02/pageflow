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
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.compose.foundation.border
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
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
fun HomeActions(library: ScanLibrary, nav: Navigator, onImport: (Boolean) -> Unit) {
    var error by remember { mutableStateOf<String?>(null) }
    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Default.MenuBook, null, Modifier.size(36.dp).background(Color(0xFF123E32), RoundedCornerShape(9.dp)).padding(6.dp), tint = Color.White)
            Text("卷页扫描", Modifier.weight(1f).padding(start = 10.dp), style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
            IconButton(onClick = { nav.push(Screen.Library(true)) }) { Icon(Icons.Default.Search, "搜索") }
            IconButton(onClick = { nav.push(Screen.Settings) }) { Icon(Icons.Default.Settings, "设置") }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), modifier = Modifier.height(IntrinsicSize.Min)) {
            ScanWorkflow.entries.forEach { workflow ->
                val file = workflow == ScanWorkflow.documentScan
                Surface(onClick = {
                    runCatching { library.startNewScan(workflow) }.onSuccess {
                        nav.filePosition = 0; nav.openCamera(file)
                    }.onFailure { error = it.message }
                }, modifier = Modifier.weight(1f).fillMaxHeight().heightIn(min = 162.dp), shape = RoundedCornerShape(14.dp),
                    color = if (file) Color(0xFF106650) else Color(0xFFE4F2EB),
                    contentColor = if (file) Color.White else Color(0xFF123F33)) {
                    Column(Modifier.padding(16.dp)) {
                        Icon(if (file) Icons.Default.DocumentScanner else Icons.Default.TextFields, null, Modifier.size(44.dp))
                        Spacer(Modifier.height(24.dp))
                        Text(if (file) "文件扫描" else "文字识别", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
                        Text(if (file) "保存纸面原貌" else "提取并编辑文字", style = MaterialTheme.typography.bodySmall, modifier = Modifier.padding(top = 5.dp))
                    }
                }
            }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            listOf(true, false).forEach { photos ->
                Surface(onClick = { onImport(photos) }, modifier = Modifier.weight(1f), shape = RoundedCornerShape(10.dp),
                    color = MaterialTheme.colorScheme.surfaceContainer, contentColor = MaterialTheme.colorScheme.primary) {
                    Row(Modifier.heightIn(min = 48.dp).padding(6.dp), horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
                        Icon(if (photos) Icons.Default.PhotoLibrary else Icons.Default.FolderOpen, null, Modifier.size(20.dp))
                        Spacer(Modifier.width(6.dp)); Text(if (photos) "相册导入" else "文件导入", style = MaterialTheme.typography.labelLarge)
                    }
                }
            }
        }
        Row(Modifier.padding(top = 6.dp), verticalAlignment = Alignment.CenterVertically) {
            Text("最近文档", Modifier.weight(1f), style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
            TextButton(onClick = { nav.push(Screen.Library()) }) { Text("查看全部 ›") }
        }
    }
    ErrorDialog(error) { error = null }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SettingsScreen(library: ScanLibrary, nav: Navigator, appearance: Int, onAppearance: (Int) -> Unit) {
    val context = LocalContext.current
    val prefs = remember { context.getSharedPreferences("pageflow.ui", 0) }
    val state by library.state.collectAsState()
    Scaffold(topBar = { TopAppBar(title = { Text("设置") }, navigationIcon = {
        TextButton(onClick = { nav.pop() }) { Text("返回") }
    }) }) { padding ->
        Column(Modifier.padding(padding).verticalScroll(rememberScrollState())) {
            listOf("feedback" to "拍摄成功振动反馈", "manual" to "文件扫描默认手动拍摄").forEach { (key, title) ->
                var value by remember(key) { mutableStateOf(prefs.getBoolean(key, key == "feedback")) }
                ListItem(headlineContent = { Text(title) }, trailingContent = {
                    Switch(value, { value = it; prefs.edit().putBoolean(key, it).apply() })
                })
            }
            HorizontalDivider()
            ListItem(headlineContent = { Text("云端识别") }, leadingContent = { Icon(Icons.Default.Cloud, null) }, modifier = Modifier.clickable { nav.push(Screen.CloudSettings) })
            ListItem(headlineContent = { Text("备份与恢复") }, supportingContent = { Text("在文档菜单中备份，或从文档库恢复") }, leadingContent = { Icon(Icons.Default.Backup, null) }, modifier = Modifier.clickable { nav.push(Screen.Library()) })
            ListItem(headlineContent = { Text("回收站 · ${state.recycledItems.size} 页") }, leadingContent = { Icon(Icons.Default.DeleteOutline, null) }, modifier = Modifier.clickable { nav.push(Screen.RecycleBin) })
            HorizontalDivider()
            Text("外观", Modifier.padding(16.dp), style = MaterialTheme.typography.titleMedium)
            Row(Modifier.padding(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                listOf("跟随系统", "浅色", "深色").forEachIndexed { index, label ->
                    FilterChip(appearance == index, { onAppearance(index) }, label = { Text(label) })
                }
            }
            ListItem(headlineContent = { Text("卷页扫描") }, trailingContent = { Text(context.packageManager.getPackageInfo(context.packageName, 0).versionName.orEmpty()) })
        }
    }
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
    var enhanced by remember { mutableStateOf(true) }
    val pages = state.activePages
    val index = nav.filePosition.coerceIn(0, pages.lastIndex.coerceAtLeast(0))
    val current = pages.getOrNull(index)
    var arranging by remember { mutableStateOf(false) }
    var deleting by remember { mutableStateOf<ScanPage?>(null) }
    var first by remember { mutableIntStateOf(1) }
    var last by remember { mutableIntStateOf(pages.size) }
    var name by remember { mutableStateOf("") }
    var word by remember { mutableStateOf(false) }
    var paper by remember { mutableStateOf(PDFPaper.A4) }
    var menu by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val locked = busy || state.pendingCaptureCount > 0
    BackHandler(enabled = arranging || locked) { if (!locked) arranging = false }
    fun export() {
        val active = library.state.value.activeDocument ?: return
        val document = runCatching { active.exportSnapshot(first, last, name) }.getOrElse { error = it.message; return }
        menu = false; busy = true
        scope.launch {
            val result = runCatching {
                withContext(Dispatchers.IO) {
                    val pdf = Exporters.exportImagePDF(context, document, library, if (word) PDFPaper.A4 else paper)
                    val dir = File(Exporters.exportDir(context), UUID.randomUUID().toString()).apply { mkdirs() }
                    val stem = document.title.replace(Regex("[\\\\/:*?\"<>|\\p{Cntrl}]+"), "_").take(60).ifBlank { "PageFlow" }
                    val preview = File(dir, "$stem.pdf")
                    pdf.copyTo(preview)
                    val output = if (word) ImageWordExporter.export(context, document, library).copyTo(File(dir, "$stem.docx")) else preview
                    Screen.FileExport(preview.path, output.path, if (word) "application/vnd.openxmlformats-officedocument.wordprocessingml.document" else "application/pdf", output.name)
                }
            }
            busy = false
            result.onSuccess { nav.push(it) }.onFailure { error = it.message }
        }
    }
    Scaffold(topBar = { TopAppBar(title = { Text(if (arranging) "整理页面" else state.activeDocument?.title ?: "已扫描文件", maxLines = 1, overflow = TextOverflow.Ellipsis) }, navigationIcon = {
        TextButton(enabled = !locked, onClick = { if (arranging) arranging = false else nav.pop() }) { Text(if (arranging) "完成" else "返回") }
    }, actions = {
        TextButton(enabled = !locked && current != null, onClick = {
            first = 1; last = pages.size; name = state.activeDocument?.title.orEmpty(); menu = true
        }) { Text("导出") }
    }) }) { padding ->
        Column(Modifier.padding(padding).fillMaxSize()) {
            if (!arranging) TabRow(if (enhanced) 1 else 0) {
                Tab(!enhanced, { if (!busy) enhanced = false }, text = { Text("原图预览") })
                Tab(enhanced, { if (!busy) enhanced = true }, text = { Text("画面增强") })
            }
            if (current == null) {
                Text("还没有扫描文件。", Modifier.padding(24.dp))
                Button(onClick = { nav.openCamera(true) }, modifier = Modifier.align(Alignment.CenterHorizontally)) { Text("添加页面") }
            } else {
                if (arranging) {
                    LazyVerticalGrid(GridCells.Adaptive(138.dp), Modifier.weight(1f), contentPadding = PaddingValues(12.dp)) {
                        itemsIndexed(pages, key = { _, p -> p.id }) { i, page ->
                            FileThumbnail(library, page, i, index == i, true) { nav.filePosition = i }
                        }
                    }
                } else {
                    Box(Modifier.weight(1f).padding(12.dp)) {
                        key(current.id, enhanced) { FileScanCard(library, current, index + 1, enhanced, nav, locked) }
                    }
                    val rowState = androidx.compose.foundation.lazy.rememberLazyListState()
                    LaunchedEffect(index) { rowState.scrollToItem((index - 1).coerceAtLeast(0)) }
                    LazyRow(Modifier.fillMaxWidth(), state = rowState, contentPadding = PaddingValues(horizontal = 10.dp)) {
                        itemsIndexed(pages, key = { _, p -> p.id }) { i, page ->
                            FileThumbnail(library, page, i, index == i, false) { nav.filePosition = i }
                        }
                        item { IconButton(enabled = !locked, onClick = { nav.openCamera(true) }) { Icon(Icons.Default.Add, "添加页面") } }
                    }
                }
                HorizontalDivider()
                Row(Modifier.fillMaxWidth().padding(vertical = 6.dp), horizontalArrangement = Arrangement.SpaceEvenly) {
                    if (arranging) {
                        FileTool("前移", Icons.Default.ChevronLeft, !locked && index > 0) { library.movePage(index, index - 1); nav.filePosition = index - 1 }
                        FileTool("后移", Icons.Default.ChevronRight, !locked && index < pages.lastIndex) { library.movePage(index, index + 1); nav.filePosition = index + 1 }
                    } else FileTool("裁剪", Icons.Default.Crop, !locked) { nav.push(Screen.Crop(current.id)) }
                    FileTool("旋转", Icons.Default.RotateRight, !locked) {
                        library.enqueueImageEdit(current.id, quarterTurns = ((current.rotationQuarterTurns ?: 0) + 1) % 4) { result ->
                            result.onFailure { error = it.message }
                        }
                    }
                    FileTool("重扫", Icons.Default.AddAPhoto, !locked) {
                        runCatching { library.requestReplacement(current.id) }.onSuccess { nav.openCamera(true) }.onFailure { error = it.message }
                    }
                    if (!arranging) FileTool("整理", Icons.Default.GridView, !locked) { arranging = true }
                    FileTool("删除", Icons.Default.DeleteOutline, !locked) { deleting = current }
                }
            }
        }
        BusyOverlay(if (busy) "正在准备导出预览…" else null)
    }
    if (menu) AlertDialog(onDismissRequest = { menu = false }, title = { Text("导出设置") }, text = {
        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            OutlinedTextField(name, { name = it }, singleLine = true, label = { Text("文件名称") })
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                FilterChip(!word, { word = false }, label = { Text("PDF") })
                FilterChip(word, { word = true }, label = { Text("Word") })
            }
            if (word) Text("每页嵌入增强后的扫描图片，文字不可编辑。") else Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                PDFPaper.entries.forEach { size -> FilterChip(paper == size, { paper = size }, label = { Text(size.label) }) }
            }
            Row {
                TextButton(onClick = { first = 1; last = pages.size }) { Text("全部页面") }
                TextButton(onClick = { first = index + 1; last = first }) { Text("只导出当前页") }
            }
            PageLimit("起始页", first, 1, last) { first = it }
            PageLimit("结束页", last, first, pages.size) { last = it }
        }
    }, confirmButton = { Button(enabled = name.isNotBlank() && !locked, onClick = { export() }) { Text("预览文件") } },
        dismissButton = { TextButton(onClick = { menu = false }) { Text("取消") } })
    deleting?.let { page ->
        AlertDialog(onDismissRequest = { deleting = null }, title = { Text("移到回收站？") }, text = { Text("删除的页面可以在设置中恢复。") },
            confirmButton = { TextButton(onClick = {
                runCatching { library.removePages(setOf(page.id)) }.onFailure { error = it.message }
                nav.filePosition = index.coerceAtMost((pages.size - 2).coerceAtLeast(0)); deleting = null
            }) { Text("移到回收站") } }, dismissButton = { TextButton(onClick = { deleting = null }) { Text("取消") } })
    }
    ErrorDialog(error) { error = null }
}

@Composable
private fun PageLimit(title: String, value: Int, low: Int, high: Int, change: (Int) -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(title, Modifier.weight(1f))
        IconButton(enabled = value > low, onClick = { change(value - 1) }) { Icon(Icons.Default.Remove, "减少$title") }
        Text("$value")
        IconButton(enabled = value < high, onClick = { change(value + 1) }) { Icon(Icons.Default.Add, "增加$title") }
    }
}

@Composable
private fun FileTool(label: String, icon: ImageVector, enabled: Boolean, action: () -> Unit) {
    Column(Modifier.clickable(enabled = enabled, onClick = action).sizeIn(minWidth = 52.dp, minHeight = 52.dp),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
        Icon(icon, null, tint = MaterialTheme.colorScheme.onSurface.copy(alpha = if (enabled) 1f else 0.35f))
        Text(label, style = MaterialTheme.typography.labelSmall)
    }
}

@Composable
private fun FileThumbnail(library: ScanLibrary, page: ScanPage, i: Int, selected: Boolean, large: Boolean, click: () -> Unit) {
    Column(Modifier.padding(6.dp).clickable(onClick = click), horizontalAlignment = Alignment.CenterHorizontally) {
        val size = if (large) Modifier.fillMaxWidth().aspectRatio(0.72f) else Modifier.size(40.dp, 55.dp)
        FileImage(library.thumbnailFile(page), 420, size.border(if (selected) 2.dp else 1.dp,
            if (selected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outlineVariant, RoundedCornerShape(4.dp)))
        Text("${i + 1}", style = MaterialTheme.typography.labelSmall)
    }
}

@Composable
private fun FileScanCard(library: ScanLibrary, page: ScanPage, number: Int, enhanced: Boolean, nav: Navigator, busy: Boolean) {
    val context = LocalContext.current
    var failed by remember { mutableStateOf(false) }
    val originalPreview by produceState<File?>(null, page.id, enhanced) {
        if (enhanced) return@produceState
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
        failed = value == null
    }
    val file = if (enhanced) library.imageFile(page) else originalPreview
    Surface(Modifier.fillMaxSize()) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Text("第 $number 页", style = MaterialTheme.typography.titleMedium)
            if (file != null) FileImage(file, 1800, Modifier.fillMaxWidth().weight(1f).clickable(enabled = !busy) {
                nav.push(Screen.FileImage(file.path, "第 $number 页 · ${if (enhanced) "画面增强" else "原图预览"}"))
            }) else Box(Modifier.fillMaxWidth().weight(1f), contentAlignment = Alignment.Center) { Text(if (failed) "无法读取原图" else "正在读取原图…") }
            Text("点击图片全屏查看 · 双指缩放 · 双击放大", style = MaterialTheme.typography.bodySmall)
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
            DropdownMenuItem(text = { Text("保存到文件") }, onClick = { exportMenu = false; saveLauncher.launch(screen.name) })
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
