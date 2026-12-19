package com.futube.app.ui

import android.view.KeyEvent as AndroidKeyEvent
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.key
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.tv.material3.Text
import com.futube.app.AppContainer
import com.futube.app.data.Profile
import kotlinx.coroutines.android.awaitFrame
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

val Profile.color: Color get() = FColors.palette(colorIndex)

/** The dark backdrop of the profile screens. */
val PickerBackdrop = Brush.verticalGradient(listOf(Color(0xFF1A1A1A), Color.Black))

/** A PIN request: how to check the entered code, and what to do once it's accepted. */
class PinPrompt(val title: String, val subtitle: String, val verify: (String) -> Boolean, val onSuccess: () -> Unit)

/**
 * "Who's watching?" (tvOS `ProfilePickerView`) — circular avatars, with an editing mode for
 * renaming, restyling, adding and removing profiles.
 */
@Composable
fun ProfilePicker(c: AppContainer, autoFocus: Boolean = true, onChosen: (() -> Unit)? = null) {
    val profiles = c.profiles
    var isEditing by remember { mutableStateOf(false) }
    var editing by remember { mutableStateOf<Profile?>(null) }
    var creating by remember { mutableStateOf<Profile?>(null) }
    var pinPrompt by remember { mutableStateOf<PinPrompt?>(null) }
    // Re-read the list whenever an editor closes.
    var revision by remember { mutableIntStateOf(0) }

    fun proceed(profile: Profile) {
        if (isEditing) editing = profile else { profiles.select(profile); onChosen?.invoke() }
    }

    fun choose(profile: Profile) {
        if (!profiles.hasPin(profile)) return proceed(profile)
        pinPrompt = PinPrompt(
            title = profile.name,
            subtitle = if (isEditing) "Enter this profile's PIN to edit it." else "Enter this profile's PIN.",
            verify = { profiles.verify(it, profile) },
        ) { proceed(profile) }
    }

    val first = remember { FocusRequester() }
    Box(Modifier.fillMaxSize().background(PickerBackdrop)) {
        Column(Modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally) {
            // tvOS: 70 inside the 60 pt safe area.
            VSpace(130)
            FTubeLogo(44)
            VSpace(40)
            Text(
                if (isEditing) "Manage Profiles" else "Who’s watching?",
                fontSize = 46.ptSp, fontWeight = FontWeight.SemiBold, color = Color.White,
            )
            Spacer(Modifier.weight(1f))
            key(revision) {
                Row(horizontalArrangement = Arrangement.spacedBy(50.pt), modifier = Modifier.padding(vertical = 50.pt)) {
                    val list = profiles.profiles
                    val initial = list.indexOfFirst { it.id == profiles.current?.id }.coerceAtLeast(0)
                    list.forEachIndexed { i, profile ->
                        ProfileAvatarButton(
                            profile, isEditing,
                            modifier = if (i == initial) Modifier.focusRequester(first) else Modifier,
                        ) { choose(profile) }
                    }
                    if (isEditing && profiles.canAddProfile) {
                        AddProfileButton {
                            val used = profiles.profiles.map { it.colorIndex }.toSet()
                            val color = (0 until Profile.PALETTE_SIZE).firstOrNull { it !in used } ?: profiles.profiles.size
                            creating = Profile(name = "", kind = Profile.Kind.ADULT, colorIndex = color, symbol = "person.fill")
                        }
                    }
                }
            }
            Spacer(Modifier.weight(1f))
            CardButton(
                if (isEditing) "Done" else "Manage Profiles",
                symbol = if (isEditing) "checkmark" else "square.and.pencil",
                onClick = { isEditing = !isEditing },
                horizontalPadding = 26, verticalPadding = 12,
            )
            VSpace(130)
        }
    }
    if (autoFocus) LaunchedEffect(Unit) { awaitFrame(); runCatching { first.requestFocus() } }

    editing?.let { profile ->
        ProfileEditor(c, profile, isNew = false) { editing = null; revision++ }
    }
    creating?.let { profile ->
        ProfileEditor(c, profile, isNew = true) { creating = null; revision++ }
    }
    pinPrompt?.let { prompt ->
        PinEntry(prompt.title, prompt.subtitle, onDismiss = { pinPrompt = null }) { entered ->
            if (!prompt.verify(entered)) return@PinEntry false
            pinPrompt = null
            prompt.onSuccess()
            true
        }
    }
}

