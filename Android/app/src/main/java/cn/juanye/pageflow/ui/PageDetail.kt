package cn.juanye.pageflow.ui

import android.graphics.Bitmap
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.rememberTransformableState
import androidx.compose.foundation.gestures.transformable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Tab
import androidx.compose.material3.TabRow
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.unit.dp
import cn.juanye.pageflow.Navigator
import cn.juanye.pageflow.Screen
import cn.juanye.pageflow.data.ScanLibrary
import cn.juanye.pageflow.image.ImageEditProcessing
import cn.juanye.pageflow.model.PageImageFilter
import cn.juanye.pageflow.model.PagePoint
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlin.math.hypot
import kotlin.math.min

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PageDetailScreen(library: ScanLibrary, nav: Navigator, pageID: String) {
    val st by library.state.collectAsState()
    val document = st.documents.firstOrNull { d -> d.pages.any { it.id == pageID } }
    val page = document?.pages?.firstOrNull { it.id == pageID }
    if (document == null || page == null) {
        Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background), contentAlignment = Alignment.Center) {
            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                Text("此页已移动或删除")
                TextButton(onClick = { nav.pop() }) { Text("返回") }
            }
        }
        return
    }
    val index = document.pages.indexOf(page)
    var tab by remember { mutableStateOf(1) }
    var menu by remember { mutableStateOf(false) }
    var filterMenu by remember { mutableStateOf(false) }
    var editingAll by remember { mutableStateOf(false) }
    var proofreading by remember { mutableStateOf(false) }
    var confirmRetry by remember { mutableStateOf(false) }
    var working by remember { mutableStateOf<String?>(null) }
    var error by remember { mutableStateOf<String?>(null) }

    fun edit(turns: Int? = null, filter: PageImageFilter? = null) {
        working = "正在调整图像…"
        library.enqueueImageEdit(page.id, quarterTurns = turns, filter = filter) { r ->
            working = null
            r.onSuccess { nav.replaceTop(Screen.PageDetail(it)) }.onFailure { error = it.message }
        }
    }

    Scaffold(topBar = {
        TopAppBar(title = { Text("第 ${index + 1} 页 / ${document.pages.size}") }, navigationIcon = {
            IconButton(onClick = { nav.pop() }) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "返回") }
        }, actions = {
            Box {
                IconButton(onClick = { menu = true }) { Icon(Icons.Default.MoreVert, "扫描页操作") }
                DropdownMenu(menu, { menu = false }) {
                    DropdownMenuItem(text = { Text("手动四角裁剪") }, onClick = { menu = false; nav.push(Screen.Crop(page.id)) })
                    DropdownMenuItem(text = { Text("顺时针旋转 90°") }, onClick = { menu = false; edit(turns = (page.rotationQuarterTurns ?: 0) + 1) })
                    DropdownMenuItem(text = { Text("图像颜色…") }, onClick = { menu = false; filterMenu = true })
                    HorizontalDivider()
                    DropdownMenuItem(text = { Text("逐行校对 · 保留原位置") }, enabled = page.analysis != null, onClick = { menu = false; proofreading = true })
                    DropdownMenuItem(text = { Text("编辑全文") }, onClick = { menu = false; editingAll = true })
                    DropdownMenuItem(text = { Text("重新识别") }, onClick = { menu = false; confirmRetry = true })
                    HorizontalDivider()
                    DropdownMenuItem(text = { Text("重扫替换此页") }, onClick = {
                        menu = false
                        runCatching { library.selectDocument(document.id); library.requestReplacement(page.id) }
                            .onSuccess { nav.pop(); nav.openCamera(false) }.onFailure { error = it.message }
                    })
                }
                DropdownMenu(filterMenu, { filterMenu = false }) {
                    PageImageFilter.entries.forEach { f ->
                        DropdownMenuItem(text = { Text((if ((page.imageFilter ?: PageImageFilter.original) == f) "✓ " else "    ") + f.title) },
                            onClick = { filterMenu = false; edit(filter = f) })
                    }
                }
            }
        })
    }, bottomBar = {
        Row(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surfaceVariant).padding(4.dp), horizontalArrangement = Arrangement.SpaceBetween) {
            TextButton(onClick = { nav.replaceTop(Screen.PageDetail(document.pages[index - 1].id)) }, enabled = index > 0) { Text("上一页") }
            Text(pageStatus(page, st), modifier = Modifier.align(Alignment.CenterVertically), style = MaterialTheme.typography.bodySmall)
            TextButton(onClick = { nav.replaceTop(Screen.PageDetail(document.pages[index + 1].id)) }, enabled = index < document.pages.size - 1) { Text("下一页") }
        }
    }) { padding ->
        Column(Modifier.padding(padding).fillMaxSize()) {
            TabRow(tab) {
                listOf("图像", "文字", "对照", "云端").forEachIndexed { i, t -> Tab(tab == i, { tab = i }, text = { Text(t) }) }
            }
            val text = page.recognizedText
            val textView: @Composable (Modifier) -> Unit = { m ->
                Column(m.verticalScroll(rememberScrollState()).padding(14.dp)) {
                    when {
                        page.id in st.failedOCR -> Text("文字识别失败，可在菜单中重新识别；扫描图片仍可导出。", color = Color.Red)
                        text == null -> Text("文字识别中…")
                        text.isBlank() -> Text("此页没有识别到文字。")
                        else -> SelectionContainer { Text(text, style = MaterialTheme.typography.bodyLarge) }
                    }
                    val review = page.analysis?.lines?.count { it.confidence < 0.85f } ?: 0
                    if (review > 0 && !page.isTextManuallyEdited) TextButton(onClick = { proofreading = true }) { Text("有 $review 行建议核对 · 逐行校对") }
                }
            }
            when (tab) {
                0 -> ZoomableImage(library.imageFile(page), Modifier.fillMaxSize())
                1 -> textView(Modifier.fillMaxSize())
                2 -> Column(Modifier.fillMaxSize()) {
                    ZoomableImage(library.imageFile(page), Modifier.fillMaxWidth().weight(1f))
                    HorizontalDivider()
                    textView(Modifier.fillMaxWidth().weight(1f))
                }
                else -> {
                    val cloudSettings by library.cloud.state.collectAsState()
                    val result = page.enhancement(cloudSettings.region)
                    val cloudState = st.cloudStates[page.id]
                    Column(Modifier.fillMaxSize()) {
                        Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                            Column(Modifier.weight(1f)) {
                                Text(cloudSettings.region.title, style = MaterialTheme.typography.labelLarge)
                                CloudStatusLine(cloudState?.title ?: if (result != null) "已增强" + (result.totalTokens?.let { " · $it tokens" } ?: "") else "尚未增强识别",
                                    cloudState is cn.juanye.pageflow.data.CloudOCRState.Failed)
                            }
                            TextButton(onClick = { nav.push(Screen.CloudSettings) }) { Text("设置") }
                            TextButton(enabled = cloudState?.isPending != true, onClick = {
                                library.clearCloudFailure(page.id)
                                runCatching { library.enhancePages(setOf(page.id), replacingResults = result != null) }.onFailure { e ->
                                    error = e.message
                                    if (e === cn.juanye.pageflow.cloud.CloudErrors.consentRequired || e === cn.juanye.pageflow.cloud.CloudErrors.missingKey) nav.push(Screen.CloudSettings)
                                }
                            }) { Text(if (result != null) "重新增强" else "增强识别") }
                        }
                        HorizontalDivider()
                        if (result != null) EnhancedPreview(result, index + 1, Modifier.fillMaxWidth().weight(1f))
                        else Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                            Text("增强识别可还原表格、公式与阅读顺序，结果单独保存。", modifier = Modifier.padding(24.dp))
                        }
                    }
                }
            }
        }
        BusyOverlay(working)
    }

    if (editingAll) TextInputDialog("校对全文", "", page.recognizedText ?: "", singleLine = false,
        note = "全文编辑按换行重新排版。需要保留原行位置时，请使用“逐行校对”。", onDismiss = { editingAll = false }) {
        library.updateRecognizedText(page.id, it); editingAll = false
    }
    if (confirmRetry) AlertDialog(onDismissRequest = { confirmRetry = false }, title = { Text("重新识别此页？") },
        text = { Text("此页现有文字（包括手动修改）会被新的识别结果替换，扫描图片会保留。") },
        confirmButton = { TextButton(onClick = { library.retryOCR(page.id); confirmRetry = false }) { Text("重新识别") } },
        dismissButton = { TextButton(onClick = { confirmRetry = false }) { Text("取消") } })
    if (proofreading) page.analysis?.let { analysis ->
        var editing by remember { mutableStateOf<Int?>(null) }
        AlertDialog(onDismissRequest = { proofreading = false }, title = { Text("逐行校对") }, text = {
            Column {
                Text("逐行修改会保留原位置，PDF 继续使用原行的位置。", style = MaterialTheme.typography.bodySmall)
                LazyColumn(Modifier.heightIn(max = 420.dp)) {
                    itemsIndexed(analysis.lines) { i, line ->
                        val doubtful = line.confidence < 0.85f
                        Column(Modifier.fillMaxWidth().clickable { editing = i }.padding(vertical = 6.dp)) {
                            Text("识别行 ${i + 1}" + if (doubtful) " · 建议核对" else "", style = MaterialTheme.typography.labelSmall,
                                color = if (doubtful) Color(0xFFFF9500) else MaterialTheme.colorScheme.onSurfaceVariant)
                            Text(line.text)
                        }
                        HorizontalDivider()
                    }
                }
            }
        }, confirmButton = { TextButton(onClick = { proofreading = false }) { Text("完成") } })
        editing?.let { i ->
            TextInputDialog("识别行 ${i + 1}", "修改这一行", analysis.lines[i].text,
                note = "修改只作用于本行，PDF 继续使用原行的位置。", onDismiss = { editing = null }) {
                library.updateOCRLine(page.id, i, it); editing = null
            }
        }
    }
    ErrorDialog(error) { error = null }
}

