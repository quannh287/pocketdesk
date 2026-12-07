package dev.pocketdesk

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