/** A circular profile avatar: gradient fill, white symbol, optional badge on its lower edge. */
@Composable
fun ProfileAvatar(profile: Profile, diameter: Int, ring: Dp? = null, badge: (@Composable () -> Unit)? = null, elevated: Boolean = false) {
    Box(contentAlignment = Alignment.BottomCenter) {
        Box(
            Modifier
                .size(diameter.pt)
                .shadow(if (elevated) 24.pt else 10.pt, CircleShape, clip = false)
                .clip(CircleShape)
                .background(Brush.linearGradient(listOf(profile.color, profile.color.copy(alpha = 0.55f))))
                .then(if (ring != null) Modifier.border(ring, Color.White, CircleShape) else Modifier),
            contentAlignment = Alignment.Center,
        ) { Symbol(profile.symbol, (diameter * 0.5).pt, Color.White) }
        if (badge != null) Box(Modifier.offset(y = 14.pt)) { badge() }
    }
}

@Composable
private fun ProfileAvatarButton(profile: Profile, isEditing: Boolean, modifier: Modifier = Modifier, diameter: Int = 220, onClick: () -> Unit) {
    FocusBox(onClick = onClick, modifier = modifier, focusedScale = 1.10f) { focused ->
        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(20.pt)) {
            ProfileAvatar(
                profile, diameter,
                ring = if (focused) 6.pt else null,
                elevated = focused,
                badge = when {
                    isEditing -> ({ CapsuleBadge { Symbol("pencil", 22.pt, Color.White) } })
                    profile.isChild -> ({ KidsBadge() })
                    else -> null
                },
            )
            Text(
                profile.name.ifEmpty { "Unnamed" },
                fontSize = TvFont.title3.ptSp,
                fontWeight = if (focused) FontWeight.SemiBold else FontWeight.Normal,
                color = if (focused) Color.White else Color.White.copy(alpha = 0.6f),
                maxLines = 1, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center,
                modifier = Modifier.width((diameter + 30).pt),
            )
        }
    }
}

@Composable
fun KidsBadge() = CapsuleBadge { Text("KIDS", fontSize = 18.ptSp, fontWeight = FontWeight.Black, color = Color.White) }

/** Dashed "add profile" tile shown while editing. */
@Composable
private fun AddProfileButton(diameter: Int = 220, onClick: () -> Unit) {
    FocusBox(onClick = onClick, focusedScale = 1.10f) { focused ->
        val tint = if (focused) Color.White else Color.White.copy(alpha = 0.5f)
        val width = if (focused) 6f else 4f
        val scale = LocalPointScale.current
        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(22.pt)) {
            Box(
                Modifier.size(diameter.pt).drawBehind {
                    val px = width * scale * density
                    drawCircle(
                        tint, radius = size.minDimension / 2 - px / 2,
                        style = Stroke(px, pathEffect = PathEffect.dashPathEffect(floatArrayOf(14 * scale * density, 10 * scale * density))),
                    )
                },
                contentAlignment = Alignment.Center,
            ) { Symbol("plus", (diameter * 0.34).pt, tint) }
            Text(
                "Add Profile", fontSize = TvFont.title3.ptSp, color = if (focused) Color.White else Color.White.copy(alpha = 0.6f),
                textAlign = TextAlign.Center, modifier = Modifier.width((diameter + 30).pt),
            )
        }
    }
}

