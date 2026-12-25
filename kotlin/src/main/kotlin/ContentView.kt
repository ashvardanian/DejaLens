/*
 *  @file kotlin/src/main/kotlin/ContentView.kt
 *  @author Ash Vardanian
 *  @date December 24, 2026
 *  @brief Switches between the screens, and holds what they share.
 *
 *  `ContentState` owns what is on the screen and is the only one to change it. `LiveView` and
 *  `SearchView` take turns under one large photo, draw that state, and call its verbs. The camera
 *  belongs to `LiveView` and stops with it, and also while anything covers the screen.
 *
 *  Indexing and following the photo library run only while the app is in front, and start over
 *  when it returns. A new letter or subject cancels the search before it.
 *
 *  The rest is shared by both screens: colors, text styles, the results with their heading, the
 *  grid, the round button and the large photo. Sizes and colors come from a drawing 402 dp wide.
 */

package com.ashvardanian.dejalens

import android.Manifest.permission.CAMERA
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
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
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
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.launch

object Palette {
    val Midnight = Color(0xFF0C1325)
    val Cobalt = Color(0xFF304EDC)
    val Marigold = Color(0xFFFFC443)
    val Ivory = Color(0xFFFFFBF0)
    val Vermilion = Color(0xFFFF5429)

    /** Laid over the camera, the art and the search header, to keep text on them readable. */
    val CameraShades = listOf(Color(0xD9061230), Color(0x00061230))
    val ArtShades = listOf(Color(0x520326A5), Color(0x00102ABB))
    val HeaderShades = listOf(Color(0x3D1439D3), Color(0x141E3CD4))
    val PrintShadow = Color(0x66061A22)
    val MarkShadow = Color(0x5904061D)
}

object Styles {
    private val Plain =
        TextStyle(
            Color.White,
            lineHeightStyle = LineHeightStyle(LineHeightStyle.Alignment.Center, LineHeightStyle.Trim.None),
        )
    val Title = Plain.copy(
        fontSize = 25.sp,
        fontWeight = FontWeight.SemiBold,
        fontFamily = FontFamily(Font(R.font.poppins_semibold, FontWeight.SemiBold)),
        letterSpacing = (-1.55).sp,
        lineHeight = 32.sp,
    )
    val Phrase = Title.copy(fontSize = 33.sp, letterSpacing = (-1.65).sp, lineHeight = 42.sp)
    val Hint = Phrase.copy(Color(0x99FFFFFF))
    val Heading =
        Plain.copy(fontSize = 19.sp, fontWeight = FontWeight.SemiBold, letterSpacing = (-0.4).sp, lineHeight = 24.sp)
    val Count = Heading.copy(fontSize = 18.sp)
    val Action = Heading.copy(fontSize = 17.sp, letterSpacing = (-0.3).sp)
    val Label =
        Plain.copy(fontSize = 12.sp, fontWeight = FontWeight.SemiBold, letterSpacing = 1.25.sp, lineHeight = 16.sp)
    val Body =
        Plain.copy(fontSize = 14.sp, fontWeight = FontWeight.Medium, letterSpacing = (-0.2).sp, lineHeight = 18.sp)
    val Notice = Body.copy(textAlign = TextAlign.Center)
    val Progress = Body.copy(fontSize = 12.sp, lineHeight = 16.sp, fontFeatureSettings = "tnum")
    val PrintLabel = Label.copy(Palette.Midnight, fontSize = 11.sp)
    val PrintTime = Body.copy(Palette.Midnight, fontWeight = FontWeight.SemiBold)
}

/** How long one screen takes to replace another, in milliseconds. */
private const val SCREEN_FADE = 220

sealed interface Screen {
    data object Live : Screen

    data class Search(val subject: Subject) : Screen
}

/** What lies over the screen. The camera runs only under nothing. */
sealed interface Cover {
    /** The system's question whether the app may use the camera and the photos. */
    data object AccessQuestion : Cover

    data object Nothing : Cover

    data class LargePhoto(val photo: Photo) : Cover
}

/** What is on the screen, and the verbs that change it. */
class ContentState(val library: PhotoLibrary, val searchModel: SearchModel) {
    var screen by mutableStateOf<Screen>(Screen.Live)
        private set
    var cover by mutableStateOf<Cover>(Cover.AccessQuestion)
        private set

    /** The photos closest to the subject of the last search. */
    var found by mutableStateOf(emptyList<Photo>())
        private set

    /** Outlives the search screen, so coming back to it shows the same text. */
    private val phrase = Subject.Phrase(TextFieldState())

    fun openSearch() {
        screen = Screen.Search(phrase)
    }

    /** Leaves a held frame in place. */
    fun closeSearch() {
        screen = Screen.Live
    }

    fun returnToCamera() {
        searchModel.release()
        closeSearch()
    }

