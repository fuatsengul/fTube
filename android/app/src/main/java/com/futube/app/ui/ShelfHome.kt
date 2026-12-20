package com.futube.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.gestures.BringIntoViewSpec
import androidx.compose.foundation.gestures.LocalBringIntoViewSpec
import androidx.compose.ui.focus.focusRestorer
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.tv.material3.Text
import coil3.compose.AsyncImage
import com.futube.app.AppContainer
import com.futube.app.data.Video
import com.futube.app.data.WatchItem
import com.futube.app.data.canContinue
import kotlinx.coroutines.delay


private val posterTints = listOf(
    Color(0xFF3B6883), Color(0xFF855047), Color(0xFF336D63), Color(0xFF615886),
    Color(0xFF936336), Color(0xFF844565), Color(0xFF395687),
)

class ShelfState {
    val column = LazyListState()
    val rows = mutableMapOf<String, LazyListState>()
    var selected by mutableStateOf("")
}

private data class Feature(val title: String, val image: String?, val subtitle: String, val action: String)

private sealed class Entry(val key: String) {
    class VideoItem(val video: Video) : Entry(video.id)
    class Title(val item: WatchItem) : Entry(item.id)
    class Browse(val tab: String, val label: String, val icon: String) : Entry("open/$tab")
}

private data class Shelf(val title: String, val entries: List<Entry>)

private fun Entry.feature(c: AppContainer) = when (this) {
    is Entry.VideoItem -> {
        val time = c.library.resumePosition(video.id)
        val left = if (video.canContinue(time) && video.lengthSeconds > 0)
            "${kotlin.math.ceil((video.lengthSeconds - time!!) / 60).toInt()} min left" else video.durationText
        Feature(video.title, video.thumbnailUrl, listOf(video.author, left).filter { it.isNotBlank() }.joinToString("   ·   "),
            if (video.canContinue(time)) "Resume" else "Play")
    }
    is Entry.Title -> Feature(item.label, item.backdrop ?: item.poster, item.overview.orEmpty(),
        if (item.isShow) "Explore episodes" else "Movie details")
    is Entry.Browse -> Feature(label, null, when (tab) {
        "movies", "shows" -> "Browse your household list, find new titles and keep track of what you’ve seen."
        "personal" -> "Recommendations and channels based on your watch history."
        else -> "Search YouTube with your voice or keyboard."
    }, "Open")
}

/** Keep the row label visible using the list's own scroll motion, including on rapid key repeats. */
private class ShelfAnchor(
    private val headingPx: Float,
    private val featurePx: Float,
    private val onFirstRow: () -> Boolean,
) : BringIntoViewSpec {
    override fun calculateScrollDistance(offset: Float, size: Float, containerSize: Float): Float {
        val anchor = headingPx + if (onFirstRow()) featurePx else 0f
        return offset - anchor.coerceAtMost((containerSize - size).coerceAtLeast(0f))
    }
}