/**
 * Create or edit a profile (tvOS `ProfileEditorView`): a live avatar preview on the left and
 * large, directly selectable chips on the right.
 */
@Composable
fun ProfileEditor(c: AppContainer, profile: Profile, isNew: Boolean, onDismiss: () -> Unit) {
    val profiles = c.profiles
    var draft by remember { mutableStateOf(profile) }
    var settingPin by remember { mutableStateOf(false) }
    var pinRevision by remember { mutableIntStateOf(0) }
    val symbols = if (draft.isChild) Profile.childSymbols else Profile.adultSymbols
    val canSave = draft.name.isNotBlank()
    val hasPin = remember(pinRevision) { profiles.hasPin(draft) }

    FullScreenLayer(onDismiss = onDismiss) {
        val firstField = remember { FocusRequester() }
        Box(Modifier.fillMaxSize().background(PickerBackdrop)) {
            Row(
                Modifier.fillMaxSize().padding(horizontal = 90.pt),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(90.pt),
            ) {
                // Preview
                Column(
                    Modifier.width(320.pt),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(26.pt),
                ) {
                    ProfileAvatar(draft, 260, elevated = true, badge = if (draft.isChild) ({ KidsBadge() }) else null)
                    Text(
                        draft.name.ifEmpty { "Unnamed" }, fontSize = TvFont.title2.ptSp, fontWeight = FontWeight.SemiBold,
                        color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center,
                        modifier = Modifier.width(300.pt),
                    )
                    Text(if (isNew) "New profile" else "Editing profile", fontSize = TvFont.callout.ptSp, color = FColors.secondary)
                }
                Column(
                    Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(vertical = 40.pt),
                    verticalArrangement = Arrangement.spacedBy(40.pt),
                ) {
                    Field("Name") {
                        TvTextField(
                            draft.name, { draft = draft.copy(name = it) }, "Profile name",
                            modifier = Modifier.widthIn(max = 620.pt).focusRequester(firstField),
                        )
                    }
                    Field("Type") {
                        Row(horizontalArrangement = Arrangement.spacedBy(18.pt)) {
                            for ((kind, title, icon) in listOf(
                                Triple(Profile.Kind.ADULT, "Adult", "person.fill"),
                                Triple(Profile.Kind.CHILD, "Kids", "figure.child"),
                            )) {
                                SelectableChip(draft.kind == kind, onClick = {
                                    val next = if (kind == Profile.Kind.CHILD) Profile.childSymbols else Profile.adultSymbols
                                    draft = draft.copy(kind = kind, symbol = if (draft.symbol in next) draft.symbol else next[0])
                                }) { tint -> ChipLabel(title, icon, tint) }
                            }
                        }
                        if (draft.isChild) {
                            Caption("Kids profiles see only approved channels, can search within them, hide Options, and need the PIN to exit.")
                        }
                    }
                    Field("Colour") {
                        Row(horizontalArrangement = Arrangement.spacedBy(20.pt)) {
                            for (index in 0 until Profile.PALETTE_SIZE) {
                                SelectableChip(draft.colorIndex == index, circle = true, onClick = { draft = draft.copy(colorIndex = index) }) {
                                    Box(Modifier.padding(6.pt).size(66.pt).clip(CircleShape).background(FColors.palette(index)))
                                }
                            }
                        }
                    }
                    Field("Avatar") {
                        Row(
                            Modifier.horizontalScroll(rememberScrollState()).padding(vertical = 8.pt),
                            horizontalArrangement = Arrangement.spacedBy(20.pt),
                        ) {
                            for (symbol in symbols) {
                                SelectableChip(draft.symbol == symbol, circle = true, onClick = { draft = draft.copy(symbol = symbol) }) { tint ->
                                    Box(Modifier.padding(6.pt).size(66.pt), contentAlignment = Alignment.Center) { Symbol(symbol, 40.pt, tint) }
                                }
                            }
                        }
                    }
                    Field("PIN") {
                        Row(horizontalArrangement = Arrangement.spacedBy(18.pt)) {
                            SelectableChip(hasPin, onClick = { settingPin = true }) { tint -> ChipLabel(if (hasPin) "Change PIN" else "Set PIN", "lock", tint) }
                            if (hasPin) {
                                SelectableChip(false, onClick = { profiles.setPin(null, draft); pinRevision++ }) { tint ->
                                    ChipLabel("Remove", "lock.open", tint)
                                }
                            }
                        }
                        Caption(
                            if (hasPin) "This profile asks for its PIN before it can be opened or edited."
                            else "Without a PIN, anyone can open this profile.",
                        )
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(20.pt), modifier = Modifier.padding(top = 10.pt)) {
                        CardButton(if (isNew) "Create" else "Save", symbol = "checkmark", enabled = canSave, onClick = {
                            val saved = draft.copy(name = draft.name.trim())
                            if (isNew) profiles.add(saved) else profiles.update(saved)
                            onDismiss()
                        })
                        CardButton("Cancel", onClick = onDismiss)
                        if (!isNew && profiles.profiles.size > 1) {
                            CardButton("Delete", symbol = "trash", destructive = true, onClick = {
                                profiles.delete(draft, c.library)
                                onDismiss()
                            })
                        }
                    }
                }
            }
        }
        LaunchedEffect(Unit) { awaitFrame(); runCatching { firstField.requestFocus() } }

        if (settingPin) {
            PinEntry(
                "Set a PIN for ${draft.name.ifEmpty { "this profile" }}",
                "You'll need it to open or edit this profile.",
                onDismiss = { settingPin = false },
            ) { entered ->
                profiles.setPin(entered, draft)
                pinRevision++
                settingPin = false
                true
            }
        }
    }
}

