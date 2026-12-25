/*
 *  @file kotlin/src/main/kotlin/ContentView.kt
 *  @author Ash Vardanian
 *  @date December 24, 2026
 *  @brief Switches between the screens, and holds what they share.
 *
 *  `LiveView` and `SearchView` take turns under one large photo. The phrase, the photos found and
 *  the subject of the search are kept here, so they survive the switch, while the camera belongs
 *  to `LiveView` and stops with it.
 *
 *  Indexing and following the photo library run only while the app is in front, and start over
 *  when it returns. A new letter or subject cancels the search before it.
 *
 *  The rest is shared by both screens: colors, text styles, the results with their heading, the
 *  grid, the round button and the large photo. Sizes and colors come from a drawing 402 dp wide.
 */

package com.ashvardanian.dejalens

import java.util.Date

import android.Manifest.permission.CAMERA
import android.Manifest.permission.READ_MEDIA_IMAGES
import android.Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts.RequestMultiplePermissions
import androidx.compose.animation.Crossfade
import androidx.compose.animation.core.EaseOut
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.dropShadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.shadow.Shadow
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.LineHeightStyle
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.delay

val Midnight = Color(0xFF0C1325)
private val Cobalt = Color(0xFF304EDC)
val Marigold = Color(0xFFFFC443)
val Paper = Color(0xFFFFFBF0)

private val Poppins = FontFamily(Font(R.font.poppins_semibold, FontWeight.SemiBold))
private val Plain =
    TextStyle(
        Color.White,
        lineHeightStyle = LineHeightStyle(LineHeightStyle.Alignment.Center, LineHeightStyle.Trim.None),
    )
val Title = Plain.copy(
    fontSize = 25.sp,
    fontWeight = FontWeight.SemiBold,
    fontFamily = Poppins,
    letterSpacing = (-1.55).sp,
    lineHeight = 32.sp,
)
val Phrase = Title.copy(fontSize = 33.sp, letterSpacing = (-1.65).sp, lineHeight = 42.sp)
val Heading =
    Plain.copy(fontSize = 19.sp, fontWeight = FontWeight.SemiBold, letterSpacing = (-0.4).sp, lineHeight = 24.sp)
val Label =
    Plain.copy(fontSize = 12.sp, fontWeight = FontWeight.SemiBold, letterSpacing = 1.25.sp, lineHeight = 16.sp)
val Body =
    Plain.copy(fontSize = 14.sp, fontWeight = FontWeight.Medium, letterSpacing = (-0.2).sp, lineHeight = 18.sp)

/** How long one screen takes to replace another, in milliseconds. */
private const val SCREEN_FADE = 220

/** What the grid of photos is compared with. */
private sealed interface Subject {
    data object Camera : Subject

    data object Phrase : Subject

    data class Similar(val photo: Photo) : Subject
}

/** The whole screen: the camera or a search, and one large photo over either. */
@Composable
fun ContentView(searchModel: SearchModel, library: PhotoLibrary) {
    var subject by remember { mutableStateOf<Subject>(Subject.Camera) }
    val typed = rememberTextFieldState()
    val phrase = typed.text.toString()
    var found by remember { mutableStateOf(emptyList<Photo>()) }
    var shown by remember { mutableStateOf<Photo?>(null) }
    var answers by remember { mutableStateOf<Map<String, Boolean>?>(null) }
    val requestAccess = rememberLauncherForActivityResult(RequestMultiplePermissions()) { answers = it }
    val photoPermissions = arrayOf(READ_MEDIA_IMAGES, READ_MEDIA_VISUAL_USER_SELECTED)
    val heldAt = remember(searchModel.held) { Date() }

    LaunchedEffect(Unit) {
        // Asking again for a limited access would open the system's picker on every launch.
        val isMissingPhotos = library.access == PhotoLibrary.Access.Denied
        requestAccess.launch(if (isMissingPhotos) arrayOf(CAMERA, *photoPermissions) else arrayOf(CAMERA))
    }
    ResumedEffect(library) { library.follow() }
    ResumedEffect(library.photos) {
        searchModel.index(library.photos) { library.image(it, PhotoLibrary.SEARCHED_SIDE) }
    }
    LaunchedEffect(subject, phrase) {
        when (val current = subject) {
            Subject.Camera -> {}

            Subject.Phrase -> if (phrase.isNotEmpty()) {
                // Every letter starts this over, so a phrase typed quickly is searched once.
                delay(100)
                found = searchModel.photos(phrase)
            }

            is Subject.Similar -> {
                val image = library.image(current.photo, PhotoLibrary.SEARCHED_SIDE)
                if (image != null) found = searchModel.photos(image)
            }
        }
    }
    BackHandler(enabled = subject == Subject.Camera && searchModel.held != null) { searchModel.release() }
    BackHandler(enabled = subject != Subject.Camera) { subject = Subject.Camera }

    Box(Modifier.fillMaxSize().background(Midnight)) {
        Crossfade(
            subject,
            if (shown == null) Modifier else Modifier.clearAndSetSemantics {},
            tween(SCREEN_FADE, easing = EaseOut),
        ) { current ->
            if (current == Subject.Camera) {
                LiveView(
                    searchModel,
                    library,
                    heldAt,
                    if (answers != null && shown == null) CameraPower.On else CameraPower.Off,
                    onSearch = { subject = Subject.Phrase },
                    onOpen = { shown = it },
                )
            } else {
                SearchView(
                    searchModel,
                    library,
                    typed.takeIf { current == Subject.Phrase },
                    found,
                    onChoosePhotos = { requestAccess.launch(photoPermissions) },
                    onClose = { subject = Subject.Camera },
                    onReturnToCamera = {
                        searchModel.release()
                        subject = Subject.Camera
                    },
                    onOpen = { shown = it },
                )
            }
        }
        Crossfade(shown, animationSpec = tween(SCREEN_FADE, easing = EaseOut)) { photo ->
            if (photo != null) {
                LargePhotoView(library, photo, onClose = { shown = null }) {
                    subject = Subject.Similar(photo)
                    shown = null
                }
            }
        }
    }
}

