package com.futube.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.tv.material3.Text
import com.futube.app.AppContainer
import com.futube.app.data.*
import kotlinx.coroutines.CancellationException
import java.util.Locale

@Composable
internal fun RatingLine(imdb: Double?, critics: Int?, age: String?) {
    // Reserve the space during lookup so asynchronously arriving scores don't move the buttons.
    Row(Modifier.height(60.pt), horizontalArrangement = Arrangement.spacedBy(14.pt)) {
        if (imdb != null) Badge("IMDb  " + String.format(Locale.US, "%.1f/10", imdb), Color(0xFFFFD35E))
        if (critics != null) Badge("Rotten Tomatoes  $critics%", FColors.highlight)
        if (age != null) Badge("Age  $age", Color.White)
    }
}

@Composable
private fun Badge(label: String, tint: Color) {
    Text(label, fontWeight = FontWeight.SemiBold, fontSize = 23.ptSp, color = tint,
        modifier = Modifier.clip(RoundedCornerShape(10.pt)).background(FColors.canvas.copy(.88f))
            .padding(horizontal = 16.pt, vertical = 7.pt))
}

@Composable
internal fun TrailerButton(c: AppContainer, item: WatchItem, videos: Promos?, loading: Boolean, onFocus: (Boolean) -> Unit) {
    val profile = c.profiles.current?.takeUnless { it.isChild } ?: return
    val choices = videos?.trailers().orEmpty().filterNot { it.key in c.library.blockedVideoIds }
    var menu by remember(item.id) { mutableStateOf(false) }
    var retry by remember(item.id) { mutableIntStateOf(0) }
    var search by remember(item.id) { mutableStateOf(false) }
    var matches by remember(item.id) { mutableStateOf<List<Video>?>(null) }
    var error by remember(item.id) { mutableStateOf<String?>(null) }

    fun play(video: Video) {
        search = false
        menu = false
        if (profile.id == c.profiles.current?.id)
            c.coordinator.play(video, startAt = 0.0, incognito = true)
    }
    fun playTrailer(clip: Promo) = play(Video(clip.key, "${item.title} — ${clip.name}", "", "", 0))

    CardButton("Watch trailer", {
        val best = choices.firstOrNull()
        if (best != null && c.api() != null) playTrailer(best) else menu = true
    }, symbol = "play.fill", onLongClick = { menu = true }, onFocus = onFocus)

    if (!menu) return
    fun dismiss() { search = false; menu = false }
    val needsSearch = search || (!loading && choices.isEmpty())
    LaunchedEffect(needsSearch, retry) {
        if (!needsSearch || matches != null) return@LaunchedEffect
        val api = c.api() ?: return@LaunchedEffect
        try {
            error = null
            matches = trailerMatches(c.library.removingBlocked(api.search("${item.query} official trailer")))
        } catch (e: CancellationException) { throw e }
        catch (_: Exception) { error = "Couldn’t search YouTube. Check your server and try again." }
    }
    val title = when {
        c.api() == null -> "Set up Invidious in Options → Server to play trailers."
        !needsSearch && loading -> "Finding trailers…"
        !needsSearch -> "Trailers   ·   ${item.label}"
        error != null -> error!!
        matches == null -> "Searching YouTube for ${item.label}…"
        matches.isNullOrEmpty() -> "No YouTube trailers found for ${item.label}."
        else -> "YouTube search   ·   ${item.label}"
    }
    val actions = buildList {
        if (c.api() != null) {
            if (needsSearch) {
                for (v in matches.orEmpty()) add(MenuAction(v.id, v.title, "play.fill") { play(v) })
                if (error != null) add(MenuAction("retry", "Retry", "arrow.clockwise") {
                    retry++
                })
            } else if (!loading) {
                for (clip in choices) add(MenuAction(clip.key, clip.name.ifBlank { "Trailer" }, "play.fill") { playTrailer(clip) })
                add(MenuAction("search", "Search YouTube", "magnifyingglass") { search = true })
            }
        }
        add(MenuAction("close", "Back to movie", "chevron.left") { dismiss() })
    }
    key(title) {
        ActionMenu(actions, onDismiss = ::dismiss, title = title, dismissOnSelect = false)
    }
}
