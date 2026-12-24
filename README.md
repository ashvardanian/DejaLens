# DéjàLens

![DéjàLens banner](https://github.com/ashvardanian/ashvardanian/blob/master/repositories/DejaLens.jpg?raw=true)

You turn a corner, and something in you says: I have been here before.
The light was different, someone was laughing, and there is a photo of it somewhere among thousands.

__DéjàLens__ is the camera that never forgets.
Hold it up to what is in front of you, and it brings back the memories that look like it: the same mountain in another season, the same café with other friends.
Return to a place often enough, and your visits come back side by side.
When something worth sharing comes back, hold that view with one tap, lower the phone, and tell the story.

> 🚧 The app works, but no trained UForm v4 model is published yet, so its matches are not meaningful.
> The camera has not been tried on a real iPhone yet either.

## Design Goals

Memories are private, so the remembering happens on the phone.
Your photos, your words and the camera's view are never uploaded, and camera frames are never saved.
Holding a view is not taking a picture: it lives in memory until you let it go.

Memory also works in fragments.
A mug in the corner of an old picture can bring back a whole morning, so DéjàLens compares parts of each photo as well as the whole.
And it should be light to carry, so it slows down when the phone is hot or saving power.

## Project Layout

```text
DejaLens
├── swift
│   ├── App.swift            starting the app
│   ├── ContentView.swift    what you see
│   ├── Camera.swift         the newest frame, kept only in memory
│   ├── PhotoLibrary.swift   your photos and their changes
│   ├── SearchModel.swift    comparing what you see with what you saved
│   └── Test.swift           checking all of that
├── engines                  building the libraries below for iPhone
└── DejaLens.xcodeproj       opening it all in Xcode
```

## Under the Hood

The app is native Swift and SwiftUI for iPhone and iPad, using Apple's own camera and photo library.
An Android version in Kotlin is planned.
Three libraries do the remembering:

- [UForm](https://github.com/unum-cloud/UForm), in C++, turns photos, frames and phrases into comparable vectors.
- [USearch](https://github.com/unum-cloud/USearch), in C++, finds each photo by its best-matching part.
- [NumKong](https://github.com/ashvardanian/NumKong), in C and C++, does the arithmetic behind each comparison.

## Running It

You need Xcode 27, CMake 4.3 or newer, Ninja, and an iPhone, iPad or simulator with iOS 26.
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

## Known Limits

- Photos are indexed only while the app is open, and it continues where it stopped.
- Replacing the model indexes every photo again.
- Photos kept only in iCloud are compared by their small local previews.
- The simulator has no camera, so only phrases and similar photos can be searched there.
