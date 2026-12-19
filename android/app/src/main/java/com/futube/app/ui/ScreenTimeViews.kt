package com.futube.app.ui

import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.scale
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.tv.material3.Text
import com.futube.app.data.ScreenTime
import kotlinx.coroutines.android.awaitFrame

/** Always-visible countdown pill for kids profiles with a daily budget. Counts only during playback. */
@Composable
fun ScreenTimePill(screenTime: ScreenTime) {
    if (!screenTime.isTracked) return
    val exhausted = screenTime.isExhausted
    val low = screenTime.remainingSeconds <= 300
    Row(
        Modifier
            .shadow(6.pt, CircleShape)
            .clip(CircleShape)
            .background(
                when {
                    exhausted -> Color(0xE6FF3B30)
                    low -> Color(0xE6FF9500)
                    else -> Color.Black.copy(alpha = 0.65f)
                },
            )
            .border(1.pt, Color.White.copy(alpha = 0.25f), CircleShape)
            .padding(horizontal = 20.pt, vertical = 12.pt),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.pt),
    ) {
        Symbol(if (exhausted) "moon.zzz.fill" else "hourglass", 26.pt, Color.White)
        Text(
            if (exhausted) "Time's up" else screenTime.remainingText,
            fontSize = 24.ptSp, fontWeight = FontWeight.Bold, color = Color.White,
            style = androidx.compose.ui.text.TextStyle(fontFeatureSettings = "tnum"),
        )
    }
}

private val animals = listOf(
    "dog.fill" to "The dog",
    "cat.fill" to "The cat",
    "hare.fill" to "The bunny",
    "bird.fill" to "The bird",
    "teddybear.fill" to "Teddy",
    "tortoise.fill" to "The tortoise",
)

/** Shown when the daily budget runs out: a sleeping animal, picked at random. */
@Composable
fun SleepingAnimalView(onClose: (() -> Unit)? = null) {
    val (symbol, name) = remember { animals.random() }
    val breathe by rememberInfiniteTransition(label = "breathe").animateFloat(
        0f, 1f, infiniteRepeatable(tween(2200), RepeatMode.Reverse), label = "breathe",
    )
    Box(
        Modifier.fillMaxSize().background(Brush.verticalGradient(listOf(Color(0xFF171A38), Color.Black))),
        contentAlignment = Alignment.Center,
    ) {
        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(34.pt)) {
            Box(Modifier.padding(bottom = 10.pt)) {
                Symbol(symbol, 230.pt, Color.White.copy(alpha = 0.92f), Modifier.scale(0.98f + 0.06f * breathe))
                Row(
                    Modifier.align(Alignment.TopEnd).offset(x = 130.pt, y = (-30).pt).alpha(0.45f + 0.55f * breathe),
                    verticalAlignment = Alignment.Top,
                    horizontalArrangement = Arrangement.spacedBy(6.pt),
                ) {
                    val z = Color.White.copy(alpha = 0.75f)
                    Text("z", fontSize = 34.ptSp, fontWeight = FontWeight.Bold, color = z)
                    Text("z", fontSize = 46.ptSp, fontWeight = FontWeight.Bold, color = z, modifier = Modifier.offset(y = (-18).pt))
                    Text("z", fontSize = 60.ptSp, fontWeight = FontWeight.Bold, color = z, modifier = Modifier.offset(y = (-42).pt))
                }
            }
            Text("Time's up for today", fontSize = 52.ptSp, fontWeight = FontWeight.Bold, color = Color.White)
            Text(
                "$name has gone to sleep — and so has fTube.\nAsk a grown-up if you need more time.",
                fontSize = TvFont.title3.ptSp, color = FColors.secondary, textAlign = TextAlign.Center,
                modifier = Modifier.widthIn(max = 820.pt),
            )
            if (onClose != null) {
                val ok = remember { FocusRequester() }
                CardButton("OK", onClick = onClose, modifier = Modifier.padding(top = 12.pt).focusRequester(ok))
                LaunchedEffect(Unit) { awaitFrame(); runCatching { ok.requestFocus() } }
            }
        }
    }
}
