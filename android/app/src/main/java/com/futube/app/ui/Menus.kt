package com.futube.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.tv.material3.Text
import kotlinx.coroutines.android.awaitFrame

/** The frosted platter tvOS draws behind menus and alerts. */
val GlassColor = FColors.glass

/** Shows the long-press menu the coordinator holds, if any (tvOS `.contextMenu`). */
@Composable
fun ContextMenuHost(coordinator: PlaybackCoordinator) {
    val actions = coordinator.menu ?: return
    ActionMenu(actions = actions, onDismiss = { coordinator.menu = null })
}

/** A list of actions on a glass platter, centred over a dimmed screen. */
@Composable
fun ActionMenu(actions: List<MenuAction>, onDismiss: () -> Unit, title: String? = null, initial: Int = 0, dismissOnSelect: Boolean = true) {
    FullScreenLayer(onDismiss = onDismiss, dim = 0.45f) {
        Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            Column(
                Modifier
                    .width(640.pt)
                    .heightIn(max = 900.pt)
                    .clip(RoundedCornerShape(28.pt))
                    .background(GlassColor)
                    .border(1.pt, Color.White.copy(alpha = 0.10f), RoundedCornerShape(28.pt))
                    .verticalScroll(rememberScrollState())
                    .padding(14.pt),
                verticalArrangement = Arrangement.spacedBy(4.pt),
            ) {
                if (title != null) {
                    Text(
                        title, fontSize = TvFont.caption.ptSp, fontWeight = FontWeight.SemiBold,
                        color = FColors.highlight, maxLines = 2, overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.padding(horizontal = 18.pt, vertical = 10.pt),
                    )
                }
                val first = remember { FocusRequester() }
                actions.forEachIndexed { i, action ->
                    MenuRow(
                        title = action.title,
                        symbol = action.symbol,
                        destructive = action.destructive,
                        modifier = if (i == initial) Modifier.focusRequester(first) else Modifier,
                    ) {
                        if (dismissOnSelect) onDismiss()
                        action.perform()
                    }
                }
                LaunchedEffect(Unit) { awaitFrame(); runCatching { first.requestFocus() } }
            }
        }
    }
}

/** One row of a menu: symbol and title, white when focused, red when destructive. */
@Composable
fun MenuRow(
    title: String,
    symbol: String?,
    modifier: Modifier = Modifier,
    destructive: Boolean = false,
    checked: Boolean = false,
    detail: String? = null,
    fontSize: Int = TvFont.body,
    onClick: () -> Unit,
) {
    FocusBox(onClick = onClick, modifier = modifier.fillMaxWidth(), focusedScale = 1.02f) { focused ->
        val tint = when {
            destructive -> if (focused) Color(0xFFD70015) else FColors.systemRed
            focused -> Color.Black
            else -> Color.White
        }
        Row(
            Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(16.pt))
                .background(if (focused) Color.White else Color.Transparent)
                .padding(horizontal = 22.pt, vertical = 16.pt),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(18.pt),
        ) {
            if (checked) Symbol("checkmark", (fontSize * 0.95).pt, tint)
            else if (symbol != null) Symbol(symbol, (fontSize * 1.05).pt, tint)
            Column(Modifier.weight(1f)) {
                Text(title, fontSize = fontSize.ptSp, fontWeight = FontWeight.Medium, color = tint, maxLines = 2, overflow = TextOverflow.Ellipsis)
                if (detail != null) {
                    Text(
                        detail, fontSize = TvFont.footnote.ptSp, maxLines = 2, overflow = TextOverflow.Ellipsis,
                        color = if (focused) Color.Black.copy(alpha = 0.55f) else Color.White.copy(alpha = 0.55f),
                    )
                }
            }
        }
    }
}

/** A button of a confirmation dialog. */
data class DialogButton(val title: String, val destructive: Boolean = false, val action: () -> Unit = {})

/** The tvOS alert / confirmation dialog: title, message and stacked buttons, Cancel last. */
@Composable
fun ConfirmDialog(
    title: String,
    message: String? = null,
    buttons: List<DialogButton>,
    onDismiss: () -> Unit,
) {
    FullScreenLayer(onDismiss = onDismiss, dim = 0.6f) {
        Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            Column(
                Modifier.widthIn(max = 880.pt).clip(RoundedCornerShape(28.pt))
                    .background(FColors.glass).border(1.pt, Color.White.copy(.12f), RoundedCornerShape(28.pt))
                    .verticalScroll(rememberScrollState()).padding(44.pt),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(18.pt),
            ) {
                Text(title, fontSize = TvFont.headline.ptSp, fontWeight = FontWeight.SemiBold, color = Color.White, textAlign = TextAlign.Center)
                if (message != null) {
                    Text(message, fontSize = TvFont.body.ptSp, color = FColors.secondary, textAlign = TextAlign.Center)
                }
                VSpace(12)
                val first = remember { FocusRequester() }
                val all = buttons + DialogButton("Cancel")
                val initial = if (buttons.firstOrNull()?.destructive == true) all.lastIndex else 0
                all.forEachIndexed { i, b ->
                    DialogButtonView(b, if (i == initial) Modifier.focusRequester(first) else Modifier) {
                        onDismiss()
                        b.action()
                    }
                }
                LaunchedEffect(Unit) { awaitFrame(); runCatching { first.requestFocus() } }
            }
        }
    }
}

@Composable
private fun DialogButtonView(button: DialogButton, modifier: Modifier, onClick: () -> Unit) {
    FocusBox(onClick = onClick, modifier = modifier.width(560.pt), focusedScale = 1.06f) { focused ->
        Box(
            Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(14.pt))
                .background(if (focused) Color.White else FColors.panel)
                .padding(vertical = 18.pt),
            contentAlignment = Alignment.Center,
        ) {
            Text(
                button.title,
                fontSize = TvFont.body.ptSp,
                fontWeight = FontWeight.Medium,
                color = when {
                    button.destructive -> FColors.systemRed
                    focused -> Color.Black
                    else -> Color.White
                },
            )
        }
    }
}
