package cn.juanye.pageflow.ui

import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.material3.FilterChip
import cn.juanye.pageflow.model.ScanWorkflow
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.ArrowForward
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Delete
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
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cn.juanye.pageflow.Navigator
import cn.juanye.pageflow.Screen
import cn.juanye.pageflow.data.LibraryState
import cn.juanye.pageflow.data.ScanLibrary
import cn.juanye.pageflow.model.ScanDocument
import cn.juanye.pageflow.model.ScanPage
import kotlinx.coroutines.launch
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

private val dateFormat = SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.CHINA)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun DocumentsScreen(library: ScanLibrary, nav: Navigator, home: Boolean = false, unified: Boolean = false, focusSearch: Boolean = false) {
    val st by library.state.collectAsState()
    var filter by remember { mutableStateOf(0) }
    val focus = remember { FocusRequester() }
    var photos by rememberSaveable { mutableStateOf<Boolean?>(null) }
    var importWorkflow by rememberSaveable { mutableStateOf(ScanWorkflow.textRecognition) }
    fun open(d: ScanDocument) {
        library.cancelReplacement()
        library.selectDocument(d.id)
        nav.filePosition = 0
        val file = d.workflow == ScanWorkflow.documentScan
        if (!unified && !file) nav.replaceTop(Screen.Pages)
        else if (d.pages.isEmpty()) nav.openCamera(file)
        else nav.openPages(file)
    }
    var query by remember { mutableStateOf("") }
    var renaming by remember { mutableStateOf<ScanDocument?>(null) }
    var tagging by remember { mutableStateOf<ScanDocument?>(null) }
    var deleting by remember { mutableStateOf<ScanDocument?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    var importResult by remember { mutableStateOf<String?>(null) }
    fun importUris(uris: List<Uri>) {
        if (uris.isNotEmpty()) library.enqueueImport(uris, importWorkflow) { summary ->
            val document = library.state.value.activeDocument
            if (summary.failures.isEmpty() && document != null && summary.importedPages > 0) open(document)
            else importResult = "已导入 ${summary.importedPages} 页。\n" + summary.failures.joinToString("\n")
        }
    }
    val importLauncher = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { importUris(it) }
    val photoLauncher = rememberLauncherForActivityResult(ActivityResultContracts.PickMultipleVisualMedia(50)) { importUris(it) }
    photos?.let { fromPhotos ->
        fun choose(workflow: ScanWorkflow) {
            importWorkflow = workflow; photos = null
            if (fromPhotos) photoLauncher.launch(androidx.activity.result.PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
            else importLauncher.launch(arrayOf("image/*", "application/pdf"))
        }
        AlertDialog(onDismissRequest = { photos = null }, title = { Text(if (fromPhotos) "相册导入" else "文件导入") },
            text = { Column {
                TextButton(onClick = { choose(ScanWorkflow.documentScan) }) { Text("文件扫描 · 保留原图并增强") }
                TextButton(onClick = { choose(ScanWorkflow.textRecognition) }) { Text("文字识别 · 在本机提取文字") }
            } }, confirmButton = { TextButton(onClick = { photos = null }) { Text("取消") } })
    }
    val context = androidx.compose.ui.platform.LocalContext.current
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    val restoreLauncher = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri: Uri? ->
        if (uri != null) scope.launch {
            runCatching { library.restoreBackup(uri) }
                .onSuccess { importResult = "备份已恢复为新任务。" }.onFailure { error = "恢复未完成，原任务未被覆盖：${it.message}" }
        }
    }
    fun backup(d: ScanDocument) = scope.launch {
        runCatching { library.backupDocument(d.id) }
            .onSuccess { shareFiles(context, listOf(it), "application/octet-stream") }.onFailure { error = it.message }
    }
    val documents = remember(st.documents, query, filter, home, unified) {
        val matches = library.searchDocuments(query).filter { doc ->
            when {
                home -> doc.pages.isNotEmpty()
                !unified || filter == 2 -> doc.workflow == ScanWorkflow.textRecognition
                filter == 1 -> doc.workflow == ScanWorkflow.documentScan
                filter == 3 -> doc.isFavorite
                else -> true
            }
        }.sortedByDescending { it.recentDate }
        if (home) matches.take(6) else matches
    }
    Scaffold(topBar = {
        if (!home) TopAppBar(title = { Text(if (unified) "我的文档" else "扫描任务", maxLines = 1) }, navigationIcon = {
            IconButton(onClick = { nav.pop() }) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "返回") }
        }, actions = {
            if (!unified) TextButton(onClick = { importLauncher.launch(arrayOf("image/*", "application/pdf")) }) { Text("导入") }
            TextButton(onClick = { restoreLauncher.launch(arrayOf("*/*")) }) { Text("恢复备份") }
            IconButton(onClick = { nav.push(Screen.RecycleBin) }) { Icon(Icons.Default.Delete, "回收站 · ${st.recycledItems.size}") }
            if (!unified) IconButton(onClick = { library.createDocument(); nav.pop() }) { Icon(Icons.Default.Add, "新建扫描任务") }
        })
    }) { padding ->
        Column(Modifier.padding(padding).fillMaxSize()) {
            if (!home) {
                OutlinedTextField(query, { query = it }, placeholder = { Text("搜索标题、标签或识别文字") }, singleLine = true,
                    modifier = Modifier.fillMaxWidth().focusRequester(focus).padding(horizontal = 12.dp, vertical = 6.dp))
                LaunchedEffect(focusSearch) { if (focusSearch) focus.requestFocus() }
                if (unified) Row(Modifier.horizontalScroll(rememberScrollState()).padding(horizontal = 12.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    listOf("全部", "文件扫描", "文字识别", "收藏").forEachIndexed { i, title ->
                        FilterChip(filter == i, { filter = i }, label = { Text(title) })
                    }
                }
            }
            LazyColumn(Modifier.fillMaxSize()) {
                if (home) item { HomeActions(library, nav) { photos = it } }
                if (documents.isEmpty()) item {
                    Text(if (home) "还没有文档。拍摄纸张，或从相册和文件导入。" else "没有匹配的文档", Modifier.padding(20.dp), color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                items(documents, key = { it.id }) { d ->
                    DocumentRow(d, !unified && d.id == st.activeDocumentID, library,
                        onOpen = { open(d) },
                        onRename = { renaming = d }, onTags = { tagging = d }, onDelete = { deleting = d }, onBackup = { backup(d) })
                    HorizontalDivider()
                }
            }
        }
        BusyOverlay(st.operationMessage)
    }
    renaming?.let { d ->
        TextInputDialog("重命名", "任务名称", d.title, onDismiss = { renaming = null }) { library.renameDocument(d.id, it); renaming = null }
    }
    tagging?.let { d ->
        TextInputDialog("编辑标签", "例如：学习, 工作, 书籍", d.tags.joinToString(", "),
            note = "用逗号或换行分隔标签，之后可在扫描任务中搜索。", onDismiss = { tagging = null }) {
            library.updateTags(d.id, it.split(Regex("[,，\\n]"))); tagging = null
        }
    }
    deleting?.let { d ->
        AlertDialog(onDismissRequest = { deleting = null }, title = { Text("删除“${d.title}”？") },
            text = { Text("任务中的扫描页和文字将移入回收站，可以恢复。") },
            confirmButton = { TextButton(onClick = { runCatching { library.removeDocument(d.id) }.onFailure { error = it.message }; deleting = null }) { Text("删除任务", color = Color.Red) } },
            dismissButton = { TextButton(onClick = { deleting = null }) { Text("取消") } })
    }
    importResult?.let { msg ->
        AlertDialog(onDismissRequest = { importResult = null }, title = { Text("处理结果") }, text = { Text(msg) },
            confirmButton = { TextButton(onClick = { importResult = null; st.activeDocument?.let { open(it) } }) { Text("好") } })
    }
    ErrorDialog(error) { error = null }
}

@Composable
private fun DocumentRow(d: ScanDocument, active: Boolean, library: ScanLibrary, onOpen: () -> Unit,
                        onRename: () -> Unit, onTags: () -> Unit, onDelete: () -> Unit, onBackup: () -> Unit) {
    var menu by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth().clickable(onClick = onOpen).padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(48.dp, 64.dp).clip(RoundedCornerShape(6.dp))) {
            d.pages.firstOrNull()?.let { FileImage(library.thumbnailFile(it), 200, Modifier.fillMaxSize(), ContentScale.Crop) }
                ?: Box(Modifier.fillMaxSize().background(Color(0x22888888)))
        }
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(d.title + if (d.isFavorite) "  ★" else "", style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis,
                color = if (active) MaterialTheme.colorScheme.primary else Color.Unspecified)
            val mode = if (d.workflow == ScanWorkflow.documentScan) "文件扫描" else "文字识别"
            Text("$mode · ${d.pages.size} 页 · ${dateFormat.format(Date(d.recentDate))}", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            if (d.tags.isNotEmpty()) Text(d.tags.joinToString(" · ") { "#$it" }, style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.primary)
        }
        Box {
            IconButton(onClick = { menu = true }) { Icon(Icons.Default.MoreVert, "任务管理") }
            DropdownMenu(menu, { menu = false }) {
                DropdownMenuItem(text = { Text(if (d.isFavorite) "取消收藏" else "收藏") }, onClick = { menu = false; library.toggleFavorite(d.id) })
                DropdownMenuItem(text = { Text("重命名") }, onClick = { menu = false; onRename() })
                DropdownMenuItem(text = { Text("编辑标签") }, onClick = { menu = false; onTags() })
                DropdownMenuItem(text = { Text("备份此任务") }, onClick = { menu = false; onBackup() })
                DropdownMenuItem(text = { Text("删除任务", color = Color.Red) }, onClick = { menu = false; onDelete() })
            }
        }
    }
}

