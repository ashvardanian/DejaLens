# DéjàLens

![DéjàLens banner](https://github.com/ashvardanian/ashvardanian/blob/master/repositories/DejaLens.jpg?raw=true)

__DéjàLens__ is a camera that finds photos you already have.
Point your phone at something, and it shows the pictures in your library that look like it: the same street years ago, or the same mug in another kitchen.
Hold a view with one tap, and its matches stay on the screen while you move the phone, until a double tap clears it.

## Design Goals

- Everything happens on the phone, so your photos, phrases and camera frames are never uploaded.
- Camera frames are never saved, and a held view stays in memory only until you let it go.
- Parts of a photo are compared as well as the whole, so a small object in the corner can still be found.
- The app slows down when the phone is hot or saving power.

## Project Layout

```text
DejaLens
├── swift
│   ├── App.swift            starting the app
│   ├── ContentView.swift    switching between the screens, and what they share
│   ├── LiveView.swift       the camera or a held frame, above its matches
│   ├── SearchView.swift     the photos closest to a phrase or another photo
│   ├── Camera.swift         the newest frame, kept only in memory
│   ├── PhotoLibrary.swift   your photos and their changes
│   ├── Nearby.swift         which photos were taken around you
│   ├── SearchModel.swift    comparing what you see with what you saved
│   └── Test.swift           checking all of that
├── kotlin                   the same app for Android
├── engines                  building the libraries below for iPhone
└── DejaLens.xcodeproj       opening it all in Xcode
```

## Under the Hood

The iPhone and iPad app is native Swift and SwiftUI, using Apple's own camera and photo library.
The [Android app](kotlin/README.md) is native Kotlin and Jetpack Compose, with the same screens.
Three libraries do the remembering:

- [UForm](https://github.com/unum-cloud/UForm), in C++, turns photos, frames and phrases into comparable vectors.
- [USearch](https://github.com/unum-cloud/USearch), in C++, finds each photo by its best-matching part.
- [NumKong](https://github.com/ashvardanian/NumKong), in C and C++, does the arithmetic behind each comparison.

The headings are set in [Poppins](https://github.com/itfoundry/Poppins), under the SIL Open Font License, which ships with each app.
The icons are Google's [Material Symbols](https://github.com/google/material-design-icons), under the Apache License 2.0.

## Running It

For Android, follow [its own page](kotlin/README.md).
For iPhone, you need Xcode 27, CMake 4.3 or newer, Ninja, and an iPhone, iPad or simulator with iOS 26.
Build the libraries once for a device, the simulator, or both:

```sh
git clone https://github.com/ashvardanian/DejaLens
cd DejaLens/engines
cmake --preset iphoneos && cmake --build --preset iphoneos
cmake --preset iphonesimulator && cmake --build --preset iphonesimulator
```

Put a UForm v4 checkpoint at `model.safetensors` in the root of the repository.
Until one is published, make a small untrained one from a clone of UForm, which needs its submodules and `fmt`:

```sh
cmake --preset release && cmake --build --preset release --target uform_tiny_checkpoint
build_release/test/uform_tiny_checkpoint path/to/DejaLens/model.safetensors
```

Then open `DejaLens.xcodeproj`, choose your own team and bundle identifier under Signing & Capabilities, and run the app.

If you plan to commit, let Git check the formatting and the message first:

```sh
git config core.hooksPath .githooks
```

## Known Limits

- The Android app shows the camera, held frames and your photos, but can't match them yet.
- An untrained model runs, but its matches mean nothing.
- The camera has not been tried on a real iPhone yet.
- Photos taken nearby can be told apart, but no button asks for them yet.
- Photos are indexed only while the app is open, and it continues where it stopped.
- Replacing the model indexes every photo again.
- Photos kept only in iCloud are compared by their small local previews.
- The simulator has no camera, so only phrases and similar photos can be searched there.
