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
 *  Camera frames stay in memory: the newest one while the camera runs, and the held one until it
 *  is released.
 */

package com.ashvardanian.dejalens

import java.util.UUID
import kotlin.coroutines.cancellation.CancellationException
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds

import android.graphics.Bitmap
import android.graphics.Rect
import android.os.PowerManager
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.Flow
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

    /** Stores all [regions] of each photo under that photo's key, all of the photos or none. */
    suspend fun insert(photos: List<Pair<UUID, Bitmap>>)

    /** Replaces the stored index only once the new one is complete. */
    suspend fun save()

    /** Ranks each photo once, by the best match between any of its regions and the phrase. */
    suspend fun search(phrase: String): List<UUID>

    /** Ranks each photo once, by the best match between any of its regions and any of the image's. */
    suspend fun search(image: Bitmap): List<UUID>
}

/** What the camera sees or holds, the photos closest to it, and how much of the library is searchable. */
class SearchModel(
    private val scope: CoroutineScope,
    val engine: SearchEngine?,
    private val isStrained: () -> Boolean = { false },
    private val loadThumbnails: suspend (List<Photo>) -> Unit = {},
) {
    var matches by mutableStateOf(emptyList<Photo>())
        private set

    /** The frame compared instead of the live ones, kept only in memory. */
    var held by mutableStateOf<Bitmap?>(null)
        private set
    var indexedCount by mutableIntStateOf(0)
        private set
    var failure by mutableStateOf(if (engine == null) "Matching photos does not work on Android yet." else null)
        private set

    private var newest: Bitmap? = null

    /** The search allowed to change the matches; starting or dropping one cancels the last. */
    private var showing: Job? = null
    private var pacing: Job? = null
    private var photos = emptyMap<UUID, Photo>()

    /** Embeds the photos the index lacks, so an interrupted run resumes where it stopped. */
    suspend fun index(library: List<Photo>, image: suspend (Photo) -> Bitmap?) {
        val engine = engine ?: return
        photos = library.associateBy { it.key }
        attempt {
            val missing = library.filterNot { engine.contains(it) }
            indexedCount = library.size - missing.size

            var unsavedCount = 0
            try {
                // The pictures of one batch are in memory at once, so it stays small.
                for (chunk in missing.chunked(8)) {
                    val batch = chunk.mapNotNull { photo -> image(photo)?.let { photo.key to it } }
                    unsavedCount += batch.size
                    if (batch.isNotEmpty()) engine.insert(batch)
                    // Photos that cannot be read count too, or the progress would never end.
                    indexedCount += chunk.size
                    // A save replaces the whole index, so it is not worth one after every batch.
                    if (unsavedCount >= 512) {
                        engine.save()
                        unsavedCount = 0
                    }
                    if (isStrained()) delay(2.seconds)
                }
            } finally {
                // Leaving the app cancels this work, and the save must still finish.
                if (unsavedCount > 0) withContext(NonCancellable) { engine.save() }
            }
        }
    }

    /** Searches by the newest frame, one at a time, but keeps reading frames so that holding takes the latest. */
    suspend fun follow(frames: Flow<Bitmap>) {
        try {
            frames.collect { frame ->
                newest = frame
                if (held != null || pacing?.isActive == true) return@collect
                val search = show(frame)
                // Three searches a second look live, and more would only heat the phone.
                pacing = scope.launch {
                    delay(if (isStrained()) 2.seconds else 333.milliseconds)
                    search.join()
                }
            }
        } finally {
            newest = null
            if (held == null) showing?.cancel()
        }
    }

    /** Keeps the newest frame and compares only that one until it is released. */
    fun hold() {
        val frame = newest ?: return
        held = frame
        show(frame)
    }

    /** Drops the held frame and returns to live matching. */
    fun release() {
        held = null
        showing?.cancel()
    }

    /** The photos closest to a phrase. */
    suspend fun photos(phrase: String): List<Photo> = closest { it.search(phrase) }.orEmpty()

    /** The photos closest to a picture. */
    suspend fun photos(image: Bitmap): List<Photo> = closest { it.search(image) }.orEmpty()

    private fun show(image: Bitmap): Job {
        showing?.cancel()
        return scope.launch { closest { it.search(image) }?.let { matches = it } }.also { showing = it }
    }

    private suspend fun closest(search: suspend (SearchEngine) -> List<UUID>): List<Photo>? {
        val engine = engine ?: return null
        return attempt {
            val keys = search(engine)
            val closest = keys.asSequence().mapNotNull { photos[it] }.take(WANTED_MATCHES).toList()
            loadThumbnails(closest)
            // An engine may finish a search that was cancelled meanwhile.
            currentCoroutineContext().ensureActive()
            closest
        }
    }

    private inline fun <Result> attempt(work: () -> Result): Result? = try {
        work().also { failure = null }
    } catch (cancellation: CancellationException) {
        throw cancellation
    } catch (error: Exception) {
        failure = error.message ?: error.toString()
        null
    }

    companion object {
        /** The most photos shown for one search. */
        const val WANTED_MATCHES = 30
    }
}

/** Whether the phone is hot or saving power, so work should slow down. */
fun PowerManager.isStrained(): Boolean = isPowerSaveMode || currentThermalStatus >= PowerManager.THERMAL_STATUS_SEVERE
