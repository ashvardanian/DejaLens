# DéjàLens for Android

The Android app is written in Kotlin with Jetpack Compose and CameraX.
It has a live camera, a held frame, a search by phrase, and a large view of one photo.
All of them work apart from the matching itself.
Search does not work yet, because UForm and USearch have no Android packages to call from Kotlin, and the app says so in place of the matches.

## Requirements

You need JDK 25, Gradle 9.9 or newer, and an Android SDK with `ANDROID_HOME` pointing at it.
Gradle downloads the SDK platform and build tools it misses, once their licenses are accepted.
Android Studio brings all three, and opens the `kotlin` folder as a project.
The app runs on Android 14 and newer, the first version that lets people share only some of their photos.

## Building

From the root of the repository:

```sh
gradle -p kotlin assembleDebug
```

The app lands in `kotlin/build_android/outputs/apk/debug`.

## Running

Connect a phone with USB debugging or start an emulator, then install the app and open it from the launcher:

```sh
gradle -p kotlin installDebug
```

An emulator shows a drawn room or your webcam in place of a camera, and starts without photos.
Copy a few pictures onto it to see them behind the Search button:

```sh
adb push path/to/pictures /sdcard/Pictures/
```

## Project Layout

```text
kotlin
├── build.gradle.kts         versions and Android settings
└── src
    ├── main
    │   ├── kotlin
    │   │   ├── App.kt            starting the app
    │   │   ├── ContentView.kt    switching between the screens, and what they share
    │   │   ├── LiveView.kt       the camera, or the frame you hold
    │   │   ├── SearchView.kt     the photos closest to a phrase or a photo
    │   │   ├── Camera.kt         the newest frame, kept only in memory
    │   │   ├── PhotoLibrary.kt   your photos and their changes
    │   │   └── SearchModel.kt    comparing what you see with what you saved
    │   ├── assets                the license of the Poppins font
    │   └── res                   the font, the artwork and the icons
    ├── test                      checking the search model with a stand-in for the search
    └── androidTest               checking the regions of a photo on a device
```

`SearchEngine` in `SearchModel.kt` is the whole boundary to the libraries: it inserts photos, saves them, and searches with a phrase or a picture.

## Checks

The search model is tested on the computer, and the regions of a photo on a connected phone or emulator.
Lint treats every warning as an error:

```sh
gradle -p kotlin testDebugUnitTest
gradle -p kotlin connectedDebugAndroidTest
gradle -p kotlin lint
ktlint --relative "kotlin/*.kts" "kotlin/src/**/*.kt"
```

`ktlint` 2.0.0 is a separate download.
The hooks check the formatting and the commit message before each commit, once they are enabled:

```sh
git config core.hooksPath .githooks
```
