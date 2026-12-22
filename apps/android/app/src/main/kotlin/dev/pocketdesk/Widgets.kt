package dev.pocketdesk

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.animation.togetherWith
import androidx.compose.runtime.getValue
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.ui.res.painterResource
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/** Stable id for agents and UI tests (exposed as resource-id), plus an optional spoken label and state. */
fun Modifier.tid(id: String, label: String? = null, state: String? = null): Modifier =
    testTag(id).then(
        if (label == null && state == null) Modifier
        else Modifier.semantics { label?.let { contentDescription = it }; state?.let { stateDescription = it } },
    )

/** Thin scroll thumb for long lists; drawn, not composed, so scrolling stays off the recomposition path. */
@Composable
fun Modifier.scrollbar(state: LazyListState, width: Dp = 3.dp): Modifier {
    val alpha by animateFloatAsState(if (state.isScrollInProgress) 1f else 0f, tween(Motion.MEDIUM), label = "scrollbar")
    return drawWithContent {
        drawContent()
        val info = state.layoutInfo
        val total = info.totalItemsCount
        val seen = info.visibleItemsInfo.size
        if (alpha == 0f || total == 0 || seen >= total) return@drawWithContent
        val w = width.toPx()
        val thumb = (size.height * seen / total).coerceAtLeast(w * 10)
        val first = state.firstVisibleItemIndex + (state.firstVisibleItemScrollOffset / (info.visibleItemsInfo.firstOrNull()?.size ?: 1).toFloat())
        val top = (size.height - thumb) * (first / (total - seen).toFloat()).coerceIn(0f, 1f)
        drawRoundRect(C.fg3, Offset(size.width - w, top), Size(w, thumb), CornerRadius(w / 2), alpha = alpha)
    }
}

/** One spelling of the link state for every screen; `Link.name` must never reach the UI. */
@Composable
fun linkText(link: Link): String = stringResource(when (link) {
    Link.Connected -> R.string.link_connected
    Link.Lost -> R.string.link_lost
    Link.Unpaired -> R.string.link_unpaired
    Link.UpdateRequired -> R.string.link_update_required
    Link.Waiting -> R.string.link_waiting
})

enum class CheckValue { Off, On, Mixed }

@Composable
fun Check(value: CheckValue, size: Dp = 18.dp) {
    val filled = value != CheckValue.Off
    val fill by animateColorAsState(if (filled) C.fg else Color.Transparent, tween(Motion.SHORT), label = "checkFill")
    val edge by animateColorAsState(if (filled) C.fg else C.fg3, tween(Motion.SHORT), label = "checkEdge")
    Box(Modifier.size(size).clip(CircleShape).background(fill).border(1.5.dp, edge, CircleShape), contentAlignment = Alignment.Center) {
        AnimatedContent(
            value,
            transitionSpec = {
                (scaleIn(spring(Spring.DampingRatioMediumBouncy, Spring.StiffnessMedium), 0.4f) + fadeIn(tween(90)))
                    .togetherWith(scaleOut(tween(90), 0.4f) + fadeOut(tween(90)))
            },
            label = "checkMark",
        ) { v -> if (v != CheckValue.Off) Icon(painterResource(if (v == CheckValue.On) R.drawable.ic_check else R.drawable.ic_remove), null, Modifier.size(size * 0.75f), tint = C.ink) }
    }
}

@Composable
fun Pill(text: String, id: String, modifier: Modifier = Modifier, fill: Color = C.raise, color: Color = C.fg, size: TextUnit = 13f.sp, label: String = text, icon: Int? = null, onClick: () -> Unit) {
    FilledTonalButton(
        onClick, modifier.tid(id, label),
        colors = ButtonDefaults.filledTonalButtonColors(containerColor = fill, contentColor = color),
        contentPadding = PaddingValues(horizontal = 18.dp, vertical = 10.dp),
    ) {
        icon?.let { Icon(painterResource(it), null, Modifier.padding(end = 6.dp).size(16.dp)) }
        Text(text, style = t(size, FontWeight.Medium, color))
    }
}

@Composable
fun Badge(text: String) {
    Text(text, style = t(9.5f, FontWeight.Medium, C.fg2),
        modifier = Modifier.border(1.dp, C.fg3, RoundedCornerShape(4.dp)).padding(horizontal = 5.dp, vertical = 1.dp))
}
