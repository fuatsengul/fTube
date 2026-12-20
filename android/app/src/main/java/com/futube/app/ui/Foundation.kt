package com.futube.app.ui

import android.view.KeyEvent as AndroidKeyEvent
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/**
 * tvOS lays out a 1920-point-wide screen. Every size in this app is written in those points and
 * scaled to the TV's real width, so the layout matches the Apple TV app exactly whatever the
 * density (the TCL renders 1920×1080 at 320 dpi, i.e. 960 dp wide: 1 pt = 0.5 dp).
 */
val LocalPointScale = staticCompositionLocalOf { 0.5f }

@Composable
fun ProvidePointScale(content: @Composable () -> Unit) {
    val width = LocalConfiguration.current.screenWidthDp
    CompositionLocalProvider(LocalPointScale provides width / 1920f, content = content)
}

/** A tvOS point as a Dp. */
val Int.pt: Dp @Composable get() = (this * LocalPointScale.current).dp
val Double.pt: Dp @Composable get() = (this * LocalPointScale.current).dp
val Float.pt: Dp @Composable get() = (this * LocalPointScale.current).dp

/** A tvOS font size in points, ignoring the system font scale (tvOS has none either). */
val Int.ptSp: TextUnit @Composable get() = (this * LocalPointScale.current / LocalDensity.current.fontScale).sp
val Double.ptSp: TextUnit @Composable get() = (this * LocalPointScale.current / LocalDensity.current.fontScale).sp

/** tvOS Dynamic Type sizes, in points. */
object TvFont {
    const val title1 = 76
    const val title2 = 57
    const val title3 = 48
    const val headline = 38
    const val body = 29
    const val callout = 31
    const val subheadline = 29
    const val footnote = 23
    const val caption = 25
    const val caption2 = 23
}

object FColors {
    val canvas = Color(0xFF0C1018)
    val panel = Color(0xFF202A3A)
    val glass = Color(0xFA131D2C)
    val highlight = Color(0xFFFF8678)
    val selected = Color(0xFF33435B)
    val red = highlight
    val systemRed = Color(0xFFFF453A)
    val orange = Color(0xFFFF9F0A)
    val green = Color(0xFF30D158)
    val secondary = Color(0xFFB4C0D3)
    val white = Color.White

    val backdrop = Brush.linearGradient(
        0f to Color(0xFF101722),
        0.45f to canvas,
        1f to Color(0xFF1F334A),
        start = androidx.compose.ui.geometry.Offset(0f, Float.POSITIVE_INFINITY),
        end = androidx.compose.ui.geometry.Offset(Float.POSITIVE_INFINITY, 0f),
    )

    /** Profile and channel tints, deliberately distinct on a dark background. */
    val palette = listOf(
        Color(0xFFE6382F), // red
        Color(0xFF338CF2), // blue
        Color(0xFFF2A626), // amber
        Color(0xFF4DBF73), // green
        Color(0xFFA659E6), // purple
        Color(0xFFF273A6), // pink
    )

    fun palette(index: Int) = palette[((index % palette.size) + palette.size) % palette.size]
}

fun Modifier.backdrop() = background(FColors.backdrop)

private fun isSelectKey(code: Int) = code == AndroidKeyEvent.KEYCODE_DPAD_CENTER ||
    code == AndroidKeyEvent.KEYCODE_ENTER || code == AndroidKeyEvent.KEYCODE_NUMPAD_ENTER ||
    code == AndroidKeyEvent.KEYCODE_BUTTON_A

/**
 * Click and long-press for the remote. Long-press of OK is the Android TV equivalent of the Siri
 * remote's long click, which opens context menus in the tvOS app. Acts on key-up, and only for a
 * press that started here — so the release of a press that opened this screen can't click it.
 */
fun Modifier.remoteClickable(
    enabled: Boolean = true,
    onLongClick: (() -> Unit)? = null,
    onClick: () -> Unit,
): Modifier = composed {
    val press = remember { PressState() }
    onKeyEvent { event ->
        val native = event.nativeKeyEvent
        if (!enabled || !isSelectKey(native.keyCode)) return@onKeyEvent false
        when (event.type) {
            KeyEventType.KeyDown -> {
                if (native.repeatCount == 0) {
                    press.down = true
                    press.longFired = false
                } else if (press.down && !press.longFired && onLongClick != null &&
                    (native.isLongPress || native.eventTime - native.downTime >= LONG_PRESS_MS)
                ) {
                    press.longFired = true
                    onLongClick()
                }
                true
            }
            KeyEventType.KeyUp -> {
                val wasDown = press.down
                press.down = false
                if (wasDown && !press.longFired && !native.isCanceled) onClick()
                wasDown
            }
            else -> false
        }
    }
}

private class PressState {
    var down = false
    var longFired = false
}

private const val LONG_PRESS_MS = 500L

/**
 * A focusable, clickable box that tells its content whether it's focused, with the tvOS lift: a
 * gentle scale on focus. The content draws its own focus treatment, as the tvOS views do.
 */
@Composable
fun FocusBox(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    onLongClick: (() -> Unit)? = null,
    focusedScale: Float = 1f,
    enabled: Boolean = true,
    onFocus: ((Boolean) -> Unit)? = null,
    content: @Composable BoxScope.(focused: Boolean) -> Unit,
) {
    var focused by remember { mutableStateOf(false) }
    val scale by animateFloatAsState(if (focused) focusedScale else 1f, tween(150), label = "focusScale")
    Box(
        modifier
            .graphicsLayer { scaleX = scale; scaleY = scale }
            .onFocusChanged { focused = it.isFocused; onFocus?.invoke(it.isFocused) }
            .remoteClickable(enabled, onLongClick, onClick)
            .focusable(enabled),
    ) { content(focused) }
}
