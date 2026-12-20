package com.futube.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyGridScope
import androidx.compose.foundation.lazy.grid.LazyGridState
import androidx.compose.runtime.derivedStateOf
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.focusRestorer
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.tv.material3.Text
import coil3.compose.AsyncImage
import com.futube.app.data.Video

/** Remembers which card was focused in each grid, keyed by category (tvOS `GridFocusMemory`). */
class GridFocusMemory {
    private val ids = mutableMapOf<String, String>()
    private val scroll = mutableMapOf<String, Pair<Int, Int>>()
    fun id(key: String) = ids[key]
    fun set(key: String, id: String) { ids[key] = id }
    fun scroll(key: String) = scroll[key] ?: (0 to 0)
    fun setScroll(key: String, index: Int, offset: Int) { scroll[key] = index to offset }
    fun keepOnly(keys: Set<String>) {
        ids.keys.retainAll(keys)
        scroll.keys.retainAll(keys)
    }
}

/** Never send focus to an offscreen item if the library changed while the tab was closed. */
@Composable
internal fun gridFallback(state: LazyGridState, id: String?, requester: FocusRequester): FocusRequester {
    val visible = remember(state, id) {
        derivedStateOf { id != null && state.layoutInfo.visibleItemsInfo.any { it.key == id } }
    }
    return if (visible.value) requester else FocusRequester.Default
}

/** Card sizing for a grid. Defaults match the Home / Channels / History / Saved grids. */
data class GridMetrics(
    val targetCardWidth: Int = 290,
    val minimumColumns: Int = 3,
    val interitemSpacing: Int = 34,
    val lineSpacing: Int = 34,
    val sideInset: Int = 40,
    val topInset: Int = 20,
    val bottomInset: Int = 50,
) {
    /** As many cards as fit at roughly the target width, never fewer than the minimum. */
    fun columns(availablePt: Float): Int =
        maxOf(minimumColumns, ((availablePt - sideInset * 2 + interitemSpacing) / (targetCardWidth + interitemSpacing)).toInt())

    companion object {
        val search = GridMetrics(targetCardWidth = 340, interitemSpacing = 40, lineSpacing = 34, sideInset = 60, topInset = 8)
    }
}

/**
 * A responsive grid of video cards (Home / Channels / History / Saved) — the tvOS
 * `VideoGridCollection`. Long-press opens the shared actions menu; the progress bar shows where
 * each video was left; paging asks for more as the end comes into view.
 */
@Composable
fun VideoGrid(
    videos: List<Video>,
    c: com.futube.app.AppContainer,
    modifier: Modifier = Modifier,
    metrics: GridMetrics = GridMetrics(),
    focusMemory: GridFocusMemory? = null,
    focusKey: String = "default",
    showsViewCount: Boolean = false,
    /** Space reserved for the navigation bar. */
    chromeTop: Int = TOP_CHROME,
    /** Space kept clear on the trailing edge: the tvOS safe area when the grid runs to the screen edge. */
    trailingSafe: Int = SAFE_X,
    /** Space kept clear on the leading edge, for grids that start at the screen edge. */
    leadingSafe: Int = 0,
    onReachEnd: (() -> Unit)? = null,
    onSelect: (Video) -> Unit,
) {
    BoxWithConstraints(modifier.fillMaxSize()) {
        val scale = LocalPointScale.current
        val widthPt = maxWidth.value / scale - trailingSafe - leadingSafe
        val columns = metrics.columns(widthPt)
        val (index, offset) = focusMemory?.scroll(focusKey) ?: (0 to 0)
        val state = rememberLazyGridState(index, offset)
        val restoreId = remember(focusKey) { focusMemory?.id(focusKey) }
        val restoreRequester = remember(focusKey) { FocusRequester() }
        val fallback = gridFallback(state, restoreId, restoreRequester)

        LaunchedEffect(state, focusKey) {
            androidx.compose.runtime.snapshotFlow { state.firstVisibleItemIndex to state.firstVisibleItemScrollOffset }
                .collect { (i, o) -> focusMemory?.setScroll(focusKey, i, o) }
        }

        LazyVerticalGrid(
            columns = GridCells.Fixed(columns),
            state = state,
            contentPadding = PaddingValues(
                start = (metrics.sideInset + leadingSafe).pt, end = (metrics.sideInset + trailingSafe).pt,
                top = metrics.topInset.pt, bottom = metrics.bottomInset.pt,
            ),
            horizontalArrangement = Arrangement.spacedBy(metrics.interitemSpacing.pt),
            verticalArrangement = Arrangement.spacedBy(metrics.lineSpacing.pt),
            modifier = Modifier.fillMaxSize().padding(top = chromeTop.pt).focusRestorer(fallback),
        ) {
            videoItems(videos, c, showsViewCount, onReachEnd, onSelect) { video ->
                Modifier.let { m ->
                    val withMemory = m.onFocusGained {
                        focusMemory?.set(focusKey, video.id)
                    }
                    if (video.id == restoreId) withMemory.focusRequester(restoreRequester) else withMemory
                }
            }
        }
    }
}

