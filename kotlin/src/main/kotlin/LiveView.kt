/*
 *  @file kotlin/src/main/kotlin/LiveView.kt
 *  @author Ash Vardanian
 *  @date December 25, 2026
 *  @brief The camera screen: the live view or a held frame, above the photos closest to it.
 *
 *  The layers, from the back: the live view, the backdrop with the focus marks or the held print,
 *  the name of the app, and the matches with the button. A held frame only covers the live view.
 *  The camera keeps running behind it, so releasing the frame shows the present at once.
 *
 *  One tap holds and two release, so a stray touch does not lose the frame. A screen reader
 *  already spends two taps on pressing a button, so for it a single press releases.
 *
 *  In portrait the distances are measured from the bottom edge, and a taller phone only gets a
 *  taller live view. On a wide screen the view takes the left half and the matches the right one.
 */

package com.ashvardanian.dejalens

import android.text.format.DateFormat
import androidx.camera.compose.CameraXViewfinder
import androidx.compose.animation.Crossfade
import androidx.compose.animation.core.EaseOut
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.dropShadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.shadow.Shadow
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.imageResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LocalLifecycleOwner
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.onEach

/** The live view or the held frame, over the photos closest to it. */
@Composable
fun LiveView(state: ContentState) = BoxWithConstraints(Modifier.fillMaxSize()) {
    val searchModel = state.searchModel
    val compared = searchModel.compared
    val isLive = compared == Compared.Live
    val owner = LocalLifecycleOwner.current
    val view = LocalView.current
    val haptics = LocalHapticFeedback.current
    var camera by remember { mutableStateOf<CameraState>(CameraState.Opening) }
    var button by remember(compared, camera) {
        mutableStateOf(if (camera is CameraState.Open) ButtonState.Ready else ButtonState.Disabled)
    }

    ResumedEffect(state.cover) {
        if (state.cover != Cover.Nothing) return@ResumedEffect
        val opened = camera as? CameraState.Open ?: Camera.open(view.context).also { camera = it }
        if (opened is CameraState.Open) {
            searchModel.follow(opened.camera.frames(owner).onEach { opened.camera.turn(view.display.rotation) })
        }
    }
    LaunchedEffect(button) {
        if (button != ButtonState.Waiting) return@LaunchedEffect
        // A second tap within this time releases the frame.
        delay(360)
        button = ButtonState.Ready
    }

    val isWide = maxWidth > maxHeight
    val half = Modifier.fillMaxHeight().fillMaxWidth(0.5f)
    val bottom = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
    // An upright 3:4 frame fills the height of the live view, and the print, 282 by 293, shows the same width of it.
    val zoom = if (isWide) 1f else maxOf(1f, (maxHeight - bottom - 164.dp) / maxWidth * 0.75f * 282 / 293)
    Box(if (isWide) half else Modifier.padding(bottom = bottom + 164.dp)) {
        (camera as? CameraState.Open)?.camera?.surface?.let { CameraXViewfinder(it, Modifier.fillMaxSize()) }
    }
    Crossfade(compared, animationSpec = tween(if (isLive) 140 else 235, easing = EaseOut)) { shown ->
        val stage = Modifier.windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Top))
            .padding(top = 45.dp, bottom = if (isWide) 24.dp else bottom + 375.dp)
        when (shown) {
            Compared.Live -> Box(if (isWide) half else Modifier.fillMaxSize().drawBehind { drawBackdropFade(bottom) }) {
                Box(Modifier.fillMaxWidth().height(164.dp).background(fade(Palette.CameraShades)))
                Box(stage.fillMaxSize(), Alignment.BottomCenter) {
                    when (val current = camera) {
                        CameraState.Opening -> {}

                        is CameraState.Open -> Box(Modifier.size(188.dp, 284.dp).drawBehind { drawFocusMarks() })

                        is CameraState.Failed ->
                            BasicText(current.message, Modifier.align(Alignment.Center).padding(24.dp), Styles.Notice)
                    }
                }
            }

            is Compared.Held -> Box(Modifier.fillMaxSize().background(Palette.Midnight)) {
                val clear = Palette.Midnight.copy(alpha = 0f)
                val ararat = ImageBitmap.imageResource(R.drawable.ararat)
                Box(
                    (if (isWide) half else Modifier.fillMaxSize().padding(bottom = bottom + 330.dp))
                        .clipToBounds()
                        .drawBehind {
                            drawArarat(ararat, Size(402f, 520f), DpOffset((-54).dp, (-69).dp), 550.dp, 0.79f)
                            drawRect(fade(Palette.ArtShades, 0f, size.height * 166 / 520))
                            drawRect(fade(listOf(clear, Palette.Midnight), size.height * 227 / 520, size.height))
                        },
                )
                Box(if (isWide) half else Modifier) { HeldExposure(shown.exposure, zoom, stage) }
            }
        }
    }
    Row(
        Modifier.fillMaxWidth(if (isWide) 0.5f else 1f)
            .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Top + WindowInsetsSides.Horizontal))
            .padding(start = 23.dp, top = 5.dp, end = 31.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        val name = buildAnnotatedString {
            append("Déjà")
            withStyle(SpanStyle(Palette.Marigold)) { append("Lens") }
        }
        BasicText(name, Modifier.weight(1f), Styles.Title)
        if (camera is CameraState.Open && isLive) {
            Box(Modifier.padding(end = 8.dp).size(8.dp).background(Palette.Vermilion, CircleShape))
            BasicText("LIVE", style = Styles.Label)
        }
    }
    Column(
        Modifier.align(Alignment.BottomEnd)
            .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal))
            .then(if (isWide) half.statusBarsPadding() else Modifier),
    ) {
        val matches = searchModel.matches
        ResultsView(
            state,
            Results(
                if (matches.size == 1) "1 match" else "${matches.size} matches",
                matches,
                searchModel.failure,
                // Live matches change several times a second, too often to move.
                if (isLive) Movement.Instant else Movement.Animated,
            ),
            ResultsLayout.Live,
            if (isWide) Modifier.weight(1f) else Modifier.height(171.dp),
        ) { Action("Search", state::openSearch, Modifier.padding(end = 5.dp), R.drawable.search) }
        // A screen reader spends the double tap on pressing the button once.
        val pressOnce = Modifier.semantics {
            onClick("Clear") {
                searchModel.release()
                true
            }
        }
        ShutterRow(
            if (isLive) "Hold frame" else "Double-tap to clear",
            if (isLive) Modifier else pressOnce,
            button,
            badge = when {
                isLive -> null
                button == ButtonState.Waiting -> R.drawable.refresh
                else -> R.drawable.lock
            },
        ) {
            when {
                isLive -> {
                    haptics.performHapticFeedback(HapticFeedbackType.ToggleOn)
                    searchModel.hold()
                }

                button == ButtonState.Waiting -> {
                    haptics.performHapticFeedback(HapticFeedbackType.ToggleOff)
                    searchModel.release()
                }

                else -> button = ButtonState.Waiting
            }
        }
    }
}

