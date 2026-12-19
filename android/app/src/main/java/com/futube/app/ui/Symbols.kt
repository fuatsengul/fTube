package com.futube.app.ui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Backspace
import androidx.compose.material.icons.automirrored.filled.Undo
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.automirrored.filled.VolumeUp
import androidx.compose.material.icons.filled.FormatSize
import androidx.compose.material.icons.filled.Image
import androidx.compose.material.icons.filled.Movie
import androidx.compose.material.icons.filled.ThumbUp
import androidx.compose.material.icons.filled.LiveTv
import androidx.compose.material.icons.filled.Speed
import androidx.compose.material.icons.filled.Sync
import androidx.compose.material.icons.filled.Timer
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material.icons.filled.AccountCircle
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.AdminPanelSettings
import androidx.compose.material.icons.filled.ArrowCircleDown
import androidx.compose.material.icons.filled.ArrowDownward
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.AutoFixHigh
import androidx.compose.material.icons.filled.Bedtime
import androidx.compose.material.icons.filled.Block
import androidx.compose.material.icons.filled.Bolt
import androidx.compose.material.icons.filled.Bookmark
import androidx.compose.material.icons.filled.BookmarkBorder
import androidx.compose.material.icons.filled.BookmarkRemove
import androidx.compose.material.icons.filled.CalendarMonth
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Accessibility
import androidx.compose.material.icons.filled.ChildCare
import androidx.compose.material.icons.filled.ClosedCaption
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.DarkMode
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Dns
import androidx.compose.material.icons.filled.Eco
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.EditNote
import androidx.compose.material.icons.filled.Error
import androidx.compose.material.icons.filled.EventRepeat
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.FastForward
import androidx.compose.material.icons.filled.Forward10
import androidx.compose.material.icons.filled.GridView
import androidx.compose.material.icons.filled.Group
import androidx.compose.material.icons.filled.History
import androidx.compose.material.icons.filled.Home
import androidx.compose.material.icons.filled.HourglassBottom
import androidx.compose.material.icons.filled.Inbox
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.Language
import androidx.compose.material.icons.filled.LocalFireDepartment
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.LockOpen
import androidx.compose.material.icons.filled.Mic
import androidx.compose.material.icons.filled.OndemandVideo
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.People
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.PersonAdd
import androidx.compose.material.icons.filled.PersonRemove
import androidx.compose.material.icons.filled.Pets
import androidx.compose.material.icons.filled.PhoneIphone
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.PriorityHigh
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Replay10
import androidx.compose.material.icons.filled.Schedule
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.SentimentVerySatisfied
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.SkipNext
import androidx.compose.material.icons.filled.SportsEsports
import androidx.compose.material.icons.filled.Star
import androidx.compose.material.icons.filled.Visibility
import androidx.compose.material.icons.filled.VisibilityOff
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material.icons.filled.WbSunny
import androidx.compose.material.icons.filled.WifiOff
import androidx.compose.material.icons.outlined.AccountCircle
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.People
import androidx.compose.material.icons.outlined.ThumbUp
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.sp
import androidx.tv.material3.Icon
import androidx.tv.material3.Text

/**
 * The tvOS app names its glyphs with SF Symbols, and stores those names (a profile's avatar, for
 * one). SF Symbols can't ship on Android, so each name maps to the closest Material icon — or,
 * where Material has nothing (a teddy bear, a sleeping cat), to an emoji drawn as a one-colour
 * silhouette, which reads the same as a filled SF Symbol.
 */