/** The cards of a grid, shared by the plain grid and the combined search results. */
fun LazyGridScope.videoItems(
    videos: List<Video>,
    c: com.futube.app.AppContainer,
    showsViewCount: Boolean,
    onReachEnd: (() -> Unit)?,
    onSelect: (Video) -> Unit,
    itemModifier: @Composable (Video) -> Modifier = { Modifier },
) {
    itemsIndexed(videos, key = { _, v -> v.id }) { i, video ->
        if (onReachEnd != null && i >= videos.size - 4) LaunchedEffect(videos.size) { onReachEnd() }
        VideoCard(
            video = video,
            watched = c.library.watchedFraction(video),
            showsViewCount = showsViewCount,
            onClick = { onSelect(video) },
            onLongClick = {
                val actions = videoActions(video, c)
                if (actions.isNotEmpty()) c.coordinator.menu = actions
            },
            modifier = itemModifier(video),
        )
    }
}

fun Modifier.onFocusGained(block: () -> Unit) = this.onFocusChanged { if (it.isFocused) block() }

/** One video card: tvOS `VideoCell`. */
@Composable
fun VideoCard(
    video: Video,
    watched: Float?,
    showsViewCount: Boolean,
    onClick: () -> Unit,
    onLongClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    FocusBox(onClick = onClick, onLongClick = onLongClick, focusedScale = 1.045f, modifier = modifier) { focused ->
        Column(Modifier.fillMaxWidth()) {
            val shape = RoundedCornerShape(12.pt)
            Box(
                Modifier
                    .fillMaxWidth()
                    .aspectRatio(16f / 9f)
                    .shadow(if (focused) 20.pt else 0.dp, shape, clip = false, ambientColor = Color.Black, spotColor = Color.Black)
                    .clip(shape)
                    .background(FColors.panel)
                    .then(if (focused) Modifier.border(5.pt, Color.White, shape) else Modifier),
            ) {
                if (video.thumbnailUrl.isNullOrBlank()) {
                    Box(Modifier.fillMaxSize().background(androidx.compose.ui.graphics.Brush.linearGradient(
                        listOf(Color(0xFF314860), Color(0xFF151D2C)))), contentAlignment = Alignment.Center) {
                        Symbol("play.fill", 50.pt, Color.White.copy(.65f))
                    }
                } else {
                    AsyncImage(
                        model = video.thumbnailUrl,
                        contentDescription = null,
                        contentScale = ContentScale.Crop,
                        modifier = Modifier.fillMaxSize(),
                    )
                }
                val duration = if (watched != null && watched > 0f) {
                    val left = video.lengthSeconds - Math.round(video.lengthSeconds * watched)
                    "${(left + 59) / 60} min left"
                } else video.durationText
                if (duration.isNotEmpty()) {
                    Text(
                        duration,
                        fontSize = 18.ptSp,
                        fontWeight = FontWeight.SemiBold,
                        color = Color.White,
                        modifier = Modifier
                            .align(Alignment.BottomEnd)
                            .padding(10.pt)
                            .clip(RoundedCornerShape(8.pt))
                            .background(Color.Black.copy(alpha = 0.75f))
                            .padding(horizontal = 10.pt, vertical = 4.pt),
                    )
                }
                if (watched != null && watched > 0f) {
                    Box(
                        Modifier.align(Alignment.BottomStart).fillMaxWidth().height(6.pt)
                            .clip(RoundedCornerShape(3.pt)).background(Color.White.copy(alpha = 0.3f)),
                    ) {
                        Box(Modifier.fillMaxHeight().fillMaxWidth(watched).background(FColors.highlight))
                    }
                }
            }
            VSpace(12)
            Text(
                video.title,
                fontSize = 22.ptSp,
                fontWeight = FontWeight.SemiBold,
                color = if (focused) Color.White else Color.White.copy(alpha = 0.9f),
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
                lineHeight = 27.ptSp,
            )
            VSpace(6)
            val subtitle = listOfNotNull(video.author.takeIf { it.isNotEmpty() }, if (showsViewCount) video.viewCountText else null)
                .joinToString(" · ")
            Text(subtitle, fontSize = 20.ptSp, color = FColors.secondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

