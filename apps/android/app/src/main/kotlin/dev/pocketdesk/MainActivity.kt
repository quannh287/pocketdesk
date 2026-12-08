package dev.pocketdesk

import android.content.pm.ActivityInfo
import android.os.Bundle
import android.view.WindowManager
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.togetherWith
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
        if (checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != android.content.pm.PackageManager.PERMISSION_GRANTED) {
            requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 0)
        }
        startForegroundService(android.content.Intent(this, ListenerService::class.java))
        C.load(this)
        setContent { PocketTheme {
            val f by vm.focus.collectAsState()
            val link by vm.link.collectAsState()
            val toast by vm.toast.collectAsState()
            var settings by remember { mutableStateOf(false) }
            val focusing = f.isFocusing

            // Two screens only: Tasks (portrait) and Focus (landscape), driven by the host's `isFocusing`.
            LaunchedEffect(focusing) {
                requestedOrientation = if (focusing) ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE else ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
                val bars = WindowInsetsControllerCompat(window, window.decorView)
                if (focusing) bars.hide(WindowInsetsCompat.Type.systemBars()) else bars.show(WindowInsetsCompat.Type.systemBars())
                // Focus shows over the keyguard without unlocking it; leaving Focus still needs the PIN.
                setShowWhenLocked(focusing)
            }
            LaunchedEffect(focusing && f.isRunning) {
                val lit = focusing && f.isRunning
                if (lit) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                // The screen stays on for a whole pomodoro, so dim it and pin 60 Hz; both are window
                // overrides, so the system brightness and refresh rate come back on their own.
                window.attributes = window.attributes.apply {
                    screenBrightness = if (lit) 0.35f else WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                    preferredRefreshRate = if (lit) 60f else 0f
                }
            }
            LaunchedEffect(toast) { toast?.let { Toast.makeText(this@MainActivity, it, Toast.LENGTH_SHORT).show(); vm.toastShown() } }

            val screen = when {
                focusing -> "focus"; settings -> "settings"; else -> "tasks"
            }
            Box(Modifier.fillMaxSize().background(C.graphite).semantics { testTagsAsResourceId = true }.tid("screen.$screen", state = "link=${link.name}")) {
                // Material "fade through": old screen fades out, new one fades in while scaling up slightly.
                AnimatedContent(
                    screen,
                    transitionSpec = {
                        (fadeIn(tween(210, 90, Motion.enter)) + scaleIn(tween(210, 90, Motion.enter), 0.92f))
                            .togetherWith(fadeOut(tween(90, easing = Motion.exit)))
                    },
                    label = "screen",
                ) { s ->
                    when (s) {
                        "focus" -> FocusScreen(vm)
                        "settings" -> SettingsScreen(vm) { settings = false }
                        else -> TasksScreen(vm) { settings = true }
                    }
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