private val vectors: Map<String, ImageVector> = mapOf(
    // Avatars
    "person.fill" to Icons.Filled.Person,
    "person.crop.circle.fill" to Icons.Filled.AccountCircle,
    "face.smiling.fill" to Icons.Filled.SentimentVerySatisfied,
    "star.fill" to Icons.Filled.Star,
    "bolt.fill" to Icons.Filled.Bolt,
    "leaf.fill" to Icons.Filled.Eco,
    "flame.fill" to Icons.Filled.LocalFireDepartment,
    "moon.fill" to Icons.Filled.DarkMode,
    "pawprint.fill" to Icons.Filled.Pets,
    "gamecontroller.fill" to Icons.Filled.SportsEsports,
    "sun.max.fill" to Icons.Filled.WbSunny,
    "heart.fill" to Icons.Filled.Favorite,
    // Tabs and menus
    "person.crop.circle" to Icons.Outlined.AccountCircle,
    "house.fill" to Icons.Filled.Home,
    "person.2.fill" to Icons.Filled.People,
    "person.2" to Icons.Outlined.People,
    "magnifyingglass" to Icons.Filled.Search,
    "bookmark.fill" to Icons.Filled.Bookmark,
    "bookmark" to Icons.Filled.BookmarkBorder,
    "bookmark.slash" to Icons.Filled.BookmarkRemove,
    "hand.thumbsup.fill" to Icons.Filled.ThumbUp,
    "hand.thumbsup" to Icons.Outlined.ThumbUp,
    "clock.arrow.circlepath" to Icons.Filled.History,
    "gearshape.fill" to Icons.Filled.Settings,
    "sparkles" to Icons.Filled.AutoAwesome,
    "wand.and.stars" to Icons.Filled.AutoFixHigh,
    "clock" to Icons.Filled.Schedule,
    "calendar" to Icons.Filled.CalendarMonth,
    "calendar.badge.clock" to Icons.Filled.EventRepeat,
    "server.rack" to Icons.Filled.Dns,
    "play.rectangle" to Icons.Filled.OndemandVideo,
    "arrow.down.circle" to Icons.Filled.ArrowCircleDown,
    "captions.bubble" to Icons.Filled.ClosedCaption,
    "forward.end.alt" to Icons.Filled.FastForward,
    "forward.end.alt.fill" to Icons.Filled.SkipNext,
    "iphone" to Icons.Filled.PhoneIphone,
    "arrow.triangle.2.circlepath" to Icons.Filled.Sync,
    "lock.shield" to Icons.Filled.AdminPanelSettings,
    "nosign" to Icons.Filled.Block,
    "info.circle" to Icons.Filled.Info,
    "square.grid.2x2" to Icons.Filled.GridView,
    // Actions
    "person.badge.plus" to Icons.Filled.PersonAdd,
    "person.badge.minus" to Icons.Filled.PersonRemove,
    "figure.child" to Icons.Filled.Accessibility,
    "figure.child.circle" to Icons.Filled.ChildCare,
    "figure.child.circle.fill" to Icons.Filled.ChildCare,
    "trash" to Icons.Filled.Delete,
    "eye.slash" to Icons.Filled.VisibilityOff,
    "eye" to Icons.Filled.Visibility,
    "arrow.uturn.backward" to Icons.AutoMirrored.Filled.Undo,
    "checkmark" to Icons.Filled.Check,
    "checkmark.circle" to Icons.Outlined.CheckCircle,
    "checkmark.circle.fill" to Icons.Filled.CheckCircle,
    "xmark" to Icons.Filled.Close,
    "xmark.octagon.fill" to Icons.Filled.Error,
    "plus" to Icons.Filled.Add,
    "plus.circle" to Icons.Filled.Add,
    "minus.circle" to Icons.Filled.Delete,
    "pencil" to Icons.Filled.Edit,
    "square.and.pencil" to Icons.Filled.EditNote,
    "lock" to Icons.Filled.Lock,
    "lock.fill" to Icons.Filled.Lock,
    "lock.open" to Icons.Filled.LockOpen,
    "hourglass" to Icons.Filled.HourglassBottom,
    "moon.zzz.fill" to Icons.Filled.Bedtime,
    "exclamationmark.triangle" to Icons.Filled.Warning,
    "exclamationmark.triangle.fill" to Icons.Filled.Warning,
    "exclamationmark" to Icons.Filled.PriorityHigh,
    "play.fill" to Icons.Filled.PlayArrow,
    "pause.fill" to Icons.Filled.Pause,
    "goforward" to Icons.Filled.Forward10,
    "gobackward" to Icons.Filled.Replay10,
    "arrow.down" to Icons.Filled.ArrowDownward,
    "arrow.clockwise" to Icons.Filled.Refresh,
    "tray" to Icons.Filled.Inbox,
    "wifi.exclamationmark" to Icons.Filled.WifiOff,
    "globe" to Icons.Filled.Language,
    "delete.left" to Icons.AutoMirrored.Filled.Backspace,
    "chevron.right" to Icons.AutoMirrored.Filled.KeyboardArrowRight,
    "chevron.left" to Icons.AutoMirrored.Filled.KeyboardArrowLeft,
    "speaker.wave.2" to Icons.AutoMirrored.Filled.VolumeUp,
    "textformat.size" to Icons.Filled.FormatSize,
    "gauge" to Icons.Filled.Speed,
    "film" to Icons.Filled.Movie,
    "tv" to Icons.Filled.LiveTv,
    "photo" to Icons.Filled.Image,
    "timer" to Icons.Filled.Timer,
    "plusminus" to Icons.Filled.Tune,
    "mic.fill" to Icons.Filled.Mic,
    "person.3" to Icons.Filled.Group,
)

private val emoji: Map<String, String> = mapOf(
    "teddybear.fill" to "🧸",
    "balloon.fill" to "🎈",
    "fish.fill" to "🐟",
    "bird.fill" to "🐦",
    "dog.fill" to "🐕",
    "cat.fill" to "🐈",
    "hare.fill" to "🐇",
    "tortoise.fill" to "🐢",
)

/** Draws an SF Symbol name at [size] in [color]. */
@Composable
fun Symbol(name: String, size: Dp, color: Color, modifier: Modifier = Modifier) {
    if (name.isEmpty()) {
        Box(modifier.size(size))
        return
    }
    val vector = vectors[name]
    if (vector != null) {
        Icon(vector, contentDescription = null, tint = color, modifier = modifier.size(size))
        return
    }
    val glyph = emoji[name] ?: "•"
    val fontSize = with(LocalDensity.current) { (size * 0.86f).toSp() }
    Box(modifier.size(size), contentAlignment = Alignment.Center) {
        Text(
            glyph,
            fontSize = fontSize,
            lineHeight = fontSize,
            textAlign = TextAlign.Center,
            modifier = Modifier
                // Paint the emoji's shape in one colour: a silhouette, like a filled SF Symbol.
                .graphicsLayer(compositingStrategy = CompositingStrategy.Offscreen)
                .drawWithContent {
                    drawContent()
                    drawRect(color, blendMode = BlendMode.SrcIn)
                },
        )
    }
}

