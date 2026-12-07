package dev.pocketdesk

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

enum class CheckValue { Off, On, Mixed }

@Composable
fun Check(value: CheckValue, size: Dp = 18.dp) {
    val filled = value != CheckValue.Off
    Box(
        Modifier.size(size).clip(CircleShape).background(if (filled) C.fg else Color.Transparent)
            .border(1.5.dp, if (filled) C.fg else C.fg3, CircleShape),
        contentAlignment = Alignment.Center,
    ) {
        if (filled) Text(if (value == CheckValue.On) "✓" else "–", style = t(size.value * 0.6f, FontWeight.Bold, C.ink))
    }
}

@Composable
fun Pill(text: String, modifier: Modifier = Modifier, fill: Color = C.raise, color: Color = C.fg, onClick: () -> Unit) {
    Box(
        modifier.clip(CircleShape).background(fill).clickable(onClick = onClick).padding(horizontal = 18.dp, vertical = 10.dp),
        contentAlignment = Alignment.Center,
    ) { Text(text, style = t(13f, FontWeight.Medium, color)) }
}

@Composable
fun Badge(text: String) {
    Text(text, style = t(9.5f, FontWeight.Medium, C.fg2),
        modifier = Modifier.border(1.dp, C.fg3, RoundedCornerShape(4.dp)).padding(horizontal = 5.dp, vertical = 1.dp))
}
