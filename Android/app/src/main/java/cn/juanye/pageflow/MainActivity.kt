package cn.juanye.pageflow

import android.app.Application
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.remember
import androidx.compose.ui.graphics.Color
import cn.juanye.pageflow.data.ScanLibrary
import cn.juanye.pageflow.scan.CameraScanner
import cn.juanye.pageflow.ui.CropEditorScreen
import cn.juanye.pageflow.ui.DocumentsScreen
import cn.juanye.pageflow.ui.PageDetailScreen
import cn.juanye.pageflow.ui.PagesScreen
import cn.juanye.pageflow.ui.RecycleBinScreen
import cn.juanye.pageflow.ui.ScanScreen
import org.opencv.android.OpenCVLoader

class PageFlowApp : Application() {
    val library: ScanLibrary by lazy { ScanLibrary(this) }
    val scanner: CameraScanner by lazy { CameraScanner(this) }

    override fun onCreate() {
        super.onCreate()
        OpenCVLoader.initLocal()
    }
}

sealed class Screen {
    data object Home : Screen()
    data object FileScan : Screen()
    data object FilePages : Screen()
    data object FileTasks : Screen()
    data class FileImage(val path: String, val title: String) : Screen()
    data class FileExport(val pdfPath: String, val exportPath: String, val mime: String) : Screen()
    data object Scan : Screen()
    data object Documents : Screen()
    data object Pages : Screen()
    data class PageDetail(val pageID: String) : Screen()
    data class Crop(val pageID: String) : Screen()
    data object RecycleBin : Screen()
    data object CloudSettings : Screen()
}

class Navigator(private val stack: MutableList<Screen>) {
    val current: Screen get() = stack.last()
    val canPop get() = stack.size > 1
    fun push(screen: Screen) { stack.add(screen) }
    fun pop() { if (stack.size > 1) stack.removeAt(stack.lastIndex) }
    fun replaceTop(screen: Screen) { stack[stack.lastIndex] = screen }
    fun popToRoot() {
        while (stack.size > 1 && stack.last() != Screen.Scan && stack.last() != Screen.FileScan) stack.removeAt(stack.lastIndex)
    }
}

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        val app = application as PageFlowApp
        setContent {
            val dark = isSystemInDarkTheme()
            MaterialTheme(colorScheme = if (dark) darkColorScheme(primary = Color(0xFF34C759)) else lightColorScheme(primary = Color(0xFF1E8E3E))) {
                AppRoot(app)
            }
        }
    }
}

@Composable
fun AppRoot(app: PageFlowApp) {
    val stack = remember { mutableStateListOf<Screen>(Screen.Home) }
    val nav = remember { Navigator(stack) }
    BackHandler(enabled = stack.size > 1) { nav.pop() }
    when (val screen = stack.last()) {
        Screen.Home -> cn.juanye.pageflow.ui.HomeScreen(app.library, nav)
        Screen.FileScan -> ScanScreen(app.library, app.scanner, nav, documentMode = true)
        Screen.FilePages -> cn.juanye.pageflow.ui.FilePagesScreen(app.library, nav)
        Screen.FileTasks -> cn.juanye.pageflow.ui.FileTasksScreen(app.library, nav)
        is Screen.FileImage -> cn.juanye.pageflow.ui.FileImageScreen(screen, nav)
        is Screen.FileExport -> cn.juanye.pageflow.ui.FileExportScreen(screen, nav)
        Screen.Scan -> ScanScreen(app.library, app.scanner, nav)
        Screen.Documents -> DocumentsScreen(app.library, nav)
        Screen.Pages -> PagesScreen(app.library, nav)
        is Screen.PageDetail -> PageDetailScreen(app.library, nav, screen.pageID)
        is Screen.Crop -> CropEditorScreen(app.library, nav, screen.pageID)
        Screen.RecycleBin -> RecycleBinScreen(app.library, nav)
        Screen.CloudSettings -> cn.juanye.pageflow.ui.CloudSettingsScreen(app.library, nav)
    }
}
