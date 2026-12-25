/*
 *  @file kotlin/src/test/kotlin/Test.kt
 *  @author Ash Vardanian
 *  @date December 24, 2026
 *  @brief Checks the search model on the computer, with a stand-in for the engine.
 *
 *  The stand-in answers a picture search only when a test tells it to, even if the search was
 *  cancelled, which is how a late answer is made on purpose. Time is virtual, so no test waits.
 *
 *  Android's classes are empty here and pictures have no pixels, so each is recognized by
 *  identity. What needs the real classes is in `RegionTests.kt`.
 */

@file:OptIn(ExperimentalCoroutinesApi::class)

package com.ashvardanian.dejalens

import java.util.UUID

import android.graphics.Bitmap
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.consumeAsFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withContext
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** A picture without pixels, which the computer has no Android to draw. */
private fun picture(): Bitmap = Bitmap::class.java.getDeclaredConstructor().apply { isAccessible = true }.newInstance()

/** Finds the photo inserted with the same picture, and only once the test answers. */
private class FakeSearchEngine : SearchEngine {
    val inserted = mutableMapOf<UUID, Bitmap>()
    var savedCount = 0
    val searches = mutableListOf<CompletableDeferred<Unit>>()

    override suspend fun contains(photo: Photo) = photo.key in inserted

    override suspend fun insert(photos: List<Pair<UUID, Bitmap>>) {
        inserted += photos
    }

    override suspend fun save() {
        savedCount = inserted.size
    }

    override suspend fun search(phrase: String): List<UUID> = check(phrase != "broken") { "Broken" }.let { emptyList() }

    override suspend fun search(image: Bitmap): List<UUID> {
        val answer = CompletableDeferred<Unit>().also { searches += it }
        withContext(NonCancellable) { answer.await() }
        return inserted.filterValues { it === image }.keys.toList()
    }

    fun answer(search: Int) = searches[search].complete(Unit)
}

/** Longer than the pause between two live searches, in milliseconds. */
private const val PAUSE = 400L

class SearchModelTests {
    private val engine = FakeSearchEngine()
    private val photos = List(20) { Photo(id = it.toLong(), edited = 0) }
    private val pictures = photos.associateWith { picture() }
    private val frames = Channel<Bitmap>(Channel.UNLIMITED)

    private suspend fun TestScope.following(): SearchModel {
        val model = SearchModel(backgroundScope, engine)
        model.index(photos, pictures::get)
        backgroundScope.launch { model.follow(frames.consumeAsFlow()) }
        return model
    }

    private fun TestScope.show(photo: Photo) {
        frames.trySend(pictures.getValue(photo))
        runCurrent()
    }

    @Test
    fun aLiveResultArrivingAfterHoldingIsDropped() = runTest {
        val model = following()
        show(photos[1])
        show(photos[2])
        model.hold()
        runCurrent()
        engine.answer(0)
        runCurrent()
        assertEquals(emptyList<Photo>(), model.matches)
        engine.answer(1)
        runCurrent()
        assertEquals(listOf(photos[2]), model.matches)

        advanceTimeBy(PAUSE)
        show(photos[3])
        assertEquals("A live frame was searched while another was held", 2, engine.searches.size)
    }

    @Test
    fun aHeldResultArrivingAfterReleaseIsDropped() = runTest {
        val model = following()
        show(photos[1])
        engine.answer(0)
        show(photos[2])
        model.hold()
        runCurrent()
        model.release()
        engine.answer(1)
        runCurrent()
        assertNull(model.held)
        assertEquals(listOf(photos[1]), model.matches)

        advanceTimeBy(PAUSE)
        show(photos[3])
        engine.answer(2)
        runCurrent()
        assertEquals(listOf(photos[3]), model.matches)
    }

    @Test
    fun anInterruptedIndexIsSavedAndResumed() = runTest {
        val model = SearchModel(backgroundScope, engine)
        val indexing = launch { model.index(photos) { if (it.id < 10) picture() else awaitCancellation() } }
        runCurrent()
        indexing.cancel()
        runCurrent()
        // The second batch never became complete, so only the first eight photos were inserted.
        assertEquals(8, engine.savedCount)

        val read = mutableListOf<Photo>()
        model.index(photos) { photo -> picture().also { read += photo } }
        assertEquals(photos.drop(8), read)
        assertEquals(20, engine.savedCount)
        assertEquals(20, model.indexedCount)
    }

    @Test
    fun aPhotoThatCannotBeReadStillCountsAsDone() = runTest {
        val model = SearchModel(backgroundScope, engine)
        model.index(photos) { photo -> if (photo.id == 3L) null else picture() }
        assertEquals(20, model.indexedCount)
        assertEquals(19, engine.savedCount)
    }

    @Test
    fun aFailureIsForgottenOnceASearchWorks() = runTest {
        val model = SearchModel(backgroundScope, engine)
        model.photos("broken")
        assertEquals("Broken", model.failure)
        model.photos("dogs")
        assertNull(model.failure)
    }
}

class PhotoTests {
    @Test
    fun anEditedPhotoGetsANewKey() {
        assertNotEquals(Photo(id = 1, edited = 1).key, Photo(id = 1, edited = 2).key)
    }
}