/** The heading and the photos, or the reason there are none. */
@Composable
fun Results(
    searchModel: SearchModel,
    library: PhotoLibrary,
    title: String,
    modifier: Modifier,
    headingStart: Dp,
    failure: String?,
    trailing: @Composable () -> Unit,
    grid: @Composable () -> Unit,
) {
    val context = LocalContext.current
    val (heading, reason) = when {
        failure != null -> "Search is unavailable" to failure

        library.access == PhotoLibrary.Access.Denied -> {
            "No access to photos" to "Allow access in Settings to search your photos. They never leave this phone."
        }

        else -> title to null
    }
    Box {
        Row(
            Modifier.heightIn(min = 52.dp).padding(start = headingStart),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            BasicText(heading, Modifier.weight(1f), Heading)
            trailing()
        }
        val count = searchModel.indexedCount
        val total = library.photos.size
        if (searchModel.failure == null && count < total) {
            val progress = Body.copy(fontSize = 12.sp, lineHeight = 16.sp, fontFeatureSettings = "tnum")
            BasicText(
                "Indexed $count of $total photos",
                Modifier.align(Alignment.BottomStart).padding(start = headingStart),
                progress,
            )
        }
    }
    Box(modifier.padding(start = 14.dp, top = 2.dp, end = 14.dp)) {
        if (reason == null) {
            grid()
        } else {
            Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
                BasicText(reason, Modifier.padding(start = headingStart - 14.dp), Body)
                if (failure == null) {
                    val application = Uri.fromParts("package", context.packageName, null)
                    val settings = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, application)
                    Action("Open Settings", onClick = { context.startActivity(settings) })
                }
            }
        }
    }
}

/** How the photos of a grid reach their new places. */
enum class Movement { Animated, Instant }

