/*
 *  @file kotlin/src/test/kotlin/Test.kt
 *  @author Ash Vardanian
 *  @date December 24, 2026
 *  @brief Checks the search model on the computer, with stand-ins for the engine and the photos.
 *
 *  The engine answers a picture search only when a test tells it to, even if the search was
 *  cancelled, which is how a late answer is made on purpose. Time is virtual, so no test waits.
 *
 *  Android's classes are empty here and pictures have no pixels, so each is recognized by
 *  identity. What needs the real classes is in `RegionTests.kt`.
 */

@file:OptIn(ExperimentalCoroutinesApi::class)

package com.ashvardanian.dejalens

import java.util.UUID

import android.content.ContextWrapper
import android.graphics.Bitmap
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.foundation.text.input.setTextAndPlaceCursorAtEnd
import androidx.compose.runtime.snapshots.Snapshot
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

/** An empty instance of an Android class, which the computer has no Android to make properly. */
private inline fun <reified Class> hollow(): Class =
    Class::class.java.getDeclaredConstructor().apply { isAccessible = true }.newInstance()

private fun picture(): Bitmap = hollow()

private class FakePhotoLibrary(val read: suspend (Photo) -> Bitmap?) : PhotoLibrary(ContextWrapper(null)) {
    override suspend fun image(photo: Photo, size: PictureSize) = read(photo)
}

/** Finds the photo inserted with the same picture, and only once the test answers. */
private class FakeSearchEngine : SearchEngine {
    val inserted = mutableMapOf<Photo, Bitmap>()
    var savedCount = 0
    val phrases = mutableListOf<String>()
    val searches = mutableListOf<CompletableDeferred<Unit>>()

    override suspend fun contains(photo: Photo) = photo in inserted

    override suspend fun insert(pictures: Map<Photo, Bitmap>) {
        inserted += pictures
    }

    override suspend fun save() {
        savedCount = inserted.size
    }

    override suspend fun search(phrase: String): List<UUID> {
        phrases += phrase
        check(phrase != "broken") { "Broken" }
        return emptyList()
    }

    override suspend fun search(image: Bitmap): List<UUID> {
        val answer = CompletableDeferred<Unit>().also { searches += it }
        withContext(NonCancellable) { answer.await() }
        return inserted.filterValues { it === image }.keys.map { it.key }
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

    private fun model(read: suspend (Photo) -> Bitmap? = pictures::get) =
        SearchModel(FakePhotoLibrary(read), hollow(), EngineState.Ready(engine))

    private suspend fun TestScope.following(): SearchModel {
        val model = model()
        model.index(photos)
        backgroundScope.launch { model.follow(frames.consumeAsFlow()) }
        return model
    }

    private fun TestScope.show(photo: Photo) {
        frames.trySend(pictures.getValue(photo))
        runCurrent()
    }

    /** Lets the flows see changed state, which Compose does by itself on a phone. */
    private fun TestScope.settle() {
        Snapshot.sendApplyNotifications()
        runCurrent()
    }

    @Test
    fun aLiveResultArrivingAfterHoldingIsDropped() = runTest {
        val model = following()
        show(photos[1])
        show(photos[2])
        model.hold()
        settle()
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
        settle()
        model.release()
        settle()
        engine.answer(1)
        runCurrent()
        assertEquals(Compared.Live, model.compared)
        assertEquals(listOf(photos[1]), model.matches)

        engine.answer(2)

        advanceTimeBy(PAUSE)
        show(photos[3])
        engine.answer(3)
        runCurrent()
        assertEquals(listOf(photos[3]), model.matches)
    }

    @Test
    fun anInterruptedIndexIsSavedAndResumed() = runTest {
        val interrupted = model { if (it.id < 10) picture() else awaitCancellation() }
        val indexing = launch { interrupted.index(photos) }
        runCurrent()
        indexing.cancel()
        runCurrent()
        // The second batch never became complete, so only the first eight photos were inserted.
        assertEquals(8, engine.savedCount)

        val read = mutableListOf<Photo>()
        val model = model { photo -> picture().also { read += photo } }
        model.index(photos)
        assertEquals(photos.drop(8), read)
        assertEquals(20, engine.savedCount)
        assertEquals(20, model.indexedCount)
    }

    @Test
    fun aPhotoThatCannotBeReadStillCountsAsDone() = runTest {
        val model = model { photo -> if (photo.id == 3L) null else picture() }
        model.index(photos)
        assertEquals(20, model.indexedCount)
        assertEquals(19, engine.savedCount)
    }

    @Test
    fun aFailureIsForgottenOnceASearchWorks() = runTest {
        val model = model()
        model.photos(Subject.Phrase(TextFieldState("broken")))
        assertEquals("Broken", model.failure)
        model.photos(Subject.Phrase(TextFieldState("dogs")))
        assertNull(model.failure)
    }

    @Test
    fun aPhraseTypedQuicklyIsSearchedOnce() = runTest {
        val state = ContentState(FakePhotoLibrary(pictures::get), model())
        backgroundScope.launch { state.search() }
        state.openSearch()
        val subject = (state.screen as Screen.Search).subject as Subject.Phrase
        for (phrase in listOf("d", "do", "dog")) {
            subject.typed.setTextAndPlaceCursorAtEnd(phrase)
            settle()
        }
        advanceTimeBy(PAUSE)
        assertEquals(listOf("dog"), engine.phrases)
    }
}

class PhotoTests {
    @Test
    fun anEditedPhotoGetsANewKey() {
        assertNotEquals(Photo(id = 1, edited = 1).key, Photo(id = 1, edited = 2).key)
    }
}
