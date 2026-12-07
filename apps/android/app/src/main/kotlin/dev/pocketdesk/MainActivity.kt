package dev.pocketdesk

import android.content.pm.ActivityInfo
import android.os.Bundle
import android.view.WindowManager
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat

class MainActivity : ComponentActivity() {
    private val vm: PocketCore get() = (application as PocketApp).core

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        handleInvite(intent)
        setContent { PocketTheme {
            val f by vm.focus.collectAsState()
            val link by vm.link.collectAsState()
            val toast by vm.toast.collectAsState()
            var settings by remember { mutableStateOf(false) }
            val focusing = f.isFocusing && link != Link.Unpaired

            // Two screens only: Tasks (portrait) and Focus (landscape), driven by the host's `isFocusing`.
            LaunchedEffect(focusing) {
                requestedOrientation = if (focusing) ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE else ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
                val bars = WindowInsetsControllerCompat(window, window.decorView)
                if (focusing) bars.hide(WindowInsetsCompat.Type.systemBars()) else bars.show(WindowInsetsCompat.Type.systemBars())
            }
            LaunchedEffect(focusing && f.isRunning) {
                if (focusing && f.isRunning) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            }
            LaunchedEffect(toast) { toast?.let { Toast.makeText(this@MainActivity, it, Toast.LENGTH_SHORT).show(); vm.toastShown() } }

            Box(Modifier.fillMaxSize().background(C.graphite).semantics { testTagsAsResourceId = true }.tid("screen." + when {
                link == Link.Unpaired -> "pair"; focusing -> "focus"; settings -> "settings"; else -> "tasks"
            }, state = "link=${link.name}")) {
                when {
                    link == Link.Unpaired -> SettingsScreen(vm, close = null)
                    focusing -> FocusScreen(vm)
                    settings -> SettingsScreen(vm) { settings = false }
                    else -> TasksScreen(vm) { settings = true }
                }
            }
        } }
    }

    override fun onNewIntent(intent: android.content.Intent) {
        super.onNewIntent(intent)
        handleInvite(intent)
    }

    // Debug builds only: `adb shell am start -n dev.pocketdesk.app/dev.pocketdesk.MainActivity --es invite '<json>'` pairs without typing.
    private fun handleInvite(i: android.content.Intent?) {
        val debuggable = applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE != 0
        if (debuggable) i?.getStringExtra("invite")?.let { vm.pair(it) }
    }
}
