package cn.juanye.pageflow.ui

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.view.PreviewView
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AddAPhoto
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Folder
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalLifecycleOwner
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import cn.juanye.pageflow.Navigator
import cn.juanye.pageflow.Screen
import cn.juanye.pageflow.data.Exporters
import cn.juanye.pageflow.data.ScanLibrary
import cn.juanye.pageflow.model.PDFPaper
import cn.juanye.pageflow.ocr.LocalOCREngine
import cn.juanye.pageflow.scan.CameraScanner
import cn.juanye.pageflow.scan.P2
import cn.juanye.pageflow.scan.ScannerOrientationMode
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import kotlin.math.max

@Composable
fun ScanScreen(library: ScanLibrary, scanner: CameraScanner, nav: Navigator, documentMode: Boolean = false) {
    val view = androidx.compose.ui.platform.LocalView.current
    val prefs = LocalContext.current.getSharedPreferences("pageflow.ui", 0)
    val replacingNow = library.state.collectAsState().value.replacementTargetPageID != null
    androidx.activity.compose.BackHandler(enabled = replacingNow) {
        library.cancelReplacement()
        nav.openPages(documentMode)
    }
    androidx.activity.compose.BackHandler(enabled = library.state.collectAsState().value.pendingCaptureCount > 0 || scanner.state.collectAsState().value.isCapturing) { }
    DisposableEffect(documentMode) {
        scanner.documentScanEnabled = documentMode
        if (documentMode) {
            scanner.setScansSpread(false)
            scanner.setAutoEnabled(!prefs.getBoolean("manual", false) && !replacingNow)
        }
        onDispose { scanner.documentScanEnabled = false }
    }
    val context = LocalContext.current
    val owner = LocalLifecycleOwner.current
    val lib by library.state.collectAsState()
    val sc by scanner.state.collectAsState()
    var hasPermission by remember {
        mutableStateOf(ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED)
    }
    var denied by remember { mutableStateOf(false) }
    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        hasPermission = granted; denied = !granted
    }
    LaunchedEffect(Unit) { if (!hasPermission) launcher.launch(Manifest.permission.CAMERA) }

    var showMenu by remember { mutableStateOf(false) }
    var showFinish by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf<String?>(null) }
    var notice by remember { mutableStateOf<String?>(null) }
    var spreadBeforeReplacement by rememberSaveable { mutableStateOf<Boolean?>(null) }
    val scope = rememberCoroutineScope()

    LaunchedEffect(lib.pendingCaptureCount) { scanner.setStorageBusy(lib.pendingCaptureCount >= if (documentMode) 1 else 2) }
    // Replacement scans exactly one leaf.
    LaunchedEffect(lib.replacementTargetPageID) {
        if (lib.replacementTargetPageID != null) {
            if (spreadBeforeReplacement == null) spreadBeforeReplacement = sc.scansSpread
            scanner.setAutoEnabled(false)
            scanner.setScansSpread(false)
        } else spreadBeforeReplacement?.let { scanner.setScansSpread(it); spreadBeforeReplacement = null }
    }
    DisposableEffect(Unit) {
        scanner.onCapture = { payload ->
            val replacing = library.state.value.replacementTargetPageID
            val number = replacing?.let { id -> library.state.value.activePages.indexOfFirst { it.id == id } + 1 }
            library.enqueueCapture(payload) { result ->
                if (result.isSuccess && prefs.getBoolean("feedback", true)) {
                    view.performHapticFeedback(android.view.HapticFeedbackConstants.VIRTUAL_KEY)
                }
                if (replacing != null) {
                    notice = result.fold({ "第 ${number ?: 1} 页已重扫，原页已移入回收站" }, { "重扫页保存失败，原页仍然保留：${it.message}" })
                    if (result.isSuccess && documentMode) { nav.filePosition = (number ?: 1) - 1; nav.openPages(true) }
                } else if (documentMode && result.isSuccess) {
                    nav.filePosition = library.state.value.activePages.lastIndex.coerceAtLeast(0)
                }
            }
        }
        onDispose { scanner.onCapture = null; scanner.setAutoEnabled(false) }
    }

    val turns = sc.quarterTurns
    val iconRotation = -90f * turns

    Box(Modifier.fillMaxSize().background(Color.Black)) {
        if (hasPermission) {
            AndroidView(factory = { ctx ->
                PreviewView(ctx).apply {
                    scaleType = PreviewView.ScaleType.FILL_CENTER
                    implementationMode = PreviewView.ImplementationMode.COMPATIBLE
                }.also { scanner.bind(owner, it) }
            }, modifier = Modifier.fillMaxSize(), onRelease = { scanner.unbind() })
            OutlineOverlay(sc.outline, turns, sc.previewAspect, sc.isCapturing)
        } else {
            Column(Modifier.fillMaxSize().padding(32.dp), verticalArrangement = Arrangement.Center, horizontalAlignment = Alignment.CenterHorizontally) {
                Text("无法使用摄像头", color = Color.White, style = MaterialTheme.typography.titleLarge)
                Text(if (denied) "请在系统设置中允许使用相机" else "正在请求相机权限", color = Color.White.copy(0.8f))
                if (denied) TextButton(onClick = {
                    context.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", context.packageName, null)))
                }) { Text("打开设置") }
            }
        }

        // Top bar
        Column(Modifier.fillMaxWidth().statusBarsPadding().padding(horizontal = 12.dp, vertical = 6.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Row(Modifier.weight(1f).clip(RoundedCornerShape(18.dp)).background(Color(0x99000000))
                    .clickable(enabled = !replacingNow && !sc.isCapturing && lib.pendingCaptureCount == 0) { nav.push(if (documentMode) Screen.FileTasks else Screen.Documents) }.padding(horizontal = 12.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Default.Folder, null, tint = Color.White, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(6.dp))
                    Text(lib.activeDocument?.title ?: "卷页扫描", color = Color.White, maxLines = 1, fontSize = 15.sp)
                }
                Spacer(Modifier.width(8.dp))
                if (documentMode) {
                    TextButton(enabled = !replacingNow && !sc.isCapturing && lib.pendingCaptureCount == 0, onClick = { nav.openPages(true) }) {
                        Text("已扫描 ${lib.activePages.size}", color = Color.White)
                    }
                } else Box {
                    IconButton(onClick = { showMenu = true }, modifier = Modifier.clip(CircleShape).background(Color(0x99000000))) {
                        Icon(Icons.Default.MoreVert, "扫描方向与更多操作", tint = Color.White)
                    }
                    ScanMenu(showMenu, { showMenu = false }, library, scanner, sc.orientationMode, nav)
                }
            }
            Spacer(Modifier.height(8.dp))
            val status = when {
                lib.replacementTargetPageID != null && lib.pendingCaptureCount > 0 -> "正在保存重扫页，原页将在成功后移入回收站"
                lib.pendingCaptureCount > 0 && !sc.isCapturing -> "正在保存扫描页"
                lib.runningOCR.isNotEmpty() && !sc.autoEnabled -> "正在识别文字（${lib.runningOCR.size}）"
                else -> sc.statusText
            }
            Text(status, color = Color.White, fontSize = 14.sp, textAlign = TextAlign.Center,
                modifier = Modifier.align(Alignment.CenterHorizontally).rotate(if (turns % 2 == 0) 0f else 0f)
                    .clip(RoundedCornerShape(14.dp)).background(Color(0xAA000000)).padding(horizontal = 14.dp, vertical = 6.dp))
            lib.replacementTargetPageID?.let { target ->
                val number = lib.activePages.indexOfFirst { it.id == target } + 1
                Spacer(Modifier.height(8.dp))
                Row(Modifier.align(Alignment.CenterHorizontally).clip(RoundedCornerShape(14.dp)).background(Color(0xCCFF9500))
                    .padding(start = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text("重扫第 $number 页 · 仅替换这一页", color = Color.White, fontSize = 14.sp)
                    TextButton(enabled = !sc.isCapturing && lib.pendingCaptureCount == 0, onClick = { library.cancelReplacement(); nav.openPages(documentMode) }) { Text("取消重扫", color = Color.White) }
                }
            }
        }

        // Bottom toolbar
        Column(Modifier.align(Alignment.BottomCenter).fillMaxWidth().background(Color(0xAA000000)).navigationBarsPadding()
            .padding(horizontal = 12.dp, vertical = 10.dp)) {
            if (documentMode) Text("文件扫描 · 纸张四周保留余量，保存后自动增强", color = Color.White, fontSize = 12.sp)
            else Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.Center) {
                SegButton("单页", !sc.scansSpread, lib.replacementTargetPageID == null) { scanner.setScansSpread(false) }
                SegButton("双页", sc.scansSpread, lib.replacementTargetPageID == null) { scanner.setScansSpread(true) }
            }
            Spacer(Modifier.height(10.dp))
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.SpaceEvenly) {
                // Pages thumbnail
                val last = lib.activePages.lastOrNull()
                Box(Modifier.size(52.dp).rotate(iconRotation).clip(RoundedCornerShape(8.dp)).border(1.dp, Color.White, RoundedCornerShape(8.dp))
                    .clickable(enabled = !replacingNow && !sc.isCapturing && lib.pendingCaptureCount == 0) { nav.openPages(documentMode) }, contentAlignment = Alignment.Center) {
                    if (last != null) FileImage(library.thumbnailFile(last), 200, Modifier.fillMaxSize(), ContentScale.Crop)
                    Text("${lib.activePages.size}", color = Color.White, fontWeight = FontWeight.Bold,
                        modifier = Modifier.clip(RoundedCornerShape(6.dp)).background(Color(0x99000000)).padding(horizontal = 5.dp))
                }
                if (!documentMode) ToolButton(Icons.Default.AddAPhoto, "补扫", iconRotation, sc.isRunning && !sc.isCapturing) { scanner.captureManually() }
                if (documentMode) {
                    Box(Modifier.size(76.dp).border(2.dp, Color.White, CircleShape).padding(6.dp).clip(CircleShape)
                        .background(Color.White).clickable(enabled = sc.isRunning && !sc.isCapturing && lib.pendingCaptureCount == 0) { scanner.captureManually() },
                        contentAlignment = Alignment.Center) {
                        Icon(Icons.Default.AddAPhoto, if (replacingNow) "重扫此页" else "手动拍摄", tint = Color(0xFF106650))
                    }
                    ToolButton(if (sc.autoEnabled) Icons.Default.Pause else Icons.Default.PlayArrow, if (sc.autoEnabled) "暂停自动" else "开启自动",
                        iconRotation, !replacingNow && sc.isRunning && !sc.isCapturing) { scanner.setAutoEnabled(!sc.autoEnabled) }
                } else {
                Box(Modifier.size(74.dp).rotate(iconRotation).clip(CircleShape)
                    .background(if (sc.autoEnabled) Color(0xFF9E402D) else Color(0xFF106650))
                    .clickable(enabled = sc.isRunning && !replacingNow) { scanner.setAutoEnabled(!sc.autoEnabled) }, contentAlignment = Alignment.Center) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        Icon(if (sc.autoEnabled) Icons.Default.Pause else Icons.Default.PlayArrow, null, tint = Color.White)
                        Text(if (sc.autoEnabled) "暂停" else "开始", color = Color.White, fontSize = 12.sp)
                    }
                }
                ToolButton(Icons.Default.Folder, "任务", iconRotation, !replacingNow && !sc.isCapturing && lib.pendingCaptureCount == 0) { nav.push(Screen.Documents) }
                ToolButton(Icons.Default.Check, "完成", iconRotation, !replacingNow && lib.activePages.isNotEmpty() && !sc.isCapturing && lib.pendingCaptureCount == 0) {
                    scanner.setAutoEnabled(false)
                    showFinish = true
                }
                }
            }
        }

        BusyOverlay(busy ?: lib.operationMessage)
    }

    if (showFinish) {
        ExportDialog(onDismiss = { showFinish = false }) { kind ->
            showFinish = false
            val document = library.state.value.activeDocument ?: return@ExportDialog
            scope.launch {
                busy = kind.busyText
                val result = runCatching {
                    Exporters.checkReady(document, library.state.value)
                    withContext(Dispatchers.IO) { kind.run(context, document, library) }
                }
                busy = null
                result.onSuccess { files ->
                    if (files.size == 1 && kind.mime == "application/pdf") viewFile(context, files[0], kind.mime)
                    else shareFiles(context, files, kind.mime)
                }.onFailure { notice = it.message }
            }
        }
    }
    notice?.let { AlertDialog(onDismissRequest = { notice = null }, text = { Text(it) },
        confirmButton = { TextButton(onClick = { notice = null }) { Text("好") } }) }
    ErrorDialog(lib.lastError) { library.setError(null) }
}

