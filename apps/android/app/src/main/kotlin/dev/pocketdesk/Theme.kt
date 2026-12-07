package dev.pocketdesk

import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontVariation
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.sp

/** Lumen tokens from DESIGN.md. */
object C {
    val ink = Color(0xFF000000); val graphite = Color(0xFF0F1013); val raise = Color(0xFF1A1B20)
    val fg = Color(0xFFECE7DE); val fg2 = Color(0xFF8E8A82); val fg3 = Color(0xFF55524D)
    val amber = Color(0xFFFFB13B); val sage = Color(0xFF86B89D)
    val line = Color(0x12FFFFFF)
}

@OptIn(androidx.compose.ui.text.ExperimentalTextApi::class)
private fun mono(w: FontWeight) = Font(R.font.jetbrains_mono, w, variationSettings = FontVariation.Settings(FontVariation.weight(w.weight)))

val Mono = FontFamily(mono(FontWeight.Thin), mono(FontWeight.ExtraLight), mono(FontWeight.Normal), mono(FontWeight.Medium), mono(FontWeight.SemiBold))

fun t(size: Float, w: FontWeight = FontWeight.Normal, color: Color = C.fg): TextStyle =
    TextStyle(fontFamily = Mono, fontSize = size.sp, fontWeight = w, color = color)

fun t(size: TextUnit, w: FontWeight = FontWeight.Normal, color: Color = C.fg): TextStyle =
    TextStyle(fontFamily = Mono, fontSize = size, fontWeight = w, color = color)

private val scheme = darkColorScheme(
    primary = C.amber, onPrimary = C.ink, primaryContainer = C.amber, onPrimaryContainer = C.ink,
    secondary = C.sage, onSecondary = C.ink, secondaryContainer = C.raise, onSecondaryContainer = C.fg,
    background = C.graphite, onBackground = C.fg, surface = C.graphite, onSurface = C.fg, surfaceVariant = C.raise, onSurfaceVariant = C.fg2,
    surfaceContainer = C.raise, surfaceContainerHigh = C.raise, surfaceContainerHighest = C.raise,
    outline = C.fg3, outlineVariant = C.line, error = Color(0xFFFF6B6B), onError = C.ink,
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

/** Material 3 carrying the Lumen tokens, so stock Material components pick them up (DESIGN.md). */
@Composable
fun PocketTheme(content: @Composable () -> Unit) = MaterialTheme(colorScheme = scheme, typography = typography, content = content)

/** Material 3 motion: emphasized-decelerate for entering, emphasized-accelerate for leaving. */
object Motion {
    val enter = CubicBezierEasing(0.05f, 0.7f, 0.1f, 1f)
    val exit = CubicBezierEasing(0.3f, 0f, 0.8f, 0.15f)
    const val SHORT = 200
    const val MEDIUM = 300
}
