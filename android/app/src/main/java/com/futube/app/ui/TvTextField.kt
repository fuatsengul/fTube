package com.futube.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextOverflow
import androidx.tv.material3.Text
import kotlinx.coroutines.android.awaitFrame

/**
 * A text field that behaves on a TV, drawn like the tvOS one (a soft platter that turns white
 * when focused). Moving focus onto it does NOT open the keyboard — a plain TextField does, which
 * traps D-pad users scrolling past it. Click to edit; the keyboard's action key or moving focus
 * away ends editing.
 */
@Composable
fun TvTextField(
    value: String,
    onValueChange: (String) -> Unit,
    placeholder: String,
    modifier: Modifier = Modifier,
    onSubmit: () -> Unit = {},
    fontSize: Int = TvFont.headline,
    /** Shown as dots (a password). */
    secret: Boolean = false,
    keyboardOptions: KeyboardOptions = KeyboardOptions.Default,
) {
    var editing by remember { mutableStateOf(false) }
    var returnFocus by remember { mutableStateOf(false) }
    val field = remember { FocusRequester() }
    val display = remember { FocusRequester() }
    val shape = RoundedCornerShape(14.pt)

    fun finish(submit: Boolean) {
        editing = false
        returnFocus = true
        if (submit) onSubmit()
    }

    if (editing) {
        var focused by remember { mutableStateOf(false) }
        // Cursor at the end, so the remote's keyboard adds to what's there.
        var text by remember { mutableStateOf(TextFieldValue(value, TextRange(value.length))) }
        Box(
            modifier.clip(shape).background(Color.White).padding(horizontal = 26.pt, vertical = 18.pt),
            contentAlignment = Alignment.CenterStart,
        ) {
            BasicTextField(
                value = text,
                onValueChange = {
                    text = it
                    if (it.text != value) onValueChange(it.text)
                },
                singleLine = true,
                textStyle = TextStyle(color = Color.Black, fontSize = fontSize.ptSp),
                cursorBrush = SolidColor(Color.Black),
                visualTransformation = if (secret) PasswordVisualTransformation() else VisualTransformation.None,
                keyboardOptions = keyboardOptions,
                keyboardActions = KeyboardActions(onAny = { finish(submit = true) }),
                modifier = Modifier
                    .fillMaxWidth()
                    .focusRequester(field)
                    .onFocusChanged {
                        if (focused && !it.isFocused) editing = false
                        focused = it.isFocused
                    },
            )
        }
        LaunchedEffect(Unit) {
            awaitFrame()
            runCatching { field.requestFocus() }
        }
    } else {
        FocusBox(onClick = { editing = true }, modifier = modifier.focusRequester(display), focusedScale = 1.02f) { focused ->
            Box(
                Modifier
                    .fillMaxWidth()
                    .clip(shape)
                    .background(if (focused) Color.White else Color.White.copy(alpha = 0.10f))
                    .padding(horizontal = 26.pt, vertical = 18.pt),
                contentAlignment = Alignment.CenterStart,
            ) {
                Text(
                    if (value.isEmpty()) placeholder else if (secret) "•".repeat(value.length) else value,
                    fontSize = fontSize.ptSp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    color = when {
                        value.isEmpty() -> if (focused) Color.Black.copy(alpha = 0.4f) else Color.White.copy(alpha = 0.4f)
                        focused -> Color.Black
                        else -> Color.White
                    },
                )
            }
        }
        LaunchedEffect(returnFocus) {
            if (returnFocus) {
                awaitFrame()
                runCatching { display.requestFocus() }
                returnFocus = false
            }
        }
    }
}
