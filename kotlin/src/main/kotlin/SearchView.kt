/*
 *  @file kotlin/src/main/kotlin/SearchView.kt
 *  @author Ash Vardanian
 *  @date December 25, 2026
 *  @brief The search screen: a phrase or a photo in the header, and the closest photos below.
 *
 *  It keeps no results of its own. `ContentView` owns the phrase and runs the search, so closing
 *  the screen and coming back shows the same phrase. Until something is typed, all photos are
 *  listed.
 *
 *  A missing text field means a search by photo, which has a fixed title in place of the phrase.
 *  On a wide screen the header and the button take the left half, and the photos the right one.
 */

package com.ashvardanian.dejalens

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
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.res.imageResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/** The photos closest to a phrase or to another photo, or all of them until something is typed. */
@Composable
fun SearchView(
    searchModel: SearchModel,
    library: PhotoLibrary,
    typed: TextFieldState?,
    found: List<Photo>,
    onChoosePhotos: () -> Unit,
    onClose: () -> Unit,
    onReturnToCamera: () -> Unit,
    onOpen: (Photo) -> Unit,
) = BoxWithConstraints(Modifier.fillMaxSize()) {
    val sides = Modifier.windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal))
    // Until something is typed there is nothing to match, so a failed search does not matter either.
    val unsearched = library.photos.takeIf { typed != null && typed.text.isEmpty() }
    val photos = unsearched ?: found
    val results = @Composable { modifier: Modifier ->
        Results(
            searchModel,
            library,
            if (unsearched != null) "Your photos" else "Closest matches",
            modifier,
            headingStart = 14.dp,
            failure = if (unsearched != null) null else searchModel.failure,
            trailing = {
                if (library.access == PhotoLibrary.Access.Limited) {
                    Action("Choose photos", onChoosePhotos, symbol = R.drawable.add_photo)
                }
                if (photos.isNotEmpty()) {
                    val count = photos.size.toString().padStart(2, '0')
                    BasicText(count, Modifier.padding(end = 15.dp), Heading.copy(fontSize = 18.sp))
                }
            },
        ) { PhotoGrid(library, photos, 100.dp, rowHeight = 160.dp, rowGap = 6.dp, Movement.Animated, onOpen) }
    }
    if (maxWidth > maxHeight) {
        Row(sides) {
            Column(Modifier.weight(1f)) {
                Query(typed, Modifier.weight(1f), onClose)
                Controls("Back to camera", onClick = onReturnToCamera)
            }
            Column(Modifier.weight(1f).windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Top))) {
                results(Modifier.weight(1f))
            }
        }
    } else {
        Column {
            Query(typed, Modifier, onClose)
            Column(sides.padding(top = 2.dp).weight(1f)) { results(Modifier.weight(1f)) }
            Controls("Back to camera", onClick = onReturnToCamera)
        }
    }
}

/** The phrase being typed over Ararat, or the name of a search by photo. */
@Composable
private fun Query(typed: TextFieldState?, modifier: Modifier, onClose: () -> Unit) {
    val ararat = ImageBitmap.imageResource(R.drawable.ararat)
    Box(
        modifier.fillMaxWidth()
            .clipToBounds()
            .drawBehind {
                drawArarat(ararat, Size(402f, 150f), DpOffset((-9).dp, (-42).dp), 416.dp, 0.55f)
                drawRect(fade(Color(0x3D1439D3), Color(0x141E3CD4)))
            }
            .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Top)),
    ) {
        BasicText("SEARCH", Modifier.padding(start = 19.dp, top = 5.dp), Label)
        val line = Modifier.padding(start = 20.dp, top = 38.dp, end = 15.dp, bottom = 20.dp).fillMaxWidth()
        if (typed == null) {
            BasicText("Similar photos", line, Phrase)
        } else {
            val focus = remember { FocusRequester() }
            LaunchedEffect(Unit) { if (typed.text.isEmpty()) focus.requestFocus() }
            BasicTextField(
                typed,
                line.focusRequester(focus).semantics { contentDescription = "Phrase" },
                textStyle = Phrase,
                lineLimits = TextFieldLineLimits.SingleLine,
                cursorBrush = SolidColor(Marigold),
                decorator = { field ->
                    Box {
                        if (typed.text.isEmpty()) BasicText("Type a phrase", style = Phrase.copy(Color(0x99FFFFFF)))
                        field()
                    }
                },
            )
        }
        Close(Modifier.align(Alignment.TopEnd), onClose)
    }
}