    fun open(photo: Photo) {
        cover = Cover.LargePhoto(photo)
    }

    /** Shows the screen again, once the photo is closed or the question answered. */
    fun uncover() {
        cover = Cover.Nothing
    }

    fun findSimilar(photo: Photo) {
        screen = Screen.Search(Subject.Similar(photo))
        uncover()
    }

    fun canGoBack() = cover is Cover.LargePhoto || screen is Screen.Search || searchModel.compared is Compared.Held

    fun goBack() = when {
        cover is Cover.LargePhoto -> uncover()
        screen is Screen.Search -> closeSearch()
        else -> searchModel.release()
    }

    /** Lists the photos and indexes them after every change, until cancelled. */
    suspend fun index() = coroutineScope {
        launch { library.follow() }
        snapshotFlow { library.photos }.collectLatest(searchModel::index)
    }

    /** Keeps the found photos up to date with the subject and the text, until cancelled. */
    suspend fun search() = snapshotFlow { (screen as? Screen.Search)?.subject to phrase.typed.text.toString() }
        .collectLatest { (subject) -> if (subject != null) searchModel.photos(subject)?.let { found = it } }
}

/** The whole screen: the camera or a search, and one large photo over either. */
@Composable
fun ContentView(state: ContentState) {
    val requestAccess = rememberLauncherForActivityResult(RequestMultiplePermissions()) { state.uncover() }
    LaunchedEffect(Unit) {
        // Asking again for a limited access would open the system's picker on every launch.
        val isMissingPhotos = state.library.access == PhotoLibrary.Access.Denied
        requestAccess.launch(if (isMissingPhotos) arrayOf(CAMERA, *PhotoLibrary.Permissions) else arrayOf(CAMERA))
    }
    ResumedEffect(state) { state.index() }
    LaunchedEffect(state) { state.search() }
    BackHandler(enabled = state.canGoBack()) { state.goBack() }

    Box(Modifier.fillMaxSize().background(Palette.Midnight)) {
        Crossfade(
            state.screen,
            if (state.cover is Cover.LargePhoto) Modifier.clearAndSetSemantics {} else Modifier,
            tween(SCREEN_FADE, easing = EaseOut),
        ) { screen ->
            when (screen) {
                Screen.Live -> LiveView(state)
                is Screen.Search -> SearchView(state, screen.subject)
            }
        }
        Crossfade(state.cover, animationSpec = tween(SCREEN_FADE, easing = EaseOut)) { cover ->
            if (cover is Cover.LargePhoto) LargePhotoView(state, cover.photo)
        }
    }
}

/** How the photos of a grid reach their new places. */
enum class Movement { Animated, Instant }

/** The photos of one screen under their title, or the failure to find them. */
data class Results(
    val title: String,
    val photos: List<Photo>,
    val failure: String?,
    val movement: Movement = Movement.Animated,
)

/** The narrowest tile with its exact height, the gap between the rows, and where the heading starts. */
enum class ResultsLayout(val tile: DpSize, val rowGap: Dp, val headingStart: Dp) {
    Live(DpSize(72.dp, 82.dp), rowGap = 5.dp, headingStart = 16.dp),
    Search(DpSize(100.dp, 160.dp), rowGap = 6.dp, headingStart = 14.dp),
}

/** The heading and the photos, or the reason there are none. */
@Composable
fun ResultsView(
    state: ContentState,
    results: Results,
    layout: ResultsLayout,
    modifier: Modifier,
    trailing: @Composable () -> Unit,
) {
    val isDenied = state.library.access == PhotoLibrary.Access.Denied
    val heading = when {
        results.failure != null -> "Search is unavailable"
        isDenied -> "No access to photos"
        else -> results.title
    }
    Box {
        Row(
            Modifier.heightIn(min = 52.dp).padding(start = layout.headingStart),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            BasicText(heading, Modifier.weight(1f), Styles.Heading)
            trailing()
        }
        val count = state.searchModel.indexedCount
        val total = state.library.photos.size
        if (state.searchModel.failure == null && count < total) {
            BasicText(
                "Indexed $count of $total photos",
                Modifier.align(Alignment.BottomStart).padding(start = layout.headingStart),
                Styles.Progress,
            )
        }
    }
    Box(modifier.padding(start = 14.dp, top = 2.dp, end = 14.dp)) {
        when {
            results.failure != null -> Notice(results.failure, layout)

            isDenied -> {
                Notice("Allow access in Settings to search your photos. They never leave this phone.", layout) {
                    val context = LocalContext.current
                    val application = Uri.fromParts("package", context.packageName, null)
                    val settings = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, application)
                    Action("Open Settings", onClick = { context.startActivity(settings) })
                }
            }

            else -> PhotoGrid(state, results, layout)
        }
    }
}