@Composable
fun ZoomableImage(file: java.io.File, modifier: Modifier) {
    var scale by remember { mutableFloatStateOf(1f) }
    var offset by remember { mutableStateOf(Offset.Zero) }
    val state = rememberTransformableState { zoom, pan, _ ->
        scale = (scale * zoom).coerceIn(1f, 6f)
        offset = if (scale == 1f) Offset.Zero else offset + pan
    }
    Box(modifier.background(Color.Black).transformable(state)) {
        FileImage(file, 2600, Modifier.fillMaxSize().graphicsLayer(scaleX = scale, scaleY = scale, translationX = offset.x, translationY = offset.y))
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CropEditorScreen(library: ScanLibrary, nav: Navigator, pageID: String) {
    val st by library.state.collectAsState()
    val page = st.documents.flatMap { it.pages }.firstOrNull { it.id == pageID }
    if (page == null) { nav.pop(); return }
    val source = library.sourceFile(page).takeIf { it.exists() } ?: library.imageFile(page)
    val usingSource = source.name == (page.sourceImageFileName ?: "")
    val initial = (if (usingSource) page.cropCorners else null) ?: PagePoint.fullPage
    var corners by remember(pageID) { mutableStateOf(initial) }
    var saving by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val bitmap by produceState<Bitmap?>(null, source.path) { value = withContext(Dispatchers.IO) { ImageEditProcessing.decodeSampled(source, 2000) } }

    Scaffold(topBar = {
        TopAppBar(title = { Text("四角裁剪") }, navigationIcon = {
            TextButton(onClick = { nav.pop() }) { Text("取消") }
        }, actions = {
            TextButton(onClick = { corners = PagePoint.fullPage }) { Text("重置") }
            TextButton(enabled = !saving, onClick = {
                if (!ImageEditProcessing.validCorners(corners)) { error = "请让四角按顺序围成完整区域，避免交叉或裁剪范围过小。"; return@TextButton }
                saving = true
                library.enqueueImageEdit(pageID, corners = corners) { r ->
                    saving = false
                    r.onSuccess { id ->
                        val fileMode = library.state.value.documents.any { it.workflow == cn.juanye.pageflow.model.ScanWorkflow.documentScan && it.pages.any { p -> p.id == id } }
                        nav.pop()
                        if (!fileMode) nav.replaceTop(Screen.PageDetail(id))
                    }.onFailure { error = it.message }
                }
            }) { Text("保存") }
        })
    }) { padding ->
        Column(Modifier.padding(padding).fillMaxSize().background(Color.Black)) {
            Text("拖动四个角，使边框贴合纸张。", color = Color.White, modifier = Modifier.padding(10.dp))
            BoxWithConstraints(Modifier.fillMaxSize().padding(16.dp), contentAlignment = Alignment.Center) {
                val b = bitmap ?: return@BoxWithConstraints
                val boxW = constraints.maxWidth.toFloat(); val boxH = constraints.maxHeight.toFloat()
                val s = min(boxW / b.width, boxH / b.height)
                val w = b.width * s; val h = b.height * s
                val left = (boxW - w) / 2; val top = (boxH - h) / 2
                Image(b.asImageBitmap(), null, Modifier.fillMaxSize(), contentScale = ContentScale.Fit)
                var dragging by remember { mutableStateOf(-1) }
                Canvas(Modifier.fillMaxSize().pointerInput(b) {
                    detectDragGestures(onDragStart = { pos ->
                        dragging = corners.indices.minByOrNull { i ->
                            hypot(pos.x - (left + corners[i].x * w).toDouble(), pos.y - (top + corners[i].y * h).toDouble())
                        } ?: -1
                    }, onDragEnd = { dragging = -1 }) { change, drag ->
                        change.consume()
                        val i = dragging
                        if (i >= 0) {
                            val c = corners[i]
                            corners = corners.toMutableList().also {
                                it[i] = PagePoint((c.x + drag.x / w).coerceIn(0.0, 1.0), (c.y + drag.y / h).coerceIn(0.0, 1.0))
                            }
                        }
                    }
                }) {
                    val pts = corners.map { Offset(left + it.x.toFloat() * w, top + it.y.toFloat() * h) }
                    val path = Path().apply { pts.forEachIndexed { i, p -> if (i == 0) moveTo(p.x, p.y) else lineTo(p.x, p.y) }; close() }
                    drawPath(path, Color(0x3334C759))
                    drawPath(path, Color(0xFF34C759), style = Stroke(2.dp.toPx()))
                    pts.forEach { drawCircle(Color.White, 12.dp.toPx(), it); drawCircle(Color(0xFF34C759), 9.dp.toPx(), it) }
                }
            }
        }
        BusyOverlay(if (saving) "正在裁剪并保存…" else null)
    }
    ErrorDialog(error) { error = null }
}