enum class ExportKind(val title: String, val busyText: String, val mime: String) {
    TextA4("原排版文字 PDF · A4", "正在生成 PDF", "application/pdf"),
    TextA5("原排版文字 PDF · A5", "正在生成 PDF", "application/pdf"),
    ImagesA4("扫描图片 PDF · A4", "正在生成 PDF", "application/pdf"),
    Stitched("裁剪拼接长图", "正在拼接扫描图片", "image/jpeg"),
    PageImages("裁剪后的逐页图片", "正在整理扫描图片", "image/jpeg"),
    Txt("导出文字 · TXT", "正在导出文字", "text/plain");

    fun run(context: android.content.Context, document: cn.juanye.pageflow.model.ScanDocument, library: ScanLibrary): List<File> = when (this) {
        TextA4 -> listOf(Exporters.exportTextPDF(context, document, library, PDFPaper.A4))
        TextA5 -> listOf(Exporters.exportTextPDF(context, document, library, PDFPaper.A5))
        ImagesA4 -> listOf(Exporters.exportImagePDF(context, document, library, PDFPaper.A4))
        Stitched -> Exporters.exportStitchedImage(context, document, library)
        PageImages -> Exporters.exportPageImages(context, document, library)
        Txt -> listOf(Exporters.exportText(context, document, library))
    }
}

