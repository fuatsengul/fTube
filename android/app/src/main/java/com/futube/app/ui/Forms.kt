package com.futube.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.tv.material3.Text

/*
 * The tvOS grouped `Form`, as used by every Options page: uppercase section headers, rounded
 * rows that turn white and lift when focused, toggles that read On/Off, pickers that open a list.
 */

private val RowShape @Composable get() = RoundedCornerShape(16.pt)
private val RowFill = Color.White.copy(alpha = 0.10f)

/** A scrolling form page inside a category layout's content area. */
@Composable
fun FormPage(content: @Composable ColumnScope.() -> Unit) {
    Column(
        Modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(top = (TOP_CHROME + 11).pt, end = SAFE_X.pt, bottom = 60.pt),
        verticalArrangement = Arrangement.spacedBy(12.pt),
        content = content,
    )
}

/** A titled group of rows. */
@Composable
fun FormSection(title: String? = null, content: @Composable ColumnScope.() -> Unit) {
    Column(Modifier.fillMaxWidth().padding(bottom = 28.pt), verticalArrangement = Arrangement.spacedBy(12.pt)) {
        if (title != null) {
            Text(
                title.uppercase(), fontSize = TvFont.caption.ptSp, fontWeight = FontWeight.Medium,
                color = Color.White.copy(alpha = 0.35f), modifier = Modifier.padding(start = 20.pt),
            )
        }
        content()
    }
}

/** The focusable row shell: white when focused, with the content tinted to match. */
@Composable
fun FormRow(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    onLongClick: (() -> Unit)? = null,
    content: @Composable RowScope.(tint: Color, focused: Boolean) -> Unit,
) {
    FocusBox(onClick = { if (enabled) onClick() }, onLongClick = onLongClick, modifier = modifier.fillMaxWidth(), focusedScale = 1.02f) { focused ->
        Row(
            Modifier
                .fillMaxWidth()
                .heightIn(min = 66.pt)
                .clip(RowShape)
                .background(if (focused) Color.White else RowFill)
                .padding(horizontal = 20.pt, vertical = 14.pt),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(16.pt),
        ) { content(if (focused) Color.Black else Color.White, focused) }
    }
}

/** A row of text that isn't focusable (`LabeledContent`, a status line). */
@Composable
fun FormInfo(title: String, value: String? = null, symbol: String? = null, tint: Color = Color.White, monospaced: Boolean = false) {
    Row(
        Modifier
            .fillMaxWidth()
            .heightIn(min = 66.pt)
            .clip(RowShape)
            .background(Color.White.copy(alpha = 0.05f))
            .padding(horizontal = 20.pt, vertical = 14.pt),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(16.pt),
    ) {
        if (symbol != null) Symbol(symbol, 32.pt, tint)
        Text(title, fontSize = TvFont.body.ptSp, color = tint, modifier = Modifier.weight(1f), maxLines = 3, overflow = TextOverflow.Ellipsis)
        if (value != null) {
            Text(
                value, fontSize = TvFont.body.ptSp, color = FColors.secondary, maxLines = 2, overflow = TextOverflow.Ellipsis,
                fontFamily = if (monospaced) androidx.compose.ui.text.font.FontFamily.Monospace else null,
            )
        }
    }
}

/** Caption text under a section, as tvOS forms show explanatory footers. */
@Composable
fun FormCaption(text: String) {
    Text(
        text, fontSize = TvFont.caption.ptSp, color = FColors.secondary,
        modifier = Modifier.padding(horizontal = 20.pt),
    )
}

/** A button row: accent-coloured label with a leading symbol. */
@Composable
fun FormButton(title: String, symbol: String? = null, destructive: Boolean = false, enabled: Boolean = true, onClick: () -> Unit) {
    FormRow(onClick, enabled = enabled) { _, focused ->
        val tint = when {
            !enabled -> Color.White.copy(alpha = 0.35f)
            destructive -> if (focused) Color(0xFFD70015) else FColors.systemRed
            else -> if (focused) Color(0xFFC62828) else FColors.red
        }
        if (symbol != null) Symbol(symbol, 32.pt, tint)
        Text(title, fontSize = TvFont.body.ptSp, fontWeight = FontWeight.Medium, color = tint)
    }
}

/** A toggle row: title, optional caption, and On/Off on the trailing edge. */
@Composable
fun FormToggle(title: String, checked: Boolean, detail: String? = null, onChange: (Boolean) -> Unit) {
    FormRow({ onChange(!checked) }) { tint, focused ->
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.pt)) {
            Text(title, fontSize = TvFont.body.ptSp, color = tint)
            if (detail != null) {
                Text(detail, fontSize = TvFont.caption.ptSp, color = if (focused) Color.Black.copy(alpha = 0.55f) else FColors.secondary)
            }
        }
        Text(if (checked) "On" else "Off", fontSize = TvFont.body.ptSp, color = if (focused) Color.Black.copy(alpha = 0.6f) else FColors.secondary)
    }
}

/** A picker row: shows the current choice and opens the list of options. */
@Composable
fun <T> FormPicker(title: String, value: T, options: List<T>, label: (T) -> String, onChange: (T) -> Unit) {
    var open by remember { mutableStateOf(false) }
    FormRow({ open = true }) { tint, focused ->
        Text(title, fontSize = TvFont.body.ptSp, color = tint, modifier = Modifier.weight(1f))
        Text(label(value), fontSize = TvFont.body.ptSp, color = if (focused) Color.Black.copy(alpha = 0.6f) else FColors.secondary)
        Symbol("chevron.right", 26.pt, if (focused) Color.Black.copy(alpha = 0.5f) else FColors.secondary)
    }
    if (open) {
        ChoiceList(title, options.map { label(it) }, options.indexOf(value), onDismiss = { open = false }) { onChange(options[it]) }
    }
}

/** A list of choices with the current one ticked, on a glass platter. */
@Composable
fun ChoiceList(title: String, options: List<String>, selected: Int, onDismiss: () -> Unit, onPick: (Int) -> Unit) {
    val actions = options.mapIndexed { i, text ->
        MenuAction("$i", text, if (i == selected) "checkmark" else "", perform = { onPick(i) })
    }
    ActionMenu(actions, onDismiss, title = title, initial = selected.coerceAtLeast(0))
}

/** Status of a connection test. */
sealed interface TestResult {
    data object Untested : TestResult
    data object Testing : TestResult
    data class Ok(val detail: String) : TestResult
    data class Failed(val detail: String) : TestResult
}

@Composable
fun FormStatus(result: TestResult) {
    when (result) {
        TestResult.Untested -> Unit
        TestResult.Testing -> FormInfo("Testing…", symbol = "hourglass", tint = FColors.secondary)
        is TestResult.Ok -> FormInfo(result.detail, symbol = "checkmark.circle.fill", tint = FColors.green)
        is TestResult.Failed -> FormInfo(result.detail, symbol = "xmark.octagon.fill", tint = FColors.systemRed)
    }
}
