/*
 *  @file kotlin/src/main/kotlin/SearchModel.kt
 *  @author Ash Vardanian
 *  @date December 24, 2026
 *  @brief Compares what the camera sees with the saved photos, and keeps their index current.
 *
 *  `SearchEngine` is the boundary to the libraries: it embeds, stores and ranks. `SearchModel`
 *  decides when to ask it, and is used from the main thread only.
 *
 *   - Indexing goes in small batches and skips the photos already stored, so it can stop at any
 *     time. Cancelling it still saves what was inserted.
 *   - Live frames are searched one at a time, and those that come meanwhile are skipped.
 *   - Holding or releasing a frame cancels the search before it, so a late answer never replaces
 *     the matches of a newer picture.
 *   - A hot phone, or one saving power, is asked less often.
 *
 *  The model starts no work of its own: `index` and `follow` run until their caller stops them.
 *  Camera frames stay in memory: the newest one while the camera runs, and the held one until it
 *  is released.
 */

package com.ashvardanian.dejalens

import java.util.Date
import java.util.UUID
import kotlin.coroutines.cancellation.CancellationException
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds

import android.graphics.Bitmap
import android.graphics.Rect
import android.os.PowerManager
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** The whole picture and its four overlapping quarters, each two thirds of its width and height. */
fun regions(width: Int, height: Int): List<Rect> {
    val right = width - (width * 2 + 2) / 3
    val bottom = height - (height * 2 + 2) / 3
    return listOf(
        Rect(0, 0, width, height),
        Rect(0, 0, width - right, height - bottom),
        Rect(right, 0, width, height - bottom),
        Rect(0, bottom, width - right, height),
        Rect(right, bottom, width, height),
    )
}

/** Owns the model and the index, and runs one call at a time off the main thread. */
interface SearchEngine {
    /** Whether the photo is already indexed. */
    suspend fun contains(photo: Photo): Boolean

    /** Stores all [regions] of each picture under its photo's key, all of the photos or none. */
    suspend fun insert(pictures: Map<Photo, Bitmap>)

    /** Replaces the stored index only once the new one is complete. */
    suspend fun save()

    /** Ranks each photo once, by the best match between any of its regions and the phrase. */
    suspend fun search(phrase: String): List<UUID>

    /** Ranks each photo once, by the best match between any of its regions and any of the image's. */
    suspend fun search(image: Bitmap): List<UUID>
}

/** Whether searches are answered, or what to tell the user instead. */
sealed interface EngineState {
    data class Ready(val engine: SearchEngine) : EngineState

    /** The next question goes to `retried`, and one that works makes the engine ready again. */
    data class Failed(val message: String, val retried: SearchEngine? = null) : EngineState
}

/** What the matches are closest to: each new frame, or the one held. */
sealed interface Compared {
    data object Live : Compared

    data class Held(val exposure: Exposure) : Compared
}

/** What a search is for. */
sealed interface Subject {
    /** Holds the text field itself, so it stays the same subject while someone types. */
    data class Phrase(val typed: TextFieldState) : Subject

    data class Similar(val photo: Photo) : Subject
}

/** Matches the camera, phrases and pictures with the photos of the library. */
class SearchModel(private val library: PhotoLibrary, private val power: PowerManager, engine: EngineState) {
    var engine by mutableStateOf(engine)
        private set
    var compared by mutableStateOf<Compared>(Compared.Live)
        private set
    var matches by mutableStateOf(emptyList<Photo>())
        private set
    var indexedCount by mutableIntStateOf(0)
        private set

    /** Why there are no matches, if they cannot be found. */
    val failure: String? get() = (engine as? EngineState.Failed)?.message

    private val newest = MutableStateFlow<Bitmap?>(null)
    private var photosByKey = emptyMap<UUID, Photo>()

