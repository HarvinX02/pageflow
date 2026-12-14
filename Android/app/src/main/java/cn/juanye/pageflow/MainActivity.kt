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
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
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
    data object Settings : Screen()
    data class Library(val focusSearch: Boolean = false) : Screen()
    data object FileScan : Screen()
    data object FilePages : Screen()
    data object FileTasks : Screen()
    data class FileImage(val path: String, val title: String) : Screen()
    data class FileExport(val pdfPath: String, val exportPath: String, val mime: String, val name: String) : Screen()
    data object Scan : Screen()
    data object Documents : Screen()
    data object Pages : Screen()
    data class PageDetail(val pageID: String) : Screen()
    data class Crop(val pageID: String) : Screen()
    data object RecycleBin : Screen()
    data object CloudSettings : Screen()
}

class Navigator(private val stack: MutableList<Screen>) {
    var filePosition by mutableIntStateOf(0)
    fun openCamera(file: Boolean) {
        val camera = if (file) Screen.FileScan else Screen.Scan
        if (stack.getOrNull(stack.lastIndex - 1) == camera) pop() else push(camera)
    }
    fun openPages(file: Boolean) {
        val pages = if (file) Screen.FilePages else Screen.Pages
        if (stack.getOrNull(stack.lastIndex - 1) == pages) pop() else push(pages)
    }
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
            val prefs = getSharedPreferences("pageflow.ui", MODE_PRIVATE)
            var appearance by remember { mutableIntStateOf(prefs.getInt("appearance", 0)) }
            val dark = when (appearance) { 1 -> false; 2 -> true; else -> isSystemInDarkTheme() }
            MaterialTheme(colorScheme = if (dark) darkColorScheme(primary = Color(0xFF70D6B4), onPrimary = Color(0xFF103D32),
                surface = Color(0xFF141B18), background = Color(0xFF141B18)) else lightColorScheme(primary = Color(0xFF106650),
                surface = Color.White, background = Color.White, primaryContainer = Color(0xFFE4F2EB), onPrimaryContainer = Color(0xFF123F33))) {
                AppRoot(app, appearance) { appearance = it; prefs.edit().putInt("appearance", it).apply() }
            }
        }
    }
}

@Composable
fun AppRoot(app: PageFlowApp, appearance: Int, onAppearance: (Int) -> Unit) {
    val stack = remember { mutableStateListOf<Screen>(Screen.Home) }
    val nav = remember { Navigator(stack) }
    BackHandler(enabled = stack.size > 1) { nav.pop() }
    when (val screen = stack.last()) {
        Screen.Home -> DocumentsScreen(app.library, nav, home = true, unified = true)
        is Screen.Library -> DocumentsScreen(app.library, nav, unified = true, focusSearch = screen.focusSearch)
        Screen.Settings -> cn.juanye.pageflow.ui.SettingsScreen(app.library, nav, appearance, onAppearance)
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
