/*
 *  @file kotlin/src/main/kotlin/App.kt
 *  @author Ash Vardanian
 *  @date December 24, 2026
 *  @brief Starts the app, and owns what lives as long as its only activity.
 *
 *  The photo library and the search model are made here once and handed down. Turning the phone
 *  does not recreate the activity: the manifest lists those changes, so neither the camera nor a
 *  search restarts. Nothing is saved for later either, so a held frame and a typed phrase are gone
 *  once the system ends the app.
 *
 *  The search model gets no engine, as UForm and USearch have no Android packages yet. Passing a
 *  `SearchEngine` here instead of `null` is what turns matching on.
 */

package com.ashvardanian.dejalens

import android.graphics.Color
import android.os.Bundle
import android.os.PowerManager
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.lifecycle.lifecycleScope

/** The only screen, and what lives as long as it does. */
class App : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // The system stores a picture of a hidden app on disk, so nothing the camera saw may be in it.
        setRecentsScreenshotEnabled(false)
        enableEdgeToEdge(SystemBarStyle.dark(Color.TRANSPARENT), SystemBarStyle.dark(Color.TRANSPARENT))

        val library = PhotoLibrary(applicationContext)
        val power = getSystemService(PowerManager::class.java)
        val searchModel = SearchModel(lifecycleScope, engine = null, power::isStrained, library::loadThumbnails)
        setContent { ContentView(searchModel, library) }
    }
}
