package com.futube.app.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import com.futube.app.AppContainer
import com.futube.app.data.Video
import java.util.Calendar

@Composable
fun SavedScreen(c: AppContainer) {
    val models = LocalScreenModels.current
    CategoryLayout(
        sections = listOf(CategorySection(null, listOf(
            CategoryItem("saved", "Saved", "bookmark.fill"),
            CategoryItem("liked", "Liked", "hand.thumbsup.fill"),
        ))),
        selection = models.savedFilter,
        onSelect = { models.savedFilter = it },
    ) { id ->
        val liked = id == "liked"
        val items = if (liked) c.library.liked else c.library.saved
        Box(Modifier.fillMaxSize().padding(top = TOP_CHROME.pt)) {
            if (items.isEmpty()) {
                StatusView(
                    if (liked) "hand.thumbsup" else "bookmark",
                    if (liked) "Nothing liked yet" else "Nothing saved",
                    if (liked) "Long-press a video and choose Like." else "Long-press a video and choose Save to keep it here.",
                    modifier = Modifier.padding(bottom = 60.pt),
                )
            } else {
                VideoGrid(items, c, chromeTop = 0) { c.coordinator.play(it) }
            }
        }
    }
}

private enum class HistoryFilter(val title: String, val symbol: String) {
    TODAY("Today", "clock"),
    WEEK("Last 7 Days", "calendar"),
    MONTH("Last 30 Days", "calendar.badge.clock"),
    ALL("All History", "clock.arrow.circlepath");

    /** How far back this window reaches, in epoch ms; null means everything. */
    val cutoff: Long?
        get() {
            val day = Calendar.getInstance().apply {
                set(Calendar.HOUR_OF_DAY, 0); set(Calendar.MINUTE, 0); set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
            }
            return when (this) {
                TODAY -> day.timeInMillis
                WEEK -> day.apply { add(Calendar.DAY_OF_YEAR, -6) }.timeInMillis
                MONTH -> day.apply { add(Calendar.DAY_OF_YEAR, -29) }.timeInMillis
                ALL -> null
            }
        }
}

/** Watch history by period (tvOS `HistoryView`), with a guarded Clear. */
@Composable
fun HistoryScreen(c: AppContainer) {
    val models = LocalScreenModels.current
    val library = c.library
    var confirmClear by remember { mutableStateOf(false) }

    CategoryLayout(
        sections = listOf(CategorySection(null, HistoryFilter.entries.map { CategoryItem(it.name, it.title, it.symbol) })),
        selection = models.historyFilter,
        onSelect = { models.historyFilter = it },
    ) { id ->
        val period = HistoryFilter.valueOf(id)
        // Entries watched before timestamps were recorded only appear under All History.
        val items: List<Video> = period.cutoff?.let { cutoff ->
            library.history.filter { (library.watchedDates[it.id] ?: return@filter false) >= cutoff }
        } ?: library.history

        Column(Modifier.fillMaxSize().padding(top = TOP_CHROME.pt)) {
            if (items.isNotEmpty()) {
                Row(Modifier.fillMaxWidth().padding(start = 50.pt, end = (50 + SAFE_X).pt, top = 20.pt), horizontalArrangement = Arrangement.End) {
                    CardButton("Clear", symbol = "trash", destructive = true, onClick = { confirmClear = true })
                }
            }
            Box(Modifier.weight(1f)) {
                if (items.isEmpty()) {
                    StatusView(
                        period.symbol,
                        if (library.history.isEmpty()) "No history yet" else "Nothing in this period",
                        if (library.history.isEmpty()) "Videos you watch will appear here." else "Try a longer period from the menu.",
                        modifier = Modifier.padding(bottom = 60.pt),
                    )
                } else {
                    VideoGrid(items, c, chromeTop = 0, focusMemory = models.historyFocus, focusKey = id) { c.coordinator.play(it) }
                }
            }
        }
    }

    // One stray click on a remote shouldn't be able to wipe the lot.
    if (confirmClear) {
        ConfirmDialog(
            title = "Clear watch history?",
            message = "This also forgets where you left off in each one. Saved videos and followed channels aren't affected.",
            buttons = listOf(
                DialogButton("Clear ${library.history.size} Videos", destructive = true) {
                    // Torrents go from the server too, except ones kept in Saved.
                    val saved = library.saved.mapNotNull { it.torrent?.infoHash }.toSet()
                    val hashes = library.torrentHistory.mapNotNull { it.torrent?.infoHash }.toSet()
                    for (hash in hashes - saved) c.coordinator.dropTorrentOnServer?.invoke(hash)
                    library.clearHistory()
                },
            ),
            onDismiss = { confirmClear = false },
        )
    }
}