@Composable
private fun Notice(reason: String, layout: ResultsLayout, action: @Composable () -> Unit = {}) =
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
        BasicText(reason, Modifier.padding(start = layout.headingStart - 14.dp), Styles.Body)
        action()
    }

@Composable
private fun PhotoGrid(state: ContentState, results: Results, layout: ResultsLayout) {
    val grid = rememberLazyGridState()
    val focusManager = LocalFocusManager.current
    LaunchedEffect(grid.isScrollInProgress) { if (grid.isScrollInProgress) focusManager.clearFocus() }
    LazyVerticalGrid(
        GridCells.Adaptive(layout.tile.width),
        state = grid,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
        verticalArrangement = Arrangement.spacedBy(layout.rowGap),
    ) {
        items(results.photos, key = { it.id }) { photo ->
            val image by state.library.picture(photo, PictureSize.Thumbnail)
            Box(
                Modifier.then(
                    when (results.movement) {
                        Movement.Animated -> Modifier.animateItem(tween(), tween(), tween())
                        Movement.Instant -> Modifier
                    },
                )
                    .fillMaxWidth()
                    .height(layout.tile.height)
                    .clickable(role = Role.Button) { state.open(photo) }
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
fun ShutterRow(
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
    val color = if (state == ButtonState.Waiting) Color.White else Palette.Marigold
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
                    .dropShadow(CircleShape, Shadow(2.3.dp, Palette.MarkShadow, offset = DpOffset(0.dp, 2.3.dp)))
                    .clip(CircleShape),
            )
            badge?.let {
                Box(
                    Modifier.align(Alignment.BottomEnd).padding(5.dp).size(28.dp).background(color, CircleShape),
                    Alignment.Center,
                ) { Symbol(it, 18.dp, color = Palette.Midnight) }
            }
        }
        BasicText(label, Modifier.padding(top = 8.dp), Styles.Notice)
    }
}

/** One photo to show to someone, with the search for similar ones a tap away. */
@Composable
private fun LargePhotoView(state: ContentState, photo: Photo) = Column(
    Modifier.fillMaxSize()
        .background(Palette.Midnight)
        // Touches between the controls would otherwise reach the grid underneath.
        .clickable(interactionSource = null, indication = null) {}
        .windowInsetsPadding(WindowInsets.safeDrawing),
    horizontalAlignment = Alignment.CenterHorizontally,
) {
    CloseButton(Modifier.align(Alignment.End), state::uncover)
    val image by state.library.picture(photo, PictureSize.Large)
    Box(Modifier.weight(1f).fillMaxWidth().padding(14.dp)) {
        image?.let { Image(it.asImageBitmap(), contentDescription = "Photo", Modifier.fillMaxSize()) }
    }
    Action("Find similar photos", onClick = { state.findSimilar(photo) }, symbol = R.drawable.search)
}

@Composable
fun CloseButton(modifier: Modifier, onClick: () -> Unit) = Box(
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
    BasicText(label, style = Styles.Action)
}

@Composable
fun Symbol(
    symbol: Int,
    size: Dp,
    modifier: Modifier = Modifier,
    color: Color = Color.White,
    description: String? = null,
) = Image(painterResource(symbol), description, modifier.size(size), colorFilter = ColorFilter.tint(color))

fun fade(shades: List<Color>, from: Float = 0f, to: Float = Float.POSITIVE_INFINITY) =
    Brush.verticalGradient(shades, from, to)

/** Ararat in cobalt, keeping its place in a drawing of the given size. */
fun DrawScope.drawArarat(image: ImageBitmap, drawing: Size, corner: DpOffset, side: Dp, opacity: Float) {
    val scale = maxOf(size.width / drawing.width.dp.toPx(), size.height / drawing.height.dp.toPx())
    drawRect(Palette.Cobalt)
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
        val color = if (index == 0) Palette.Marigold.copy(alpha = 0.95f) else Color(0x59FFFFFF)
        for (direction in listOf(-1, 1)) {
            val middle = Offset(center.x + direction * (68.6 + 9 * index).dp.toPx(), 45.dp.toPx())
            drawRect(color, middle - Offset(tick.width / 2, tick.height / 2), tick)
        }
    }
}

/** The thumbnail if it was read lately, until the picture itself is read. */
@Composable
private fun PhotoLibrary.picture(photo: Photo, size: PictureSize) = produceState(thumbnail(photo), photo, size) {
    val image = when (size) {
        PictureSize.Thumbnail -> loadThumbnails(listOf(photo)).let { thumbnail(photo) }
        else -> image(photo, size)
    }
    value = image ?: value
}

/** Works while the app is in front, and starts over when the key changes. */
@Composable
fun ResumedEffect(key: Any?, work: suspend () -> Unit) {
    val owner = LocalLifecycleOwner.current
    LaunchedEffect(key) { owner.repeatOnLifecycle(Lifecycle.State.RESUMED) { work() } }
}
