package com.futube.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.tv.material3.Text
import coil3.compose.AsyncImage
import com.futube.app.AppContainer
import com.futube.app.data.Channel
import com.futube.app.data.Video
import com.futube.app.data.deduplicatedById
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.android.awaitFrame
import kotlinx.coroutines.launch

/**
 * Browsable channel tiles (tvOS `ChannelsView`): the approved list for kids, followed channels for
 * adults. Selecting one opens all of its videos.
 */
@Composable
fun ChannelsScreen(c: AppContainer) {
    val isChild = c.profiles.current?.isChild == true
    val channels = if (isChild) c.profiles.approvedChannels else c.library.followed
    var menuFor by remember { mutableStateOf<Channel?>(null) }

    Column(Modifier.fillMaxSize()) {
        ScreenHeader(if (isChild) "My channels" else "Following")
        if (channels.isEmpty()) {
            StatusView(
                "person.2", "No channels yet",
                if (isChild) "A grown-up can add channels in Options → Parental Controls."
                else "Follow a channel from any video (long-press → Follow) and it'll appear here.",
                // Centred above tvOS's 60 pt bottom safe area.
                modifier = Modifier.padding(bottom = 60.pt), openMenu = LocalScreenModels.current.openMenu,
            )
        } else {
            LazyVerticalGrid(
                columns = GridCells.Adaptive(300.pt),
                contentPadding = PaddingValues(start = (SAFE_X + 60).pt, end = (SAFE_X + 60).pt, top = 40.pt, bottom = 40.pt),
                horizontalArrangement = Arrangement.spacedBy(50.pt),
                verticalArrangement = Arrangement.spacedBy(50.pt),
                modifier = Modifier.fillMaxSize(),
            ) {
                items(channels, key = { it.id }) { channel ->
                    Box(contentAlignment = Alignment.Center) {
                        ChannelTile(
                            channel,
                            following = !isChild && c.library.isFollowing(channel.id),
                            onLongClick = if (isChild) null else ({ menuFor = channel }),
                        ) { c.coordinator.openChannel(channel.id, channel.name) }
                    }
                }
            }
        }
    }

    menuFor?.let { channel ->
        val following = c.library.isFollowing(channel.id)
        ActionMenu(
            listOf(
                MenuAction(
                    "follow", if (following) "Unfollow" else "Follow",
                    if (following) "person.badge.minus" else "person.badge.plus",
                ) { c.library.toggleFollow(channel) },
            ),
            onDismiss = { menuFor = null },
            title = channel.name,
        )
    }
}

/** A stable tint per channel, so a channel always looks the same. */
fun channelTint(id: String) = FColors.palette(id.hashCode())

/** A round channel tile with the channel's artwork or initial (tvOS `ChannelTile`). */
@Composable
fun ChannelTile(
    channel: Channel,
    following: Boolean,
    modifier: Modifier = Modifier,
    diameter: Int = 210,
    onLongClick: (() -> Unit)? = null,
    onClick: () -> Unit,
) {
    FocusBox(onClick = onClick, onLongClick = onLongClick, modifier = modifier, focusedScale = 1.08f) { focused ->
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Box(contentAlignment = Alignment.BottomCenter) {
                val tint = channelTint(channel.id)
                Box(
                    Modifier
                        .size(diameter.pt)
                        .shadow(if (focused) 22.pt else 8.pt, CircleShape, clip = false)
                        .clip(CircleShape)
                        .background(Brush.linearGradient(listOf(tint, tint.copy(alpha = 0.55f))))
                        .then(if (focused) Modifier.border(6.pt, Color.White, CircleShape) else Modifier),
                    contentAlignment = Alignment.Center,
                ) {
                    if (channel.thumbnailUrl != null) {
                        AsyncImage(
                            model = channel.thumbnailUrl, contentDescription = null, contentScale = ContentScale.Crop,
                            modifier = Modifier.fillMaxSize().clip(CircleShape),
                        )
                        if (focused) Box(Modifier.fillMaxSize().border(6.pt, Color.White, CircleShape))
                    } else {
                        Text(
                            channel.name.trim().take(1).uppercase(),
                            fontSize = (diameter * 0.4).ptSp, fontWeight = FontWeight.Bold, color = Color.White,
                        )
                    }
                }
                if (following) {
                    CapsuleBadge(Modifier.offset(y = 12.pt)) {
                        Symbol("checkmark", 16.pt, Color.White)
                        Text("Following", fontSize = 16.ptSp, fontWeight = FontWeight.Bold, color = Color.White)
                    }
                }
            }
            VSpace(18)
            Text(
                channel.name,
                fontSize = 26.ptSp, lineHeight = 31.ptSp,
                fontWeight = if (focused) FontWeight.SemiBold else FontWeight.Normal,
                color = if (focused) Color.White else FColors.secondary,
                maxLines = 2, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center,
                modifier = Modifier.width((diameter + 50).pt).height(62.pt),
            )
        }
    }
}