/** Local shelves render without waiting for any catalog, artwork or recommendation requests. */
@Composable
fun ShelfHome(c: AppContainer, navigate: (String) -> Unit) {
    val models = LocalScreenModels.current
    val state = models.shelves
    val pid = c.profiles.current?.id ?: return
    val history = c.library.removingBlocked(c.library.history)
    val rows = buildList {
        fun videos(title: String, list: List<Video>) {
            if (list.isNotEmpty()) add(Shelf(title, list.take(18).map { Entry.VideoItem(it) }))
        }
        videos("Continue watching", history.filter { it.canContinue(c.library.resumePositions[it.id]) })
        for (shows in listOf(false, true)) {
            val label = if (shows) "Shows" else "Movies"
            val titles = c.watchList.items.filter { it.isShow == shows }
                .sortedBy { !shows && c.watchList.seen(pid, it) }
            val browse = Entry.Browse(if (shows) "shows" else "movies", "Browse ${label.lowercase()}", if (shows) "tv" else "film")
            add(Shelf(label, titles.take(12).map { Entry.Title(it) } + browse))
        }
        videos("Recently watched", history)
        videos("Saved", c.library.removingBlocked(c.library.saved))
        add(Shelf("Explore", listOf(Entry.Browse("personal", "For You", "sparkles"), Entry.Browse("search", "Search", "magnifyingglass"))))
    }
    val current = rows.firstOrNull { state.selected.startsWith(it.title + "/") } ?: rows.first()
    val entry = current.entries.find { current.title + "/" + it.key == state.selected } ?: current.entries.first()
    val feature = entry.feature(c)
    val focus = remember { FocusRequester() }
    SideEffect { models.preferredFocus = focus }
    DisposableEffect(Unit) { onDispose { if (models.preferredFocus === focus) models.preferredFocus = null } }

    val defaultScroll = LocalBringIntoViewSpec.current
    val px = LocalDensity.current.density * LocalPointScale.current
    val first = rows.first().title
    val anchor = remember(state, first, px) {
        ShelfAnchor(70 * px, 302 * px) { state.selected.isEmpty() || state.selected.startsWith("$first/") }
    }
    CompositionLocalProvider(LocalBringIntoViewSpec provides anchor) {
        LazyColumn(state = state.column, modifier = Modifier.fillMaxSize().background(FColors.canvas),
            contentPadding = PaddingValues(bottom = 70.pt)) {
            item(key = "feature") {
                Box(Modifier.fillMaxWidth().height(302.pt)) {
                    Spotlight(feature.image, Modifier.fillMaxSize())
                    Column(Modifier.fillMaxWidth().padding(top = 55.pt, start = 46.pt, end = 650.pt)) {
                        SectionLabel("fTube   /   Home")
                        VSpace(10)
                        Text(feature.title, fontSize = 48.ptSp, lineHeight = 52.ptSp, fontWeight = FontWeight.Bold,
                            maxLines = 2, overflow = TextOverflow.Ellipsis, color = Color.White)
                        VSpace(10)
                        if (feature.subtitle.isNotEmpty()) Text(feature.subtitle, fontSize = 24.ptSp, lineHeight = 30.ptSp,
                            maxLines = 1, overflow = TextOverflow.Ellipsis, color = Color(0xFFD8DFED))
                        VSpace(12)
                        Text("OK   ${feature.action}" + if (entry is Entry.Browse) "" else "      ·      Hold OK for options",
                            fontSize = 21.ptSp, color = FColors.secondary, fontWeight = FontWeight.Medium)
                    }
                }
            }
            items(rows, key = { it.title }) { row ->
                Column {
                    Text(row.title, modifier = Modifier.padding(start = 46.pt, top = 14.pt),
                        color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 30.ptSp)
                    val scroll = state.rows.getOrPut(row.title) { LazyListState() }
                    CompositionLocalProvider(LocalBringIntoViewSpec provides defaultScroll) {
                        LazyRow(state = scroll, modifier = Modifier.focusRestorer().focusGroup(),
                            contentPadding = PaddingValues(start = 46.pt, end = SAFE_X.pt, top = 18.pt, bottom = 18.pt),
                            horizontalArrangement = Arrangement.spacedBy(24.pt)) {
                            items(row.entries, key = { it.key }) { card ->
                                val id = row.title + "/" + card.key
                                val modifier = Modifier.then(if (row == current && card == entry) Modifier.focusRequester(focus) else Modifier)
                                    .onFocusGained { state.selected = id }
                                when (card) {
                                    is Entry.VideoItem -> VideoCard(card.video, c.library.watchedFraction(card.video), false,
                                        onClick = { c.coordinator.play(card.video) },
                                        onLongClick = { c.coordinator.menu = videoActions(card.video, c) },
                                        modifier = modifier.width(360.pt))
                                    is Entry.Title -> Poster(c, card.item, modifier.width(210.pt))
                                    is Entry.Browse -> FocusBox(onClick = { navigate(card.tab) }, modifier = modifier,
                                        focusedScale = 1.04f) { hot ->
                                        val tint = if (hot) Color.Black else Color.White
                                        Column(Modifier.size(295.pt, 190.pt).clip(RoundedCornerShape(18.pt))
                                            .background(if (hot) Color.White else FColors.panel),
                                            verticalArrangement = Arrangement.spacedBy(14.pt, Alignment.CenterVertically),
                                            horizontalAlignment = Alignment.CenterHorizontally) {
                                            Symbol(card.icon, 44.pt, tint)
                                            Text(card.label, fontSize = 25.ptSp, fontWeight = FontWeight.Bold, color = tint)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
internal fun Spotlight(url: String?, modifier: Modifier) {
    var image by remember { mutableStateOf(url) }
    // Focus text follows every press. Skip large image requests while scrolling quickly.
    LaunchedEffect(url) { delay(115); image = url }
    Box(modifier.background(Brush.horizontalGradient(listOf(FColors.canvas, Color(0xFF263B51))))) {
        if (image != null) AsyncImage(image, null, contentScale = ContentScale.Crop,
            modifier = Modifier.fillMaxHeight().fillMaxWidth(.65f).align(Alignment.CenterEnd))
        Box(Modifier.fillMaxSize().background(Brush.horizontalGradient(
            0f to FColors.canvas, .36f to FColors.canvas, .58f to FColors.canvas.copy(.78f), 1f to Color.Transparent)))
        Box(Modifier.fillMaxSize().background(Brush.verticalGradient(
            0f to FColors.canvas.copy(.3f), .45f to Color.Transparent, 1f to FColors.canvas)))
    }
}

@Composable
internal fun Poster(c: AppContainer, item: WatchItem, modifier: Modifier = Modifier) {
    val models = LocalScreenModels.current
    val profile = c.profiles.current?.id ?: return
    val seen = !item.isShow && c.watchList.seen(profile, item)
    val count = if (item.isShow) c.watchList.episodeMarks(profile, item).size else 0
    FocusBox(onClick = { models.details = item }, modifier = modifier, focusedScale = 1.055f,
        onLongClick = {
            c.coordinator.menu = buildList {
                add(MenuAction("details", "Details", "info.circle") { models.details = item })
                if (!item.isShow && c.sync.isEnabled) add(MenuAction("seen",
                    if (seen) "Mark Unwatched" else "Mark Watched", "checkmark.circle") {
                    c.watchList.markWatched(profile, item, on = !seen)
                })
                if (c.sync.isEnabled && !c.watchList.contains(item)) add(MenuAction("add", "Add to My List", "plus") {
                    c.watchList.add(item)
                })
            }
        }) { hot ->
        Column {
            val shape = RoundedCornerShape(15.pt)
            Box(Modifier.fillMaxWidth().aspectRatio(2f / 3).clip(shape).background(FColors.panel)
                .border(if (hot) 5.pt else 1.pt, if (hot) Color.White else Color.White.copy(.1f), shape),
                contentAlignment = Alignment.Center) {
                val tint = posterTints[item.tmdbId % posterTints.size]
                Column(Modifier.fillMaxSize().background(Brush.linearGradient(listOf(tint, FColors.canvas)))
                    .padding(horizontal = 19.pt, vertical = 23.pt)) {
                    Symbol(if (item.isShow) "tv" else "film", 32.pt, Color.White.copy(.65f))
                    Spacer(Modifier.weight(1f))
                    Text(item.title, fontSize = 29.ptSp, lineHeight = 33.ptSp, fontWeight = FontWeight.Bold,
                        color = Color.White, maxLines = 5, overflow = TextOverflow.Ellipsis)
                    VSpace(47)
                }
                if (item.poster != null) AsyncImage(item.poster, null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
                if (seen || count > 0) Text(if (seen) "✓ Watched" else "$count seen", color = Color.White,
                    fontSize = 18.ptSp, fontWeight = FontWeight.SemiBold,
                    modifier = Modifier.align(Alignment.BottomStart).padding(12.pt).clip(RoundedCornerShape(7.pt))
                        .background(Color.Black.copy(.83f)).padding(horizontal = 10.pt, vertical = 5.pt))
            }
            Text(item.title, fontSize = 23.ptSp, fontWeight = FontWeight.SemiBold, color = Color.White,
                maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 10.pt))
            Text(item.year.orEmpty(), color = FColors.secondary, fontSize = 20.ptSp)
        }
    }
}