    /** Embeds the photos the index lacks, so an interrupted run resumes where it stopped. */
    suspend fun index(photos: List<Photo>) {
        ask { engine ->
            photosByKey = photos.associateBy { it.key }
            val missing = photos.filterNot { engine.contains(it) }
            indexedCount = photos.size - missing.size

            var unsavedCount = 0
            try {
                // The pictures of one batch are in memory at once, so it stays small.
                for (chunk in missing.chunked(8)) {
                    val pictures = buildMap {
                        for (photo in chunk) library.image(photo, PictureSize.Searched)?.let { put(photo, it) }
                    }
                    unsavedCount += pictures.size
                    if (pictures.isNotEmpty()) engine.insert(pictures)
                    // Photos that cannot be read count too, or the progress would never end.
                    indexedCount += chunk.size
                    // A save replaces the whole index, so it is not worth one after every batch.
                    if (unsavedCount >= 512) {
                        engine.save()
                        unsavedCount = 0
                    }
                    if (power.isStrained()) delay(2.seconds)
                }
            } finally {
                // Leaving the app cancels this work, and the save must still finish.
                if (unsavedCount > 0) withContext(NonCancellable) { engine.save() }
            }
        }
    }

    /** Compares the newest frame again and again, or the held one once, for as long as the caller collects. */
    suspend fun follow(frames: Flow<Bitmap>) = try {
        coroutineScope {
            launch { frames.collect { newest.value = it } }
            snapshotFlow { compared }.collectLatest { compared ->
                when (compared) {
                    is Compared.Held -> match(compared.exposure.image)

                    Compared.Live -> newest.filterNotNull().collect { frame ->
                        coroutineScope {
                            // Three searches a second look live, and more would only heat the phone.
                            launch { delay(if (power.isStrained()) 2.seconds else 333.milliseconds) }
                            match(frame)
                        }
                    }
                }
            }
        }
    } finally {
        newest.value = null
    }

    /** Keeps the newest frame and compares only that one until it is released. */
    fun hold() {
        newest.value?.let { compared = Compared.Held(Exposure(it, Date())) }
    }

    /** Drops the held frame and returns to live matching. */
    fun release() {
        compared = Compared.Live
    }

    /** The photos closest to the subject, or nothing while there is no phrase or picture to compare. */
    suspend fun photos(subject: Subject): List<Photo>? = when (subject) {
        is Subject.Phrase -> subject.typed.text.toString().ifEmpty { null }?.let { phrase ->
            // Every letter cancels the search before it, so a phrase typed quickly is searched once.
            delay(100.milliseconds)
            closest { it.search(phrase) }.orEmpty()
        }

        is Subject.Similar -> library.image(subject.photo, PictureSize.Searched)?.let { image ->
            closest { it.search(image) }.orEmpty()
        }
    }

    private suspend fun match(image: Bitmap) {
        closest { it.search(image) }?.let { matches = it }
    }

    private suspend fun closest(search: suspend (SearchEngine) -> List<UUID>): List<Photo>? = ask { engine ->
        val closest = search(engine).asSequence().mapNotNull { photosByKey[it] }.take(WANTED_MATCHES).toList()
        library.loadThumbnails(closest)
        // An engine may finish a search that was cancelled meanwhile.
        currentCoroutineContext().ensureActive()
        closest
    }

    /** The engine's answer, or nothing when it is missing or fails. */
    private suspend fun <Answer> ask(question: suspend (SearchEngine) -> Answer): Answer? {
        val asked = when (val state = engine) {
            is EngineState.Ready -> state.engine
            is EngineState.Failed -> state.retried ?: return null
        }
        return try {
            question(asked).also { engine = EngineState.Ready(asked) }
        } catch (cancellation: CancellationException) {
            throw cancellation
        } catch (error: Exception) {
            engine = EngineState.Failed(error.message ?: error.toString(), retried = asked)
            null
        }
    }

    companion object {
        /** The most photos shown for one search. */
        const val WANTED_MATCHES = 30
    }
}

/** Whether the phone is hot or saving power, so work should slow down. */
private fun PowerManager.isStrained() = isPowerSaveMode || currentThermalStatus >= PowerManager.THERMAL_STATUS_SEVERE