/** All videos from one channel (tvOS `ChannelVideosView`), presented over the current tab. */
@Composable
fun ChannelVideosScreen(c: AppContainer, channel: Channel, onClose: () -> Unit) {
    val library = c.library
    val profiles = c.profiles
    val isChild = profiles.current?.isChild == true
    var videos by remember { mutableStateOf<List<Video>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }
    var continuation by remember { mutableStateOf<String?>(null) }
    var loadingMore by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val firstButton = remember { FocusRequester() }

    LaunchedEffect(channel.id) {
        val api = c.api() ?: run {
            error = "Set an Invidious server in Options."
            loading = false
            return@LaunchedEffect
        }
        try {
            val page = api.channelVideos(channel.id)
            videos = library.removingBlocked(page.videos.deduplicatedById())
            continuation = page.continuation
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            error = e.message ?: "Couldn't load channel"
        }
        loading = false
    }

    fun loadMore() {
        val token = continuation?.takeIf { it.isNotEmpty() } ?: return
        if (loadingMore) return
        val api = c.api() ?: return
        loadingMore = true
        scope.launch {
            try {
                val page = api.channelVideos(channel.id, token)
                videos = library.removingBlocked((videos + page.videos).deduplicatedById())
                // Stop paging when the server stops giving anything new.
                continuation = if (page.videos.isEmpty()) null else page.continuation
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                continuation = null   // don't hammer a failing endpoint
            } finally {
                loadingMore = false
            }
        }
    }

    Column(Modifier.fillMaxSize().backdrop()) {
        ScreenHeader(channel.name, top = 60) {
            if (!isChild) {
                val following = library.isFollowing(channel.id)
                CardButton(
                    if (following) "Following" else "Follow", symbol = if (following) "checkmark" else "plus",
                    onClick = { library.toggleFollow(channel) }, modifier = Modifier.focusRequester(firstButton),
                )
                val approved = profiles.isApproved(channel.id)
                CardButton(
                    if (approved) "Approved for Kids" else "Approve for Kids",
                    symbol = if (approved) "figure.child.circle.fill" else "figure.child",
                    onClick = { if (approved) profiles.removeApproved(channel.id) else profiles.approve(channel) },
                )
            }
            CardButton("Close", symbol = "xmark", onClick = onClose, modifier = if (isChild) Modifier.focusRequester(firstButton) else Modifier)
        }
        Box(Modifier.weight(1f)) {
            when {
                loading -> StatusView("person.2", "Loading…", isLoading = true)
                error != null -> StatusView("wifi.exclamationmark", "Couldn’t load channel", error)
                videos.isEmpty() -> StatusView("tray", "No videos here")
                else -> VideoGrid(
                    videos, c, chromeTop = 0, leadingSafe = SAFE_X, onReachEnd = ::loadMore,
                ) { c.coordinator.play(it) }
            }
        }
    }
    LaunchedEffect(Unit) { awaitFrame(); runCatching { firstButton.requestFocus() } }
}
