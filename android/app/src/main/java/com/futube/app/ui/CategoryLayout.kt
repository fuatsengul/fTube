package com.futube.app.ui

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.focusGroup
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.onFocusChanged
import kotlinx.coroutines.android.awaitFrame
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.focusRestorer
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.focus.FocusDirection
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.tv.material3.Text
import kotlinx.coroutines.delay

/** Vertical safe area. Navigation occupies the left edge only. */
const val TOP_CHROME = 44
/** tvOS horizontal safe-area inset. */
const val SAFE_X = 80

/** One entry of an in-view category menu. */
data class CategoryItem(val id: String, val title: String, val symbol: String)

/** A group of menu entries, optionally under a heading ("Because You Watched"). */
data class CategorySection(
    val title: String?,
    val items: List<CategoryItem>,
    val id: String = title ?: items.firstOrNull()?.let { "item:${it.id}" } ?: "__empty",
)

/** Filters own vertical navigation. OK and Right enter the matching pane, Back returns here. */
@Composable
fun CategoryLayout(
    sections: List<CategorySection>,
    selection: String,
    onSelect: (String) -> Unit,
    heading: String,
    modifier: Modifier = Modifier,
    footer: (@Composable () -> Unit)? = null,
    content: @Composable (String) -> Unit,
) {
    val requesters = remember { mutableMapOf<String, FocusRequester>() }
    fun requester(id: String) = requesters.getOrPut(id) { FocusRequester() }
    var focusedId by remember { mutableStateOf<String?>(null) }
    val pane = remember { FocusRequester() }
    var inPane by remember { mutableStateOf(false) }
    var entering by remember { mutableStateOf<String?>(null) }
    val currentSelection by rememberUpdatedState(selection)
    val select by rememberUpdatedState(onSelect)
    // Coming in from the sidebar lands on the selected row.
    val models = LocalScreenModels.current
    SideEffect { models.preferredFocus = requester(selection) }
    DisposableEffect(Unit) { onDispose { if (models.preferredFocus in requesters.values) models.preferredFocus = null } }

    fun enter(id: String) {
        if (id != currentSelection) select(id)
        entering = id
    }

    BackHandler(enabled = inPane) { requester(selection).requestFocus() }
    LaunchedEffect(focusedId) {
        val id = focusedId ?: return@LaunchedEffect
        if (id != currentSelection) {
            delay(150)
            if (id == focusedId && id != currentSelection) select(id)
        }
    }
    // Compose the new pane before moving focus. A press on an empty pane stays on its filter.
    LaunchedEffect(entering, selection, focusedId) {
        val id = entering ?: return@LaunchedEffect
        if (id == focusedId && id == selection) {
            awaitFrame()
            if (id == focusedId && id == currentSelection) pane.requestFocus()
        }
        entering = null
    }

    Row(modifier.fillMaxSize()) {
        Column(
            Modifier
                .width(418.pt)
                .fillMaxHeight()
                .focusProperties {
                    onExit = {
                        if (requestedFocusDirection == FocusDirection.Up || requestedFocusDirection == FocusDirection.Down)
                            cancelFocusChange()
                    }
                }
                .focusRestorer(requester(selection))
                .onPreviewKeyEvent { e ->
                    val id = focusedId ?: return@onPreviewKeyEvent false
                    if (e.key != Key.DirectionRight) return@onPreviewKeyEvent false
                    if (e.type == KeyEventType.KeyDown && e.nativeKeyEvent.repeatCount == 0) enter(id)
                    true
                }
                .verticalScroll(rememberScrollState())
                .padding(start = 32.pt, top = (TOP_CHROME + 20).pt, bottom = 40.pt),
            verticalArrangement = Arrangement.spacedBy(6.pt),
        ) {
            SectionLabel(heading, Modifier.padding(start = 14.pt, bottom = 18.pt))
            for (section in sections) {
                key(section.id) {
                    if (section.title != null) {
                        Text(
                            section.title,
                            fontSize = 20.ptSp,
                            fontWeight = FontWeight.Bold,
                            color = FColors.highlight,
                            modifier = Modifier.padding(start = 18.pt, top = 18.pt, bottom = 4.pt),
                        )
                    }
                    for (item in section.items) {
                        key(item.id) {
                            CategoryRow(
                                item = item,
                                isSelected = item.id == selection,
                                isMenuFocused = focusedId != null,
                                onFocus = { f ->
                                    if (f) focusedId = item.id else if (focusedId == item.id) focusedId = null
                                },
                                modifier = Modifier.focusRequester(requester(item.id)),
                            ) { enter(item.id) }
                        }
                    }
                }
            }
            footer?.invoke()
        }
        key(selection) {
            Box(Modifier.weight(1f).fillMaxHeight()
                .focusRequester(pane)
                .onFocusChanged { inPane = it.hasFocus }
                .focusRestorer()
                .focusGroup()) {
                content(selection)
            }
        }
    }
}

@Composable
private fun CategoryRow(
    item: CategoryItem,
    isSelected: Boolean,
    isMenuFocused: Boolean,
    onFocus: (Boolean) -> Unit,
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
) {
    FocusBox(onClick = onClick, modifier = modifier.fillMaxWidth(), onFocus = onFocus) { focused ->
        val background by animateColorAsState(
            when {
                focused -> Color.White
                isSelected -> FColors.selected
                else -> Color.Transparent
            },
            tween(150), label = "rowBg",
        )
        val foreground = when {
            focused -> Color.Black
            isSelected -> Color.White
            else -> if (isMenuFocused) Color.White.copy(.82f) else FColors.secondary
        }
        Row(
            Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(14.pt))
                .background(background)
                .padding(horizontal = 14.pt, vertical = 11.pt),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.pt),
        ) {
            Box(
                Modifier
                    .size(36.pt)
                    .clip(CircleShape)
                    .background(if (focused) Color.Black.copy(alpha = 0.08f) else Color.White.copy(alpha = 0.12f)),
                contentAlignment = Alignment.Center,
            ) { Symbol(item.symbol, 23.pt, if (isSelected && !focused) FColors.highlight else foreground) }
            Text(
                item.title,
                fontSize = 25.ptSp,
                fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Normal,
                color = foreground,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}
