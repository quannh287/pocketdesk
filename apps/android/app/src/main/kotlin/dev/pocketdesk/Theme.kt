package dev.pocketdesk

import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import android.app.Activity
import android.content.Context
import android.content.SharedPreferences
import androidx.compose.runtime.Composable
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalView
import androidx.core.view.WindowInsetsControllerCompat
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontVariation
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.sp

/** Color presets from DESIGN.md: ink, graphite, raise, fg, fg2, fg3, accent, positive, onAccent. */
enum class Theme(val light: Boolean, vararg val tokens: Long) {
    Lumen(false, 0xFF000000, 0xFF0F1013, 0xFF1A1B20, 0xFFECE7DE, 0xFF8E8A82, 0xFF55524D, 0xFFFFB13B, 0xFF86B89D, 0xFF000000),
    Midnight(false, 0xFF000000, 0xFF0B0F1A, 0xFF151B2B, 0xFFE6EAF5, 0xFF8A93AD, 0xFF525A73, 0xFF7AA2FF, 0xFF6FD3C0, 0xFF000000),
    Moss(false, 0xFF000000, 0xFF0C110E, 0xFF151C17, 0xFFE4EBE0, 0xFF86918A, 0xFF4F5A53, 0xFFB8E65A, 0xFF5FD6A0, 0xFF000000),
    Everforest(false, 0xFF1E2326, 0xFF272E33, 0xFF2E383C, 0xFFD3C6AA, 0xFF9DA9A0, 0xFF7A8478, 0xFFA7C080, 0xFF83C092, 0xFF1E2326),
    Kanagawa(false, 0xFF0D0C0C, 0xFF12120F, 0xFF1D1C19, 0xFFC5C9C5, 0xFF8A9A7B, 0xFF625E5A, 0xFF87A987, 0xFF8EA4A2, 0xFF0D0C0C),
    Moonlit(false, 0xFF0B140E, 0xFF122117, 0xFF1C2B1E, 0xFFEAF5EE, 0xFF8BAF8E, 0xFF4A7C59, 0xFFA1E3C2, 0xFF92C992, 0xFF122117),
    Paper(true, 0xFFF6F2E9, 0xFFFBF9F4, 0xFFEFEAE0, 0xFF1C1B18, 0xFF6B665D, 0xFFA39E94, 0xFFC26A00, 0xFF3F7D5E, 0xFFFFFFFF),
}

/** Reading a token inside a composable subscribes it to `theme`, so switching recomposes. */
object C {
    private var prefs: SharedPreferences? = null
    var theme by mutableStateOf(Theme.Lumen)
        private set

    fun load(ctx: Context) {
        prefs = ctx.getSharedPreferences("pocketdesk", 0)
        theme = Theme.entries.find { it.name == prefs?.getString("theme", null) } ?: Theme.Lumen
    }

    fun pick(t: Theme) { theme = t; prefs?.edit()?.putString("theme", t.name)?.apply() }

    private fun c(i: Int) = Color(theme.tokens[i])
    val ink get() = c(0); val graphite get() = c(1); val raise get() = c(2)
    val fg get() = c(3); val fg2 get() = c(4); val fg3 get() = c(5)
    val accent get() = c(6); val positive get() = c(7); val onAccent get() = c(8)
    val line get() = fg.copy(alpha = 0.07f)
}

@OptIn(androidx.compose.ui.text.ExperimentalTextApi::class)
private fun mono(w: FontWeight) = Font(R.font.jetbrains_mono, w, variationSettings = FontVariation.Settings(FontVariation.weight(w.weight)))

val Mono = FontFamily(mono(FontWeight.Thin), mono(FontWeight.ExtraLight), mono(FontWeight.Normal), mono(FontWeight.Medium), mono(FontWeight.SemiBold))

fun t(size: Float, w: FontWeight = FontWeight.Normal, color: Color = C.fg): TextStyle =
    TextStyle(fontFamily = Mono, fontSize = size.sp, fontWeight = w, color = color)

fun t(size: TextUnit, w: FontWeight = FontWeight.Normal, color: Color = C.fg): TextStyle =
    TextStyle(fontFamily = Mono, fontSize = size, fontWeight = w, color = color)

private fun scheme() = darkColorScheme(
    primary = C.accent, onPrimary = C.onAccent, primaryContainer = C.accent, onPrimaryContainer = C.onAccent,
    secondary = C.positive, onSecondary = C.onAccent, secondaryContainer = C.raise, onSecondaryContainer = C.fg,
    background = C.graphite, onBackground = C.fg, surface = C.graphite, onSurface = C.fg, surfaceVariant = C.raise, onSurfaceVariant = C.fg2,
    surfaceContainer = C.raise, surfaceContainerHigh = C.raise, surfaceContainerHighest = C.raise,
    outline = C.fg3, outlineVariant = C.line, error = Color(0xFFFF6B6B), onError = C.onAccent,
)

private val typography = Typography().let {
    fun TextStyle.m() = copy(fontFamily = Mono)
    Typography(
        displayLarge = it.displayLarge.m(), displayMedium = it.displayMedium.m(), displaySmall = it.displaySmall.m(),
        headlineLarge = it.headlineLarge.m(), headlineMedium = it.headlineMedium.m(), headlineSmall = it.headlineSmall.m(),
        titleLarge = it.titleLarge.m(), titleMedium = it.titleMedium.m(), titleSmall = it.titleSmall.m(),
        bodyLarge = it.bodyLarge.m(), bodyMedium = it.bodyMedium.m(), bodySmall = it.bodySmall.m(),
        labelLarge = it.labelLarge.m(), labelMedium = it.labelMedium.m(), labelSmall = it.labelSmall.m(),
    )
}

/** Material 3 carrying the current theme's tokens, so stock Material components pick them up (DESIGN.md). */
@Composable
fun PocketTheme(content: @Composable () -> Unit) {
    val view = LocalView.current
    val light = C.theme.light
    // Paper is light: system bar icons must turn dark or they vanish on the light background.
    SideEffect { (view.context as? Activity)?.window?.let { WindowInsetsControllerCompat(it, view).run { isAppearanceLightStatusBars = light; isAppearanceLightNavigationBars = light } } }
    MaterialTheme(colorScheme = scheme(), typography = typography, content = content)
}

/** Material 3 motion: emphasized-decelerate for entering, emphasized-accelerate for leaving. */
object Motion {
    val enter = CubicBezierEasing(0.05f, 0.7f, 0.1f, 1f)
    val exit = CubicBezierEasing(0.3f, 0f, 0.8f, 0.15f)
    const val SHORT = 200
    const val MEDIUM = 300
}