@Composable
fun ExportDialog(onDismiss: () -> Unit, onPick: (ExportKind) -> Unit) {
    AlertDialog(onDismissRequest = onDismiss, title = { Text("完成扫描") }, text = {
        Column {
            ExportKind.entries.forEach { kind ->
                Text(kind.title, modifier = Modifier.fillMaxWidth().clickable { onPick(kind) }.padding(vertical = 12.dp))
                HorizontalDivider()
            }
        }
    }, confirmButton = { TextButton(onClick = onDismiss) { Text("取消") } })
}

@Composable
private fun ScanMenu(expanded: Boolean, onDismiss: () -> Unit, library: ScanLibrary, scanner: CameraScanner,
                     mode: ScannerOrientationMode, nav: Navigator) {
    val context = LocalContext.current
    var engine by remember { mutableStateOf(LocalOCREngine.current(context)) }
    DropdownMenu(expanded, onDismiss) {
        Text("扫描方向", style = MaterialTheme.typography.labelMedium, modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp))
        ScannerOrientationMode.entries.forEach { m ->
            DropdownMenuItem(text = { Text((if (m == mode) "✓ " else "    ") + m.title) }, onClick = { scanner.setOrientationMode(m); onDismiss() })
        }
        HorizontalDivider()
        Text("本地文字识别（仅影响之后的识别）", style = MaterialTheme.typography.labelMedium, modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp))
        LocalOCREngine.entries.forEach { e ->
            DropdownMenuItem(text = { Text((if (e == engine) "✓ " else "    ") + e.title) }, onClick = { LocalOCREngine.set(context, e); engine = e; onDismiss() })
        }
        HorizontalDivider()
        DropdownMenuItem(text = { Text("新建扫描任务") }, onClick = { library.createDocument(); onDismiss() })
        DropdownMenuItem(text = { Text("整理扫描页面") }, onClick = { onDismiss(); nav.push(Screen.Pages) })
        DropdownMenuItem(text = { Text("回收站") }, onClick = { onDismiss(); nav.push(Screen.RecycleBin) })
        DropdownMenuItem(text = { Text("增强识别设置（MiniCPM / OXR）") }, onClick = { onDismiss(); nav.push(Screen.CloudSettings) })
    }
}