@Composable
fun TextInputDialog(title: String, placeholder: String, initial: String, note: String? = null, singleLine: Boolean = true,
                    onDismiss: () -> Unit, onSave: (String) -> Unit) {
    var text by remember { mutableStateOf(initial) }
    AlertDialog(onDismissRequest = onDismiss, title = { Text(title) }, text = {
        Column {
            OutlinedTextField(text, { text = it }, placeholder = { Text(placeholder) }, singleLine = singleLine,
                modifier = Modifier.fillMaxWidth())
            note?.let { Text(it, style = MaterialTheme.typography.bodySmall, modifier = Modifier.padding(top = 6.dp)) }
        }
    }, confirmButton = { TextButton(onClick = { onSave(text) }) { Text("保存") } },
        dismissButton = { TextButton(onClick = onDismiss) { Text("取消") } })
}

fun pageStatus(page: ScanPage, st: LibraryState): String = when {
    page.id in st.failedOCR -> "识别失败 · 可重新识别"
    page.id in st.runningOCR || page.recognizedText == null -> "识别中"
    page.isTextManuallyEdited -> "文字已校对"
    else -> "文字已识别"
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PagesScreen(library: ScanLibrary, nav: Navigator) {
    val st by library.state.collectAsState()
    val document = st.activeDocument
    val pages = st.activePages
    var selecting by remember { mutableStateOf(false) }
    var sorting by remember { mutableStateOf(false) }
    var selected by remember { mutableStateOf(setOf<String>()) }
    var menu by remember { mutableStateOf(false) }
    var confirmDelete by remember { mutableStateOf(false) }
    var confirmReprocess by remember { mutableStateOf(false) }
    var watermark by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var exportEnhanced by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf<String?>(null) }
    val context = androidx.compose.ui.platform.LocalContext.current
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    val cloudSettings by library.cloud.state.collectAsState()
    fun enhance(ids: Set<String>, replacing: Boolean) {
        runCatching { library.enhancePages(ids, replacing) }.onFailure { e ->
            error = e.message
            if (e === cn.juanye.pageflow.cloud.CloudErrors.consentRequired || e === cn.juanye.pageflow.cloud.CloudErrors.missingKey) nav.push(Screen.CloudSettings)
        }
    }
    Scaffold(topBar = {
        TopAppBar(title = { Text(document?.title ?: "扫描页面", maxLines = 1, overflow = TextOverflow.Ellipsis) }, navigationIcon = {
            IconButton(onClick = { nav.pop() }) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "返回") }
        }, actions = {
            if (selecting) {
                TextButton(onClick = { selected = if (selected.size == pages.size) emptySet() else pages.map { it.id }.toSet() }) {
                    Text(if (selected.size == pages.size && pages.isNotEmpty()) "取消全选" else "全选")
                }
                TextButton(onClick = { enhance(selected, false); selecting = false; selected = emptySet() }, enabled = selected.isNotEmpty()) { Text("增强识别") }
                IconButton(onClick = { confirmDelete = true }, enabled = selected.isNotEmpty()) { Icon(Icons.Default.Delete, "删除") }
                TextButton(onClick = { selecting = false; selected = emptySet() }) { Text("完成") }
            } else if (sorting) {
                TextButton(onClick = { sorting = false }) { Text("结束排序") }
            } else {
                IconButton(onClick = { nav.openCamera(false) }) { Icon(Icons.Default.Add, "继续拍摄") }
                TextButton(onClick = { selecting = true }) { Text("选择") }
                Box {
                    IconButton(onClick = { menu = true }) { Icon(Icons.Default.MoreVert, "扫描文字操作") }
                    DropdownMenu(menu, { menu = false }) {
                        DropdownMenuItem(text = { Text("排序页面") }, onClick = { menu = false; sorting = true })
                        DropdownMenuItem(text = { Text("增强识别全部页面 · ${cloudSettings.region.title}") }, onClick = { menu = false; enhance(pages.map { it.id }.toSet(), false) })
                        DropdownMenuItem(text = { Text("导出增强结果") }, onClick = { menu = false; exportEnhanced = true })
                        DropdownMenuItem(text = { Text("增强识别设置") }, onClick = { menu = false; nav.push(Screen.CloudSettings) })
                        if (st.cloudStates.values.any { it.isPending }) DropdownMenuItem(text = { Text("取消增强识别") }, onClick = { menu = false; library.cancelCloudOCR(null) })
                        DropdownMenuItem(text = { Text("重新整理本任务文字") }, onClick = { menu = false; confirmReprocess = true })
                        DropdownMenuItem(text = { Text("批量去除水印文字") }, onClick = { menu = false; watermark = true })
                        if (!document?.watermarkText.isNullOrEmpty()) DropdownMenuItem(text = { Text("停止水印过滤") },
                            onClick = { menu = false; library.clearWatermarkText() })
                        DropdownMenuItem(text = { Text("回收站 · ${st.recycledItems.size} 页") }, onClick = { menu = false; nav.push(Screen.RecycleBin) })
                    }
                }
            }
        })
    }) { padding ->
        if (pages.isEmpty()) {
            Box(Modifier.padding(padding).fillMaxSize(), contentAlignment = Alignment.Center) { Text("暂无扫描页") }
        } else LazyVerticalGrid(GridCells.Adaptive(110.dp), Modifier.padding(padding).fillMaxSize(),
            contentPadding = androidx.compose.foundation.layout.PaddingValues(8.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            itemsIndexed(pages, key = { _, p -> p.id }) { index, page ->
                val isSelected = page.id in selected
                Column(Modifier.clip(RoundedCornerShape(8.dp))
                    .border(if (isSelected) 3.dp else 0.dp, MaterialTheme.colorScheme.primary, RoundedCornerShape(8.dp))
                    .clickable {
                        when {
                            selecting -> selected = if (isSelected) selected - page.id else selected + page.id
                            sorting -> Unit
                            else -> nav.push(Screen.PageDetail(page.id))
                        }
                    }) {
                    Box(Modifier.fillMaxWidth().aspectRatio(0.72f)) {
                        FileImage(library.thumbnailFile(page), 320, Modifier.fillMaxSize(), ContentScale.Crop)
                        if (isSelected) Icon(Icons.Default.CheckCircle, null, tint = MaterialTheme.colorScheme.primary,
                            modifier = Modifier.align(Alignment.TopEnd).padding(4.dp))
                    }
                    if (sorting) Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                        IconButton(onClick = { library.movePage(index, index - 1) }, enabled = index > 0) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "前移") }
                        Text("${index + 1}", modifier = Modifier.align(Alignment.CenterVertically))
                        IconButton(onClick = { library.movePage(index, index + 1) }, enabled = index < pages.size - 1) { Icon(Icons.AutoMirrored.Filled.ArrowForward, "后移") }
                    } else {
                        Text("第 ${index + 1} 页", fontSize = 13.sp, modifier = Modifier.padding(horizontal = 6.dp, vertical = 2.dp))
                        val status = pageStatus(page, st)
                        Text(status, fontSize = 11.sp, color = if (page.id in st.failedOCR) Color.Red else MaterialTheme.colorScheme.onSurfaceVariant,
                            modifier = Modifier.padding(start = 6.dp, end = 6.dp))
                        val cloudState = st.cloudStates[page.id]
                        val cloudText = cloudState?.title ?: if (page.enhancement(cloudSettings.region) != null) "已增强" else null
                        Text(cloudText ?: "", fontSize = 11.sp, maxLines = 1, overflow = TextOverflow.Ellipsis,
                            color = if (cloudState is cn.juanye.pageflow.data.CloudOCRState.Failed) Color.Red else MaterialTheme.colorScheme.primary,
                            modifier = Modifier.padding(start = 6.dp, end = 6.dp, bottom = 6.dp))
                    }
                }
            }
        }
    }
    if (confirmDelete) AlertDialog(onDismissRequest = { confirmDelete = false }, title = { Text("删除所选的 ${selected.size} 页？") },
        text = { Text("所选页面会移入回收站，可以恢复。") },
        confirmButton = { TextButton(onClick = {
            runCatching { library.removePages(selected) }.onFailure { error = it.message }
            selected = emptySet(); selecting = false; confirmDelete = false
        }) { Text("删除 ${selected.size} 页", color = Color.Red) } },
        dismissButton = { TextButton(onClick = { confirmDelete = false }) { Text("取消") } })
    if (confirmReprocess) AlertDialog(onDismissRequest = { confirmReprocess = false }, title = { Text("重新识别并整理本任务文字？") },
        text = { Text("将按页面阅读顺序重新识别，整理段落并过滤重复页眉页脚。自动识别的文字会更新，手动校对过的文字会保留。") },
        confirmButton = { TextButton(onClick = { library.reprocessActiveDocumentOCR(); confirmReprocess = false }) { Text("重新整理") } },
        dismissButton = { TextButton(onClick = { confirmReprocess = false }) { Text("取消") } })
    if (exportEnhanced) EnhancedExportDialog(onDismiss = { exportEnhanced = false }) { format ->
        exportEnhanced = false
        scope.launch {
            busy = "正在生成增强文档"
            val result = runCatching { library.exportEnhanced(null, format) }
            busy = null
            result.onSuccess { f -> if (format == cn.juanye.pageflow.cloud.CloudOCRExportFormat.pdf) viewFile(context, f, format.mime) else shareFiles(context, listOf(f), format.mime) }
                .onFailure { error = it.message }
        }
    }
    BusyOverlay(busy)
    if (watermark) TextInputDialog("批量去除水印文字", "输入水印文字", document?.watermarkText ?: "", onDismiss = { watermark = false }) {
        library.removeWatermarkText(it); watermark = false
    }
    ErrorDialog(error) { error = null }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun RecycleBinScreen(library: ScanLibrary, nav: Navigator) {
    val st by library.state.collectAsState()
    val items = st.recycledItems.sortedByDescending { it.deletedAt }
    var selected by remember { mutableStateOf(setOf<String>()) }
    var confirm by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var preview by remember { mutableStateOf<String?>(null) }
    Scaffold(topBar = {
        TopAppBar(title = { Text("回收站") }, navigationIcon = {
            IconButton(onClick = { nav.pop() }) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "返回") }
        }, actions = {
            if (items.isNotEmpty()) TextButton(onClick = { selected = if (selected.size == items.size) emptySet() else items.map { it.id }.toSet() }) {
                Text(if (selected.size == items.size) "取消全选" else "全选")
            }
        })
    }, bottomBar = {
        if (selected.isNotEmpty()) Row(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surfaceVariant).padding(8.dp),
            horizontalArrangement = Arrangement.SpaceEvenly) {
            TextButton(onClick = {
                runCatching { library.restoreItems(selected) }.onFailure { error = it.message }; selected = emptySet()
            }) { Text("恢复 ${selected.size} 页") }
            TextButton(onClick = { confirm = true }) { Text("彻底删除", color = Color.Red) }
        }
    }) { padding ->
        Column(Modifier.padding(padding).fillMaxSize()) {
            Text("手动删除和自动判为疑似重复的页面会保留在这里。点开页面检查后可恢复；只有“彻底删除”才会移除文件。",
                style = MaterialTheme.typography.bodySmall, modifier = Modifier.padding(12.dp))
            if (items.isEmpty()) Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                Column(horizontalAlignment = Alignment.CenterHorizontally) { Text("回收站为空"); Text("删除或自动排除的扫描页会显示在这里。", style = MaterialTheme.typography.bodySmall) }
            } else LazyColumn {
                items(items, key = { it.id }) { item ->
                    val isSelected = item.id in selected
                    Row(Modifier.fillMaxWidth().clickable { selected = if (isSelected) selected - item.id else selected + item.id }.padding(10.dp),
                        verticalAlignment = Alignment.CenterVertically) {
                        Box(Modifier.size(48.dp, 64.dp).clip(RoundedCornerShape(6.dp)).clickable { preview = item.id }) {
                            FileImage(library.thumbnailFile(item.page), 200, Modifier.fillMaxSize(), ContentScale.Crop)
                        }
                        Spacer(Modifier.width(12.dp))
                        Column(Modifier.weight(1f)) {
                            Text(item.documentTitle, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            Text("原第 ${item.originalIndex + 1} 页 · ${item.reason.title}", style = MaterialTheme.typography.bodySmall)
                        }
                        if (isSelected) Icon(Icons.Default.CheckCircle, null, tint = MaterialTheme.colorScheme.primary)
                    }
                    HorizontalDivider()
                }
            }
        }
    }
    preview?.let { id ->
        val item = st.recycledItems.firstOrNull { it.id == id }
        if (item == null) preview = null else AlertDialog(onDismissRequest = { preview = null },
            title = { Text("原第 ${item.originalIndex + 1} 页") },
            text = {
                Column {
                    FileImage(library.imageFile(item.page), 1400, Modifier.fillMaxWidth().aspectRatio(0.72f))
                    Text(item.page.recognizedText?.take(300) ?: "此页尚无识别文字，恢复后可重新识别。",
                        style = MaterialTheme.typography.bodySmall, modifier = Modifier.padding(top = 6.dp))
                }
            },
            confirmButton = { TextButton(onClick = {
                runCatching { library.restoreItems(setOf(id)) }.onFailure { error = it.message }; preview = null
            }) { Text("恢复此页") } },
            dismissButton = { TextButton(onClick = { preview = null }) { Text("关闭") } })
    }
    if (confirm) AlertDialog(onDismissRequest = { confirm = false }, title = { Text("彻底删除所选的 ${selected.size} 页？") },
        text = { Text("扫描图片和文字将从设备上永久移除，此操作无法撤销。") },
        confirmButton = { TextButton(onClick = { library.permanentlyDelete(selected); selected = emptySet(); confirm = false }) { Text("彻底删除", color = Color.Red) } },
        dismissButton = { TextButton(onClick = { confirm = false }) { Text("取消") } })
    ErrorDialog(error) { error = null }
}
