package cn.juanye.pageflow.ui

import android.annotation.SuppressLint
import android.content.Intent
import android.net.Uri
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Switch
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
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import cn.juanye.pageflow.Navigator
import cn.juanye.pageflow.cloud.CloudOCRExportFormat
import cn.juanye.pageflow.cloud.CloudOCRExportPage
import cn.juanye.pageflow.cloud.CloudOCRExporter
import cn.juanye.pageflow.data.ScanLibrary
import cn.juanye.pageflow.model.MiniCPMRegion
import cn.juanye.pageflow.model.MiniCPMResult

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CloudSettingsScreen(library: ScanLibrary, nav: Navigator) {
    val context = LocalContext.current
    val cloud = library.cloud
    val settings by cloud.state.collectAsState()
    var keyText by remember(settings.region, settings.credentialRevision) { mutableStateOf("") }
    val hasKey = remember(settings.region, settings.credentialRevision) { cloud.apiKey(settings.region) != null }
    var askConsent by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    fun open(url: String) = runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url))) }

    Scaffold(topBar = {
        TopAppBar(title = { Text("增强识别") }, navigationIcon = {
            IconButton(onClick = { nav.pop() }) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "返回") }
        })
    }) { padding ->
        Column(Modifier.padding(padding).fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp)) {
            Text("复杂表格、公式和阅读顺序可提交到云端文档识别服务。结果单独保存，不会覆盖本地识别和人工校对。",
                style = MaterialTheme.typography.bodyMedium)
            Spacer(Modifier.height(12.dp))
            Text("识别服务", style = MaterialTheme.typography.titleSmall)
            MiniCPMRegion.entries.forEach { region ->
                Row(Modifier.fillMaxWidth().clickable { cloud.setRegion(region) }, verticalAlignment = Alignment.CenterVertically) {
                    RadioButton(settings.region == region, onClick = { cloud.setRegion(region) })
                    Column {
                        Text(region.title)
                        Text(region.modelName + " · " + region.host, style = MaterialTheme.typography.bodySmall)
                    }
                }
            }
            Text("切换服务会关闭上传授权和自动处理，并取消本机待处理请求，需要重新同意。", style = MaterialTheme.typography.bodySmall)
            HorizontalDivider(Modifier.padding(vertical = 12.dp))

            if (!settings.region.isOXR) {
                Text("API Key（${settings.region.title}）", style = MaterialTheme.typography.titleSmall)
                Text(if (hasKey) "已保存在本机（Android Keystore 加密，不进入备份）。" else "尚未保存。", style = MaterialTheme.typography.bodySmall)
                OutlinedTextField(keyText, { keyText = it }, placeholder = { Text("粘贴 API Key") }, singleLine = true,
                    visualTransformation = PasswordVisualTransformation(), modifier = Modifier.fillMaxWidth().padding(vertical = 6.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Button(onClick = { runCatching { cloud.saveAPIKey(keyText) }.onFailure { error = it.message } }, enabled = keyText.isNotBlank()) { Text("保存") }
                    if (hasKey) OutlinedButton(onClick = { cloud.saveAPIKey(""); library.cancelCloudOCR(null) }) { Text("移除密钥") }
                    TextButton(onClick = { open(settings.region.keysURL) }) { Text("获取密钥") }
                }
                Text("移除密钥会停止本机待处理请求，但不会撤销服务方的密钥，远程撤销请在 ModelBest 控制台完成。", style = MaterialTheme.typography.bodySmall)
            } else {
                Text("SoMark OXR 官方免费体验，无需个人密钥；免费服务没有稳定性保证。", style = MaterialTheme.typography.bodySmall)
            }
            TextButton(onClick = { open(settings.region.documentationURL) }) { Text("服务说明与条款") }
            HorizontalDivider(Modifier.padding(vertical = 12.dp))

            Row(verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text("允许上传扫描图片", style = MaterialTheme.typography.titleSmall)
                    Text("发送至 ${settings.region.host}", style = MaterialTheme.typography.bodySmall)
                }
                Switch(settings.uploadAuthorized, onCheckedChange = { if (it) askConsent = true else cloud.revokeUploads() })
            }
            Spacer(Modifier.height(8.dp))
            Row(verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text("新页面自动增强", style = MaterialTheme.typography.titleSmall)
                    Text("开启后，新保存的扫描页或导入页会自动提交。", style = MaterialTheme.typography.bodySmall)
                }
                Switch(settings.automaticallyEnhance, enabled = settings.uploadAuthorized, onCheckedChange = { cloud.setAutomaticallyEnhance(it) })
            }
            Spacer(Modifier.height(12.dp))
            Text("单页和任务批量识别由你主动提交。已经送达云端的请求不能由本机取消来撤回。云端图片的保留、删除和训练使用由所选服务的条款决定。",
                style = MaterialTheme.typography.bodySmall)
        }
    }
    if (askConsent) AlertDialog(onDismissRequest = { askConsent = false }, title = { Text("允许上传扫描页？") }, text = {
        Text("提交增强识别的扫描图片将通过 HTTPS 发送至 ${settings.region.host}（${settings.region.title}）。" +
            "图片可能包含个人、财务或机密信息" + (if (settings.region == MiniCPMRegion.global || settings.region == MiniCPMRegion.oxrGlobal) "；国际站可能涉及跨境传输" else "") +
            "。" + (if (settings.region.isOXR) "免费并不等于文档内容留在手机。" else ""))
    }, confirmButton = { TextButton(onClick = { cloud.authorizeUploads(); askConsent = false }) { Text("同意并允许") } },
        dismissButton = { TextButton(onClick = { askConsent = false }) { Text("取消") } })
    ErrorDialog(error) { error = null }
}

@Composable
fun EnhancedExportDialog(onDismiss: () -> Unit, onPick: (CloudOCRExportFormat) -> Unit) {
    AlertDialog(onDismissRequest = onDismiss, title = { Text("导出增强结果") }, text = {
        Column {
            CloudOCRExportFormat.entries.forEach { f ->
                Text(f.title, Modifier.fillMaxWidth().clickable { onPick(f) }.padding(vertical = 12.dp))
                HorizontalDivider()
            }
        }
    }, confirmButton = { TextButton(onClick = onDismiss) { Text("取消") } })
}

/** Same renderer as export (bundled markdown-it / KaTeX / DOMPurify), with network access blocked. */
@SuppressLint("SetJavaScriptEnabled")
@Composable
fun EnhancedPreview(result: MiniCPMResult, pageNumber: Int, modifier: Modifier) {
    val context = LocalContext.current
    val html = remember(result) { CloudOCRExporter.html(context, listOf(CloudOCRExportPage(pageNumber, result)), "第 $pageNumber 页") }
    AndroidView(factory = { ctx ->
        WebView(ctx).apply {
            settings.javaScriptEnabled = true
            settings.allowFileAccess = false
            settings.allowContentAccess = false
            settings.blockNetworkLoads = true
            webViewClient = object : WebViewClient() {
                override fun shouldOverrideUrlLoading(view: WebView?, request: android.webkit.WebResourceRequest?) = true
            }
            setBackgroundColor(android.graphics.Color.WHITE)
        }
    }, update = { it.loadDataWithBaseURL(null, html, "text/html", "utf-8", null) }, modifier = modifier)
}

@Composable
fun CloudStatusLine(text: String, failed: Boolean) {
    Text(text, color = if (failed) Color.Red else MaterialTheme.colorScheme.primary, style = MaterialTheme.typography.bodySmall)
}
