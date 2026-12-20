package com.futube.app.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.runtime.Composable
import androidx.compose.runtime.SideEffect
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.DialogWindowProvider
import androidx.tv.material3.Text

@Composable
internal fun SectionLabel(label: String, modifier: Modifier = Modifier) {
    Text(label.uppercase(), fontSize = 21.ptSp, lineHeight = 27.ptSp, fontWeight = FontWeight.Bold,
        letterSpacing = 2.5.ptSp, color = FColors.highlight, maxLines = 1,
        overflow = TextOverflow.Ellipsis, modifier = modifier)
}

@Composable
fun FTubeLogo(height: Int = 44) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy((height * 0.34).pt)) {
        Box(
            Modifier
                .size((height * 1.42).pt, height.pt)
                .clip(RoundedCornerShape((height * 0.3).pt))
                .background(FColors.highlight)
                .border(1.pt, Color.White.copy(alpha = 0.18f), RoundedCornerShape((height * 0.3).pt)),
            contentAlignment = Alignment.Center,
        ) { Symbol("play.fill", (height * 0.62).pt, FColors.canvas) }
        Text("fTube", fontSize = (height * 0.95).ptSp, fontWeight = FontWeight.Black, color = Color.White)
    }
}

/** The tvOS activity indicator. */
@Composable
fun Spinner(size: Int = 60, modifier: Modifier = Modifier) {
    CircularProgressIndicator(
        modifier = modifier.size(size.pt),
        color = FColors.highlight,
        trackColor = Color.White.copy(alpha = 0.15f),
        strokeWidth = (size / 12f).pt,
    )
}

/** Standard placeholder for loading / empty / error states. */
@Composable
fun StatusView(
    symbol: String, title: String, message: String? = null, isLoading: Boolean = false,
    modifier: Modifier = Modifier, openMenu: (() -> Unit)? = null,
) {
    Box(modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(20.pt)) {
            if (isLoading) Spinner(70) else Box(
                Modifier.size(102.pt).clip(CircleShape).background(FColors.panel), contentAlignment = Alignment.Center,
            ) { Symbol(symbol, 54.pt, FColors.highlight) }
            Text(title, fontSize = 46.ptSp, fontWeight = FontWeight.Bold, color = Color.White, textAlign = TextAlign.Center)
            if (message != null) {
                Text(
                    message, fontSize = TvFont.body.ptSp, color = FColors.secondary, textAlign = TextAlign.Center,
                    modifier = Modifier.widthIn(max = 700.pt),
                )
            }
            if (openMenu != null) CardButton("Open menu", openMenu, symbol = "chevron.left")
        }
    }
}

/**
 * Fixed title bar for a tab, rendered above the scrolling content, with a trailing action.
 * [top] is the band kept clear above it: the sidebar pill in a tab, the safe area in a layer.
 */
@Composable
fun ScreenHeader(title: String, top: Int = TOP_CHROME, trailing: @Composable RowScope.() -> Unit = {}) {
    Row(
        Modifier.fillMaxWidth().padding(start = (SAFE_X + 60).pt, end = (SAFE_X + 60).pt, top = (top + 30).pt, bottom = 20.pt),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(title, fontSize = 52.ptSp, fontWeight = FontWeight.Bold, color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
        Spacer(Modifier.width(40.pt))
        Row(horizontalArrangement = Arrangement.spacedBy(16.pt), verticalAlignment = Alignment.CenterVertically, content = trailing)
    }
}

/**
 * The tvOS `.card` button: a soft platter that turns white and lifts when focused.
 * [symbol] and [label] are both optional, as on tvOS (`Label` or an icon-only button).
 */
@Composable
fun CardButton(
    label: String?,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    symbol: String? = null,
    destructive: Boolean = false,
    enabled: Boolean = true,
    fontSize: Int = 29,
    horizontalPadding: Int = 30,
    verticalPadding: Int = 14,
    onLongClick: (() -> Unit)? = null,
    onFocus: ((Boolean) -> Unit)? = null,
) {
    FocusBox(onClick = { if (enabled) onClick() }, modifier = modifier, focusedScale = 1.06f, onLongClick = onLongClick, onFocus = onFocus) { focused ->
        val tint = when {
            !enabled -> Color.White.copy(alpha = 0.35f)
            focused -> if (destructive) Color(0xFFD70015) else Color.Black
            destructive -> FColors.systemRed
            else -> Color.White
        }
        Row(
            Modifier
                .clip(RoundedCornerShape(16.pt))
                .background(if (focused && enabled) Color.White else FColors.panel)
                .padding(horizontal = horizontalPadding.pt, vertical = verticalPadding.pt),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(14.pt),
        ) {
            if (symbol != null) Symbol(symbol, (fontSize * 1.05).toInt().pt, tint)
            if (label != null) Text(label, fontSize = fontSize.ptSp, fontWeight = FontWeight.Medium, color = tint, maxLines = 1)
        }
    }
}

/** A small capsule badge, used on avatars and channel tiles ("KIDS", "Following"). */
@Composable
fun CapsuleBadge(modifier: Modifier = Modifier, content: @Composable RowScope.() -> Unit) {
    Row(
        modifier
            .clip(CircleShape)
            .background(Color.Black.copy(alpha = 0.85f))
            .border(BorderStroke(1.pt, Color.White.copy(alpha = 0.25f)), CircleShape)
            .padding(horizontal = 14.pt, vertical = 7.pt),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.pt),
        content = content,
    )
}

/**
 * A full-screen layer over everything else — the Android stand-in for tvOS `fullScreenCover` and
 * `sheet`. A separate window, so the screen underneath keeps its state and its focus, and gets
 * them back when this closes.
 */
@Composable
fun FullScreenLayer(onDismiss: () -> Unit, dim: Float = 0f, content: @Composable () -> Unit) {
    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false),
    ) {
        val window = (LocalView.current.parent as? DialogWindowProvider)?.window
        SideEffect {
            window?.setDimAmount(dim)
            window?.setWindowAnimations(0)
            window?.setLayout(android.view.ViewGroup.LayoutParams.MATCH_PARENT, android.view.ViewGroup.LayoutParams.MATCH_PARENT)
        }
        ProvidePointScale { Box(Modifier.fillMaxSize()) { content() } }
    }
}

/** Gap helper. */
@Composable
fun VSpace(h: Int) = Spacer(Modifier.height(h.pt))

@Composable
fun HSpace(w: Int) = Spacer(Modifier.width(w.pt))

