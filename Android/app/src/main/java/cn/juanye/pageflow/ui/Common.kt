package cn.juanye.pageflow.ui

import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.net.Uri
import android.util.LruCache
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.core.content.FileProvider
import cn.juanye.pageflow.image.ImageEditProcessing
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File

object BitmapCache {
    private val cache = object : LruCache<String, Bitmap>(64 * 1024 * 1024) {
        override fun sizeOf(key: String, value: Bitmap) = value.byteCount
    }

    suspend fun load(file: File, maxSide: Int): Bitmap? {
        val key = "${file.path}@$maxSide@${file.lastModified()}"
        cache.get(key)?.let { return it }
        return withContext(Dispatchers.IO) {
            if (!file.exists()) null else ImageEditProcessing.decodeSampled(file, maxSide)?.also { cache.put(key, it) }
        }
    }
}

@Composable
fun FileImage(file: File?, maxSide: Int, modifier: Modifier = Modifier, contentScale: ContentScale = ContentScale.Fit) {
    val bitmap by produceState<Bitmap?>(null, file?.path, maxSide) { value = file?.let { BitmapCache.load(it, maxSide) } }
    Box(modifier, contentAlignment = Alignment.Center) {
        val b = bitmap
        if (b != null) Image(b.asImageBitmap(), null, Modifier.fillMaxSize(), contentScale = contentScale)
        else Box(Modifier.fillMaxSize().background(Color(0x22888888)))
    }
}

fun shareFiles(context: Context, files: List<File>, mime: String) {
    if (files.isEmpty()) return
    val authority = context.packageName + ".files"
    val uris = files.map { FileProvider.getUriForFile(context, authority, it) }
    val intent = if (uris.size == 1) Intent(Intent.ACTION_SEND).apply {
        type = mime; putExtra(Intent.EXTRA_STREAM, uris[0])
    } else Intent(Intent.ACTION_SEND_MULTIPLE).apply {
        type = mime; putParcelableArrayListExtra(Intent.EXTRA_STREAM, ArrayList<Uri>(uris))
    }
    intent.clipData = ClipData.newRawUri("", uris[0]).apply { uris.drop(1).forEach { addItem(ClipData.Item(it)) } }
    intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    context.startActivity(Intent.createChooser(intent, "导出"))
}

fun viewFile(context: Context, file: File, mime: String) {
    val uri = FileProvider.getUriForFile(context, context.packageName + ".files", file)
    val intent = Intent(Intent.ACTION_VIEW).apply { setDataAndType(uri, mime); addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION) }
    runCatching { context.startActivity(intent) }.onFailure { shareFiles(context, listOf(file), mime) }
}

@Composable
fun ErrorDialog(message: String?, onDismiss: () -> Unit) {
    if (message == null) return
    AlertDialog(onDismissRequest = onDismiss, title = { Text("操作未完成") }, text = { Text(message) },
        confirmButton = { TextButton(onClick = onDismiss) { Text("好") } })
}

@Composable
fun BusyOverlay(message: String?) {
    if (message == null) return
    Box(Modifier.fillMaxSize().background(Color(0x88000000)), contentAlignment = Alignment.Center) {
        androidx.compose.foundation.layout.Column(horizontalAlignment = Alignment.CenterHorizontally) {
            CircularProgressIndicator(color = Color.White)
            Text(message, color = Color.White, style = MaterialTheme.typography.bodyLarge)
        }
    }
}