/** The held frame as a paper print, with the time it was taken. */
@Composable
private fun HeldExposure(exposure: Exposure, zoom: Float, modifier: Modifier) =
    BoxWithConstraints(modifier.fillMaxSize(), Alignment.Center) {
        // Tilted, the print takes 322 by 361.
        val scale = minOf(1f, maxHeight / 361.dp, maxWidth / 322.dp)
        Column(
            Modifier.requiredSize(302.dp, 344.dp)
                .graphicsLayer {
                    scaleX = scale
                    scaleY = scale
                    rotationZ = -3.3f
                }
                .dropShadow(
                    RoundedCornerShape(1.dp),
                    Shadow(25.dp, Palette.PrintShadow, offset = DpOffset(0.dp, 11.dp)),
                )
                .background(Palette.Ivory, RoundedCornerShape(1.dp))
                .padding(start = 10.dp, top = 10.dp, end = 10.dp),
        ) {
            Image(
                remember(exposure) { exposure.image.asImageBitmap() },
                contentDescription = "Held frame",
                Modifier.fillMaxWidth().height(293.dp).clipToBounds().graphicsLayer {
                    scaleX = zoom
                    scaleY = zoom
                    transformOrigin = TransformOrigin(0.5f, 0f)
                },
                contentScale = ContentScale.Crop,
            )
            Row(Modifier.weight(1f).padding(horizontal = 7.dp), verticalAlignment = Alignment.CenterVertically) {
                Symbol(R.drawable.lock, 16.dp, color = Palette.Midnight)
                BasicText("FRAME HELD", Modifier.weight(1f).padding(start = 8.dp), Styles.PrintLabel, maxLines = 1)
                val time = DateFormat.getTimeFormat(LocalContext.current).format(exposure.date)
                BasicText(time, style = Styles.PrintTime, maxLines = 1)
            }
        }
    }

/** Darkens the live view towards the photos below it. */
private fun DrawScope.drawBackdropFade(bottom: Dp) {
    val end = size.height - (bottom + 174.dp).toPx()
    val clear = Palette.Midnight.copy(alpha = 0f)
    drawRect(fade(listOf(clear, Palette.Midnight), end - 354.dp.toPx(), end))
    drawRect(fade(listOf(clear, Palette.Midnight.copy(alpha = 0.74f)), end - 244.dp.toPx(), end - 4.dp.toPx()))
}

private fun DrawScope.drawFocusMarks() {
    val length = 19.dp.toPx()
    val width = 2.dp.toPx()
    for (x in listOf(0f, size.width)) {
        for (y in listOf(0f, size.height)) {
            for (mark in listOf(Size(length, width), Size(width, length))) {
                val corner = Offset(minOf(x, size.width - mark.width), minOf(y, size.height - mark.height))
                drawRect(Color.White, corner, mark)
            }
        }
    }
}