@Composable
private fun SegButton(title: String, selected: Boolean, enabled: Boolean, onClick: () -> Unit) {
    Text(title, color = if (selected) Color.Black else Color.White, fontSize = 14.sp,
        modifier = Modifier.padding(horizontal = 4.dp).clip(RoundedCornerShape(14.dp))
            .background(if (selected) Color.White else Color(0x55FFFFFF))
            .clickable(enabled = enabled, onClick = onClick).padding(horizontal = 18.dp, vertical = 6.dp))
}

@Composable
private fun ToolButton(icon: androidx.compose.ui.graphics.vector.ImageVector, label: String, rotation: Float, enabled: Boolean, onClick: () -> Unit) {
    Column(Modifier.rotate(rotation).clip(RoundedCornerShape(10.dp)).clickable(enabled = enabled, onClick = onClick).padding(6.dp),
        horizontalAlignment = Alignment.CenterHorizontally) {
        Icon(icon, label, tint = if (enabled) Color.White else Color.Gray)
        Text(label, color = if (enabled) Color.White else Color.Gray, fontSize = 11.sp)
    }
}

/** Draws the live page outline; [turns] maps physical-upright coordinates back to the portrait preview. */
@Composable
private fun OutlineOverlay(outline: List<P2>?, turns: Int, aspect: Double, capturing: Boolean) {
    Canvas(Modifier.fillMaxSize()) {
        val corners = outline ?: return@Canvas
        val scale = max(size.width / aspect, size.height.toDouble())
        val dw = aspect * scale; val dh = scale
        val ox = (size.width - dw) / 2; val oy = (size.height - dh) / 2
        fun map(p: P2): Offset {
            var x = p.x; var y = p.y
            repeat(((turns % 4) + 4) % 4) { val nx = y; val ny = 1 - x; x = nx; y = ny }
            return Offset((ox + x * dw).toFloat(), (oy + y * dh).toFloat())
        }
        val path = Path()
        corners.map(::map).forEachIndexed { i, o -> if (i == 0) path.moveTo(o.x, o.y) else path.lineTo(o.x, o.y) }
        path.close()
        val color = if (capturing) Color(0xFFFFCC00) else Color(0xFF34C759)
        drawPath(path, color.copy(alpha = 0.18f))
        drawPath(path, color, style = Stroke(width = 3.dp.toPx()))
    }
}