@Composable
private fun Field(label: String, content: @Composable () -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(12.pt)) {
        Text(label.uppercase(), fontSize = TvFont.caption.ptSp, fontWeight = FontWeight.Bold, color = FColors.secondary, letterSpacing = (1.5 * 0.5).ptSp)
        content()
    }
}

@Composable
private fun Caption(text: String) =
    Text(text, fontSize = TvFont.caption.ptSp, color = FColors.secondary, modifier = Modifier.widthIn(max = 620.pt))

@Composable
private fun ChipLabel(title: String, symbol: String, tint: Color) {
    Row(
        Modifier.padding(horizontal = 30.pt, vertical = 16.pt),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(14.pt),
    ) {
        Symbol(symbol, 34.pt, tint)
        Text(title, fontSize = TvFont.title3.ptSp, fontWeight = FontWeight.Medium, color = tint)
    }
}

/** A chip that shows selection with a filled background and focus with a white ring. */
@Composable
fun SelectableChip(
    isSelected: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    circle: Boolean = false,
    content: @Composable (tint: Color) -> Unit,
) {
    FocusBox(onClick = onClick, modifier = modifier, focusedScale = 1.08f) { focused ->
        val shape = if (circle) CircleShape else RoundedCornerShape(percent = 50)
        Box(
            Modifier
                .clip(shape)
                .background(if (isSelected) Color.White else Color.White.copy(alpha = 0.12f))
                .then(if (focused) Modifier.border(5.pt, Color.White, shape) else Modifier),
        ) { content(if (isSelected) Color.Black else Color.White) }
    }
}

/**
 * Four-digit PIN entry (tvOS `PINEntryView`). [onSubmit] returns true when the PIN is accepted.
 * Digits come from an on-screen row — Android TV remotes rarely have number keys — or from the
 * number keys, where there are some.
 */
