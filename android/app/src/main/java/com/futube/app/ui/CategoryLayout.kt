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
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.focusRestorer
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.tv.material3.Text
import kotlinx.coroutines.delay

/** Top band every tab keeps clear for the sidebar pill: tvOS's 60 pt safe area plus the tab bar. */
const val TOP_CHROME = 120
/** tvOS horizontal safe-area inset. */
const val SAFE_X = 80

/** One entry of an in-view category menu. */
data class CategoryItem(val id: String, val title: String, val symbol: String)

/** A group of menu entries, optionally under a heading ("Because You Watched"). */
data class CategorySection(val title: String?, val items: List<CategoryItem>) {
    val id: String get() = title ?: items.firstOrNull()?.let { "item:${it.id}" } ?: "__empty"
}

/**
 * The Apple TV Library pattern (tvOS `CategoryLayout`): a slim menu down the left of the view
 * itself, with the selected category's content filling the rest. Browsing the menu follows
 * focus, but only once focus has rested for 220 ms — so scrolling past eight rows doesn't fire
 * eight category loads. Entering the menu from the content lands back on the selected row.
 */
@Composable
fun CategoryLayout(
    sections: List<CategorySection>,
    selection: String,
    onSelect: (String) -> Unit,
    modifier: Modifier = Modifier,
    content: @Composable (String) -> Unit,
) {
    val requesters = remember { mutableMapOf<String, FocusRequester>() }
    fun requester(id: String) = requesters.getOrPut(id) { FocusRequester() }
    var focusedId by remember { mutableStateOf<String?>(null) }
    val currentSelection by rememberUpdatedState(selection)
    val select by rememberUpdatedState(onSelect)
    // Coming in from the sidebar lands on the selected row.
    val models = LocalScreenModels.current
    SideEffect { models.preferredFocus = requester(selection) }
    DisposableEffect(Unit) { onDispose { if (models.preferredFocus in requesters.values) models.preferredFocus = null } }

    LaunchedEffect(focusedId) {
        val id = focusedId ?: return@LaunchedEffect
        if (id == currentSelection) return@LaunchedEffect
        delay(220)
        select(id)
    }

    Row(modifier.fillMaxSize()) {
        Column(
            Modifier
                // tvOS: 400 pt including the 86 pt lead-in, inside the 80 pt safe area.
                .width((SAFE_X + 400).pt)
                .fillMaxHeight()
                .focusRestorer(requester(selection))
                .verticalScroll(rememberScrollState())
                .padding(start = (SAFE_X + 86).pt, top = (TOP_CHROME + 40).pt, bottom = 40.pt),
            verticalArrangement = Arrangement.spacedBy(4.pt),
        ) {
            for (section in sections) {
                key(section.id) {
                    if (section.title != null) {
                        Text(
                            section.title,
                            fontSize = 19.ptSp,
                            fontWeight = FontWeight.Medium,
                            color = Color.White.copy(alpha = 0.35f),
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
                            ) { select(item.id) }
                        }
                    }
                }
            }
        }
        Box(Modifier.weight(1f).fillMaxHeight()) {
            key(selection) { content(selection) }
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
                isSelected -> Color.White.copy(alpha = 0.14f)
                else -> Color.Transparent
            },
            tween(150), label = "rowBg",
        )
        val foreground = when {
            focused -> Color.Black
            isSelected -> Color.White
            else -> Color.White.copy(alpha = if (isMenuFocused) 0.75f else 0.5f)
        }
        Row(
            Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(14.pt))
                .background(background)
                .padding(horizontal = 12.pt, vertical = 7.pt),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.pt),
        ) {
            Box(
                Modifier
                    .size(36.pt)
                    .clip(CircleShape)
                    .background(if (focused) Color.Black.copy(alpha = 0.08f) else Color.White.copy(alpha = 0.12f)),
                contentAlignment = Alignment.Center,
            ) { Symbol(item.symbol, 20.pt, foreground) }
            Text(
                item.title,
                fontSize = 22.ptSp,
                fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Normal,
                color = foreground,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}
