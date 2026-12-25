/*
 *  @file kotlin/src/main/kotlin/Camera.kt
 *  @author Ash Vardanian
 *  @date December 24, 2026
 *  @brief The back camera, as a live view on the screen and a stream of frames in memory.
 *
 *   - `open` answers with a message for the user if access is denied or there is no back camera.
 *   - `surface` is where CameraX draws the live view, and no frame passes through the app for
 *     that.
 *   - `frames` are upright square pictures for the search. They are cut on a background thread,
 *     only the newest one waits for a slow reader, and none is ever written to disk.
 *
 *  The camera is bound only while someone collects `frames`, so cancelling the collector is what
 *  turns it off.
 */

package com.ashvardanian.dejalens

import java.util.Date

import android.Manifest.permission.CAMERA
import android.content.Context
import android.content.pm.PackageManager.PERMISSION_GRANTED
import android.graphics.Bitmap
import android.util.Size
import androidx.camera.core.CameraSelector.DEFAULT_BACK_CAMERA
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import androidx.camera.core.Preview
import androidx.camera.core.SurfaceRequest
import androidx.camera.core.resolutionselector.ResolutionSelector
import androidx.camera.core.resolutionselector.ResolutionStrategy
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.lifecycle.awaitInstance
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.LifecycleOwner
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.asExecutor
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.flow.conflate

/** A camera frame and the time it was taken, kept only in memory. */
data class Exposure(val image: Bitmap, val date: Date)

/** The camera, or why there is none. */
sealed interface CameraState {
    data object Opening : CameraState

    data class Open(val camera: Camera) : CameraState

    data class Failed(val message: String) : CameraState
}

/** The back camera, which hands over its newest frame from memory and never writes one to disk. */
class Camera private constructor(private val provider: ProcessCameraProvider) {
    /** Where the live view draws, once the camera asks for it. */
    var surface by mutableStateOf<SurfaceRequest?>(null)
        private set

    private val preview = Preview.Builder().build()
    private val analysis = ImageAnalysis.Builder()
        .setResolutionSelector(
            ResolutionSelector.Builder()
                // Enough to compare and to show as a small print, and cheap to copy many times a second.
                .setResolutionStrategy(
                    ResolutionStrategy(Size(960, 720), ResolutionStrategy.FALLBACK_RULE_CLOSEST_HIGHER_THEN_LOWER),
                )
                .build(),
        )
        .setOutputImageFormat(ImageAnalysis.OUTPUT_IMAGE_FORMAT_RGBA_8888)
        .setOutputImageRotationEnabled(true)
        .build()

    /** Runs the camera for as long as the caller collects; a frame it had no time for is dropped. */
    fun frames(owner: LifecycleOwner): Flow<Bitmap> = callbackFlow {
        preview.setSurfaceProvider { surface = it }
        analysis.setAnalyzer(Dispatchers.Default.asExecutor()) { frame -> trySend(frame.use(::square)) }
        provider.bindToLifecycle(owner, DEFAULT_BACK_CAMERA, preview, analysis)
        awaitClose { provider.unbind(preview, analysis) }
    }.conflate()

    /** Keeps the live view and the captured frames level as the phone turns. */
    fun turn(rotation: Int) {
        preview.targetRotation = rotation
        analysis.targetRotation = rotation
    }

    /** The middle square, around the marks in the live view. */
    private fun square(frame: ImageProxy): Bitmap {
        val side = minOf(frame.width, frame.height)
        return Bitmap.createBitmap(frame.toBitmap(), (frame.width - side) / 2, (frame.height - side) / 2, side, side)
    }

    companion object {
        suspend fun open(context: Context): CameraState {
            if (context.checkSelfPermission(CAMERA) != PERMISSION_GRANTED) {
                return CameraState.Failed(
                    "Allow camera access in Settings to search by what you see. You can still search with a phrase.",
                )
            }
            val provider = ProcessCameraProvider.awaitInstance(context)
            if (!provider.hasCamera(DEFAULT_BACK_CAMERA)) {
                return CameraState.Failed("This device has no back camera. You can still search with a phrase.")
            }
            return CameraState.Open(Camera(provider))
        }
    }
}
