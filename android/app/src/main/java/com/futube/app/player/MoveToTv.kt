package com.futube.app.player

import androidx.compose.runtime.*
import com.futube.app.AppContainer
import com.futube.app.data.Room
import com.futube.app.data.Video
import com.futube.app.data.started
import com.futube.app.ui.ActionMenu
import com.futube.app.ui.ConfirmDialog
import com.futube.app.ui.DialogButton
import com.futube.app.ui.MenuAction
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.withTimeoutOrNull

/** Only stop the source after the destination reports playing this profile's video. */
@Composable
internal fun MoveToTv(
    c: AppContainer,
    video: Video,
    freeze: () -> Double,
    onDismiss: () -> Unit,
    onMoved: () -> Unit,
) {
    val profile = c.profiles.current?.takeUnless { it.isChild }?.id ?: return
    var rooms by remember { mutableStateOf<List<Room>?>(null) }
    var confirm by remember { mutableStateOf<Room?>(null) }
    var target by remember { mutableStateOf<Room?>(null) }
    var issue by remember { mutableStateOf<String?>(null) }
    var refresh by remember { mutableIntStateOf(0) }
    val moved by rememberUpdatedState(onMoved)
    LaunchedEffect(refresh, target, profile) {
        try {
            val room = target
            if (room == null) {
                rooms = c.catalog.rooms()
                return@LaunchedEffect
            }
            val position = freeze()
            if (!c.sync.syncNow()) {
                issue = "Couldn’t sync your place. Playback is paused here."
                return@LaunchedEffect
            }
            c.catalog.send(room, profile, video, position)
            val started = withTimeoutOrNull(25_000) {
                while (true) {
                    delay(1000)
                    if (c.catalog.rooms().any { it.started(room, profile, video, position) }) break
                }
                true
            }
            if (started == true) moved()
            else issue = "No playback confirmation yet. Check ${room.name} before resuming here."
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            issue = if (target == null) "Couldn’t reach the sync server." else "Couldn't confirm the move. Playback is paused here."
        }
    }

    val pending = confirm
    if (pending != null) {
        ConfirmDialog("Replace playback on ${pending.name}?", "Someone is already watching on this TV.",
            listOf(DialogButton("Move here", true) { target = pending }), { confirm = null })
        return
    }
    val title = issue ?: target?.let { "Waiting for ${it.name} to start…" } ?: when {
        rooms == null -> "Looking for TVs…"
        rooms.isNullOrEmpty() -> "Open fTube on another TV to move playback there."
        else -> "Move to TV"
    }
    val choices = buildList {
        if (issue == null && target == null) {
            for (room in rooms.orEmpty()) {
                val name = room.name.ifBlank { "TV" }
                val unique = if (rooms.orEmpty().count { it.name == room.name } > 1) "$name · ${room.id.takeLast(4)}" else name
                add(MenuAction(room.id, unique + if (room.playing == null) "" else " · In use", "tv") {
                    if (room.playing != null) confirm = room else target = room
                })
            }
        }
        if (issue != null || (rooms?.isEmpty() == true && target == null)) {
            add(MenuAction("retry", "Refresh TVs", "arrow.clockwise") {
                rooms = null; issue = null; target = null; refresh++
            })
        }
        add(MenuAction("back", if (target == null) "Back" else "Back to player", "chevron.left", perform = onDismiss))
    }
    key(title) {
        ActionMenu(choices, onDismiss, title = title, dismissOnSelect = false)
    }
}