@Composable
fun PhotoGrid(
    library: PhotoLibrary,
    photos: List<Photo>,
    minimumWidth: Dp,
    rowHeight: Dp,
    rowGap: Dp,
    movement: Movement,
    onOpen: (Photo) -> Unit,
) {
    val grid = rememberLazyGridState()
    val focusManager = LocalFocusManager.current
    LaunchedEffect(grid.isScrollInProgress) { if (grid.isScrollInProgress) focusManager.clearFocus() }
    LazyVerticalGrid(
        GridCells.Adaptive(minimumWidth),
        state = grid,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
        verticalArrangement = Arrangement.spacedBy(rowGap),
    ) {
        items(photos, key = { it.id }) { photo ->
            val image by library.picture(photo, PhotoLibrary.THUMBNAIL_SIDE)
            Box(
                Modifier.then(
                    when (movement) {
                        Movement.Animated -> Modifier.animateItem(tween(), tween(), tween())
                        Movement.Instant -> Modifier
                    },
                )
                    .fillMaxWidth()
                    .height(rowHeight)
                    .clickable(role = Role.Button) { onOpen(photo) }
                    .semantics { contentDescription = "Photo" },
            ) {
                image?.let {
                    Image(it.asImageBitmap(), null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                }
            }
        }
    }
}

/** Whether the round button can be pressed, or waits for the second tap. */
enum class ButtonState { Disabled, Ready, Waiting }

/** The button with the mark between two focus scales, and what it does below. */
@Composable
fun Controls(
    label: String,
    modifier: Modifier = Modifier,
    state: ButtonState = ButtonState.Ready,
    badge: Int? = null,
    onClick: () -> Unit,
) = Box(
    Modifier.fillMaxWidth()
        .padding(top = 22.dp)
        .drawBehind { drawFocusScales() }
        .navigationBarsPadding()
        .padding(bottom = 16.dp),
    Alignment.TopCenter,
) {
    val color = if (state == ButtonState.Waiting) Color.White else Marigold
    Column(
        modifier.graphicsLayer { alpha = if (state == ButtonState.Disabled) 0.4f else 1f }
            .clickable(null, null, enabled = state != ButtonState.Disabled, role = Role.Button, onClick = onClick),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Box(Modifier.size(88.dp), Alignment.Center) {
            Box(Modifier.size(74.dp).background(color, CircleShape))
            Image(
                painterResource(R.drawable.mark),
                contentDescription = null,
                Modifier.size(66.dp)
                    .dropShadow(CircleShape, Shadow(2.3.dp, Color(0x5904061D), offset = DpOffset(0.dp, 2.3.dp)))
                    .clip(CircleShape),
            )
            badge?.let {
                Box(
                    Modifier.align(Alignment.BottomEnd).padding(5.dp).size(28.dp).background(color, CircleShape),
                    Alignment.Center,
                ) { Symbol(it, 18.dp, color = Midnight) }
            }
        }
        BasicText(label, Modifier.padding(top = 8.dp), Body.centered())
    }
}

/** One photo to show to someone, with the search for similar ones a tap away. */
@Composable
private fun LargePhotoView(library: PhotoLibrary, photo: Photo, onClose: () -> Unit, onFindSimilar: () -> Unit) {
    BackHandler(onBack = onClose)
    Column(
        Modifier.fillMaxSize()
            .background(Midnight)
            // Touches between the controls would otherwise reach the grid underneath.
            .clickable(interactionSource = null, indication = null) {}
            .windowInsetsPadding(WindowInsets.safeDrawing),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Close(Modifier.align(Alignment.End), onClose)
        val image by library.picture(photo, PhotoLibrary.LARGE_SIDE)
        Box(Modifier.weight(1f).fillMaxWidth().padding(14.dp)) {
            image?.let { Image(it.asImageBitmap(), contentDescription = "Photo", Modifier.fillMaxSize()) }
        }
        Action("Find similar photos", onFindSimilar, symbol = R.drawable.search)
    }
}

@Composable
fun Close(modifier: Modifier, onClick: () -> Unit) = Box(
    modifier.padding(end = 15.dp).size(44.dp).clickable(role = Role.Button, onClick = onClick),
    Alignment.Center,
) { Symbol(R.drawable.close, 27.dp, description = "Close") }

@Composable
fun Action(label: String, onClick: () -> Unit, modifier: Modifier = Modifier, symbol: Int? = null) = Row(
    modifier.clickable(role = Role.Button, onClick = onClick)
        .heightIn(min = 52.dp)
        .padding(start = if (symbol == null) 2.dp else 14.dp, end = 16.dp),
    verticalAlignment = Alignment.CenterVertically,
) {
    symbol?.let { Symbol(it, 22.dp, Modifier.padding(end = 7.dp)) }
    BasicText(label, style = Heading.copy(fontSize = 17.sp, letterSpacing = (-0.3).sp))
}

@Composable
fun Symbol(
    symbol: Int,
    size: Dp,
    modifier: Modifier = Modifier,
    color: Color = Color.White,
    description: String? = null,
) = Image(painterResource(symbol), description, modifier.size(size), colorFilter = ColorFilter.tint(color))

fun TextStyle.centered() = copy(textAlign = TextAlign.Center)

fun fade(top: Color, bottom: Color, from: Float = 0f, to: Float = Float.POSITIVE_INFINITY) =
    Brush.verticalGradient(listOf(top, bottom), from, to)

/** Ararat in cobalt, keeping its place in a drawing of the given size. */
fun DrawScope.drawArarat(image: ImageBitmap, drawing: Size, corner: DpOffset, side: Dp, opacity: Float) {
    val scale = maxOf(size.width / drawing.width.dp.toPx(), size.height / drawing.height.dp.toPx())
    drawRect(Cobalt)
    drawImage(
        image,
        dstOffset = IntOffset((corner.x.toPx() * scale).toInt(), (corner.y.toPx() * scale).toInt()),
        dstSize = (side.toPx() * scale).toInt().let { IntSize(it, it) },
        alpha = opacity,
        blendMode = BlendMode.Luminosity,
    )
}

private fun DrawScope.drawFocusScales() {
    for (index in 0..11) {
        val tick = Size(1.2.dp.toPx(), if (index % 4 == 0) 14.dp.toPx() else 6.dp.toPx())
        val color = if (index == 0) Marigold.copy(alpha = 0.95f) else Color(0x59FFFFFF)
        for (direction in listOf(-1, 1)) {
            val middle = Offset(center.x + direction * (68.6 + 9 * index).dp.toPx(), 45.dp.toPx())
            drawRect(color, middle - Offset(tick.width / 2, tick.height / 2), tick)
        }
    }
}

/** The thumbnail if it was read lately, until the picture itself is read. */
@Composable
private fun PhotoLibrary.picture(photo: Photo, side: Int) = produceState(thumbnail(photo), photo, side) {
    if (side == PhotoLibrary.THUMBNAIL_SIDE) loadThumbnails(listOf(photo))
    value = (if (side == PhotoLibrary.THUMBNAIL_SIDE) thumbnail(photo) else image(photo, side)) ?: value
}

/** Works while the app is in front, and starts over when the key changes. */
@Composable
fun ResumedEffect(key: Any?, work: suspend () -> Unit) {
    val owner = LocalLifecycleOwner.current
    LaunchedEffect(key) { owner.repeatOnLifecycle(Lifecycle.State.RESUMED) { work() } }
}