@Composable
fun PinEntry(title: String, subtitle: String = "", onDismiss: () -> Unit, onSubmit: (String) -> Boolean) {
    var digits by remember { mutableStateOf("") }
    var wrong by remember { mutableStateOf(false) }
    val shake = remember { Animatable(0f) }
    val scope = rememberCoroutineScope()

    fun type(d: Char) {
        if (digits.length >= 4) return
        digits += d
        if (digits.length == 4) {
            if (onSubmit(digits)) return
            wrong = true
            digits = ""
            scope.launch {
                repeat(3) { shake.animateTo(-12f, tween(40)); shake.animateTo(12f, tween(40)) }
                shake.animateTo(0f, tween(40))
                delay(1000)
                wrong = false
            }
        }
    }

    FullScreenLayer(onDismiss = onDismiss) {
        val firstKey = remember { FocusRequester() }
        Column(
            Modifier
                .fillMaxSize()
                .background(Color.Black.copy(alpha = 0.92f))
                .onPreviewKeyEvent { e ->
                    val code = e.nativeKeyEvent.keyCode
                    val digit = when (code) {
                        in AndroidKeyEvent.KEYCODE_0..AndroidKeyEvent.KEYCODE_9 -> '0' + (code - AndroidKeyEvent.KEYCODE_0)
                        in AndroidKeyEvent.KEYCODE_NUMPAD_0..AndroidKeyEvent.KEYCODE_NUMPAD_9 -> '0' + (code - AndroidKeyEvent.KEYCODE_NUMPAD_0)
                        else -> null
                    }
                    if (digit != null && e.type == KeyEventType.KeyDown) type(digit)
                    if (code == AndroidKeyEvent.KEYCODE_DEL && e.type == KeyEventType.KeyDown) digits = digits.dropLast(1)
                    digit != null || code == AndroidKeyEvent.KEYCODE_DEL
                }
                .padding(60.pt),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(28.pt, Alignment.CenterVertically),
        ) {
            Symbol("lock.fill", 54.pt, FColors.secondary)
            Text(title, fontSize = TvFont.title2.ptSp, fontWeight = FontWeight.SemiBold, color = Color.White, textAlign = TextAlign.Center)
            if (subtitle.isNotEmpty()) Text(subtitle, fontSize = TvFont.body.ptSp, color = FColors.secondary, textAlign = TextAlign.Center)
            Row(Modifier.offset(x = shake.value.pt), horizontalArrangement = Arrangement.spacedBy(22.pt)) {
                for (i in 0 until 4) {
                    Box(
                        Modifier
                            .size(30.pt)
                            .clip(CircleShape)
                            .background(if (i < digits.length) Color.White else Color.Transparent)
                            .border(3.pt, Color.White.copy(alpha = 0.4f), CircleShape),
                    )
                }
            }
            Row(horizontalArrangement = Arrangement.spacedBy(12.pt)) {
                for ((i, d) in "1234567890".withIndex()) {
                    PadKey(d.toString(), if (i == 0) Modifier.focusRequester(firstKey) else Modifier) { type(d) }
                }
                PadKey(null, symbol = "delete.left") { digits = digits.dropLast(1) }
            }
            Text(
                if (wrong) "Incorrect PIN" else " ",
                fontSize = TvFont.callout.ptSp, color = FColors.systemRed,
            )
            CardButton("Cancel", onClick = onDismiss)
        }
        LaunchedEffect(Unit) { awaitFrame(); runCatching { firstKey.requestFocus() } }
    }
}

@Composable
private fun PadKey(label: String?, modifier: Modifier = Modifier, symbol: String? = null, onClick: () -> Unit) {
    FocusBox(onClick = onClick, modifier = modifier, focusedScale = 1.12f) { focused ->
        val tint = if (focused) Color.Black else Color.White
        Box(
            Modifier
                .size(84.pt)
                .clip(RoundedCornerShape(16.pt))
                .background(if (focused) Color.White else Color.White.copy(alpha = 0.12f)),
            contentAlignment = Alignment.Center,
        ) {
            if (label != null) Text(label, fontSize = TvFont.headline.ptSp, fontWeight = FontWeight.Medium, color = tint)
            else if (symbol != null) Symbol(symbol, 36.pt, tint)
        }
    }
}

