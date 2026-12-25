/*
 *  @file kotlin/src/main/kotlin/PhotoLibrary.kt
 *  @author Ash Vardanian
 *  @date December 24, 2026
 *  @brief The photos the app may read, their pictures, and the changes to both.
 *
 *   - The list holds only identifiers and dates, read again in full after every change.
 *   - The pictures are read off the main thread, already scaled down by the system.
 *   - The latest thumbnails stay in memory up to a limit, and the app writes no copies to disk.
 *
 *  People can share all of their photos, some, or none, and change that in Settings at any time.
 *  So a photo in the list may be gone or forbidden once it is read, and reading it returns
 *  nothing.
 */

package com.ashvardanian.dejalens

import java.io.IOException
import java.nio.ByteBuffer
import java.security.MessageDigest
import java.util.UUID

import android.Manifest.permission.READ_MEDIA_IMAGES
import android.Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED
import android.content.ContentUris
import android.content.Context
import android.content.pm.PackageManager.PERMISSION_GRANTED
import android.database.ContentObserver
import android.graphics.Bitmap
import android.net.Uri
import android.provider.MediaStore.Images.Media
import android.util.LruCache
import android.util.Size
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.flow.conflate
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** One photo and when it was last edited, in seconds since 1970. */
data class Photo(val id: Long, val edited: Long) {
    /** Derived from the identifier and the edit date, so an edited photo is embedded again. */
    val key: UUID = ByteBuffer.wrap(MessageDigest.getInstance("SHA-256").digest("$id $edited".toByteArray()))
        .let { UUID(it.getLong(), it.getLong()) }
}

/** Lists the photos the app may read, newest first, and follows their changes. */
class PhotoLibrary(private val context: Context) {
    enum class Access { Denied, Limited, Full }

    var access by mutableStateOf(readAccess())
        private set
    var photos by mutableStateOf(emptyList<Photo>())
        private set

    /** Pictures shown lately, at most 64 MB of them. */
    private val thumbnails = object : LruCache<Photo, Bitmap>(64 shl 20) {
        override fun sizeOf(photo: Photo, image: Bitmap) = image.allocationByteCount
    }

    /** Lists the photos again after every change to them, until cancelled. */
    suspend fun follow() {
        val changes = callbackFlow {
            val observer = object : ContentObserver(null) {
                override fun onChange(selfChange: Boolean) {
                    trySend(Unit)
                }
            }
            context.contentResolver.registerContentObserver(Media.EXTERNAL_CONTENT_URI, true, observer)
            send(Unit)
            awaitClose { context.contentResolver.unregisterContentObserver(observer) }
        }
        changes.conflate().collect {
            access = readAccess()
            photos = if (access == Access.Denied) emptyList() else withContext(Dispatchers.IO) { fetch() }
        }
    }

    /** The picture for the grid, if it was read lately. */
    fun thumbnail(photo: Photo): Bitmap? = thumbnails[photo]

    /** Reads the missing thumbnails, so photos never appear in the grid as blank squares. */
    suspend fun loadThumbnails(photos: List<Photo>) = coroutineScope {
        for (photo in photos) {
            if (thumbnail(photo) == null) launch { image(photo, THUMBNAIL_SIDE)?.let { thumbnails.put(photo, it) } }
        }
    }

    /** Reads a photo upright and scaled down, or nothing once it is gone or no longer shared. */
    suspend fun image(photo: Photo, side: Int): Bitmap? = withContext(Dispatchers.IO) {
        val location = ContentUris.withAppendedId(Media.EXTERNAL_CONTENT_URI, photo.id)
        try {
            context.contentResolver.loadThumbnail(location, Size(side, side), null)
        } catch (_: IOException) {
            null
        } catch (_: SecurityException) {
            null
        }
    }

    private fun readAccess(): Access = when (PERMISSION_GRANTED) {
        context.checkSelfPermission(READ_MEDIA_IMAGES) -> Access.Full
        context.checkSelfPermission(READ_MEDIA_VISUAL_USER_SELECTED) -> Access.Limited
        else -> Access.Denied
    }

    private fun fetch(): List<Photo> {
        val columns = arrayOf(Media._ID, Media.DATE_MODIFIED, Media.DATE_TAKEN)
        val dated = mutableListOf<Pair<Long, Photo>>()
        context.contentResolver.query(Media.EXTERNAL_CONTENT_URI, columns, null, null, null)?.use { rows ->
            while (rows.moveToNext()) {
                val photo = Photo(id = rows.getLong(0), edited = rows.getLong(1))
                // Screenshots and downloads often lack the date they were taken, which is in milliseconds.
                val taken = if (rows.isNull(2)) photo.edited * 1000 else rows.getLong(2)
                dated += taken to photo
            }
        }
        return dated.sortedByDescending { it.first }.map { it.second }
    }

    companion object {
        /** The side in pixels of the pictures in the grid. */
        const val THUMBNAIL_SIDE = 384

        /** The side in pixels of the pictures handed to the search. */
        const val SEARCHED_SIDE = 768

        /** The side in pixels of the picture shown alone. */
        const val LARGE_SIDE = 1536
    }
}
