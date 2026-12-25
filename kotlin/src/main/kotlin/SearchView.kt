/*
 *  @file kotlin/src/main/kotlin/SearchView.kt
 *  @author Ash Vardanian
 *  @date December 25, 2026
 *  @brief The search screen: a phrase or a photo in the header, and the closest photos below.
 *
 *  It keeps nothing of its own. `ContentState` owns the phrase and runs the search, so closing
 *  the screen and coming back shows the same phrase. Until something is typed, all photos are
 *  listed.
 *
 *  A search by photo has a fixed title in place of the phrase.
 *  On a wide screen the header and the button take the left half, and the photos the right one.
 */

package com.ashvardanian.dejalens

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts.RequestMultiplePermissions
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.res.imageResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.unit.dp

/** The photos closest to a phrase or to another photo, or all of them until something is typed. */
@Composable
fun SearchView(state: ContentState, subject: Subject) = BoxWithConstraints(Modifier.fillMaxSize()) {
    val sides = Modifier.windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal))
    val results = when {
        // Until something is typed there is nothing to match, so a failed search does not matter either.
        subject is Subject.Phrase && subject.typed.text.isEmpty() ->
            Results("Your photos", state.library.photos, failure = null)

        else -> Results("Closest matches", state.found, state.searchModel.failure)
    }
    if (maxWidth > maxHeight) {
        Row(sides) {
            Column(Modifier.weight(1f)) {
                Query(subject, Modifier.weight(1f), state::closeSearch)
                ShutterRow("Back to camera", onClick = state::returnToCamera)
            }
            Column(Modifier.weight(1f).windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Top))) {
                Found(state, results, Modifier.weight(1f))
            }
        }
    } else {
        Column {
            Query(subject, Modifier, state::closeSearch)
            Column(sides.padding(top = 2.dp).weight(1f)) { Found(state, results, Modifier.weight(1f)) }
            ShutterRow("Back to camera", onClick = state::returnToCamera)
        }
    }
}

/** The photos with their count, and a way to share more of them with the app. */
@Composable
private fun Found(state: ContentState, results: Results, modifier: Modifier) {
    // The library notices the choice by itself, once the app is in front again.
    val choosePhotos = rememberLauncherForActivityResult(RequestMultiplePermissions()) {}
    ResultsView(state, results, ResultsLayout.Search, modifier) {
        if (state.library.access == PhotoLibrary.Access.Limited) {
            Action(
                "Choose photos",
                onClick = { choosePhotos.launch(PhotoLibrary.Permissions) },
                symbol = R.drawable.add_photo,
            )
        }
        if (results.photos.isNotEmpty()) {
            val count = results.photos.size.toString().padStart(2, '0')
            BasicText(count, Modifier.padding(end = 15.dp), Styles.Count)
        }
    }
}

/** The phrase being typed over Ararat, or the name of a search by photo. */
@Composable
private fun Query(subject: Subject, modifier: Modifier, onClose: () -> Unit) {
    val ararat = ImageBitmap.imageResource(R.drawable.ararat)
    Box(
        modifier.fillMaxWidth()
            .clipToBounds()
            .drawBehind {
                drawArarat(ararat, Size(402f, 150f), DpOffset((-9).dp, (-42).dp), 416.dp, 0.55f)
                drawRect(fade(Palette.HeaderShades))
            }
            .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Top)),
    ) {
        BasicText("SEARCH", Modifier.padding(start = 19.dp, top = 5.dp), Styles.Label)
        val line = Modifier.padding(start = 20.dp, top = 38.dp, end = 15.dp, bottom = 20.dp).fillMaxWidth()
        when (subject) {
            is Subject.Similar -> BasicText("Similar photos", line, Styles.Phrase)
            is Subject.Phrase -> PhraseField(subject.typed, line)
        }
        CloseButton(Modifier.align(Alignment.TopEnd), onClose)
    }
}

@Composable
private fun PhraseField(typed: TextFieldState, modifier: Modifier) {
    val focus = remember { FocusRequester() }
    LaunchedEffect(Unit) { if (typed.text.isEmpty()) focus.requestFocus() }
    BasicTextField(
        typed,
        modifier.focusRequester(focus).semantics { contentDescription = "Phrase" },
        textStyle = Styles.Phrase,
        lineLimits = TextFieldLineLimits.SingleLine,
        cursorBrush = SolidColor(Palette.Marigold),
        decorator = { field ->
            Box {
                if (typed.text.isEmpty()) BasicText("Type a phrase", style = Styles.Hint)
                field()
            }
        },
    )
}
