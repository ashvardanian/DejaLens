//
// Copyright (c) Ash Vardanian
//

import SwiftUI

/// What the grid of photos is compared with.
private enum Subject: Equatable {
    case camera, phrase, photo(Photo)
}

struct ContentView: View {
    @Environment(SearchModel.self) private var searchModel
    @Environment(PhotoLibrary.self) private var library
    @Environment(\.scenePhase) private var scenePhase
    @State private var subject = Subject.camera
    @State private var phrase = ""
    @State private var found: [Photo] = []
    @State private var shown: Photo?

    /// Changes restart the work, and hiding the app stops it.
    private struct Work<Input: Equatable>: Equatable {
        let input: Input
        let isReady: Bool
    }

    private var isReady: Bool { searchModel.engine != nil && scenePhase == .active }

    private var photos: [Photo] {
        switch subject {
        case .camera: searchModel.matches
        case .phrase: phrase.isEmpty ? library.photos : found
        case .photo: found
        }
    }

    var body: some View {
        NavigationStack {
            GeometryReader { screen in
                let (width, height) = (screen.size.width, screen.size.height)
                let isWide = subject != .phrase && width > height
                let side = min(width, height, max(width, height) * 0.6)
                let layout = isWide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
                layout {
                    subjectView(side: side)
                    photosView
                }
            }
            .ignoresSafeArea(.keyboard)
            .safeAreaInset(edge: .bottom) {
                if searchModel.failure == nil, searchModel.indexedCount < library.photos.count {
                    Text("Indexed \(searchModel.indexedCount) of \(library.photos.count) photos")
                        .font(.footnote.monospacedDigit())
                        .padding(8)
                        .background(.regularMaterial, in: .capsule)
                }
            }
            .toolbar { toolbar }
        }
        .fullScreenCover(item: $shown) { photo in
            LargePhotoView(photo: photo) { subject = .photo(photo) }
        }
        .task { await searchModel.open() }
        .task { await library.open() }
        .task(id: Work(input: library.photos, isReady: isReady), priority: .utility) {
            if isReady { await searchModel.index(library.photos) }
        }
    }

    @ViewBuilder private func subjectView(side: CGFloat) -> some View {
        switch subject {
        case .camera:
            CameraView(side: side, isRunning: isReady && shown == nil)
        case .phrase:
            TextField("Search with a phrase", text: $phrase)
                .multilineTextAlignment(.center)
                .padding()
                .task(id: Work(input: phrase, isReady: isReady)) {
                    try? await Task.sleep(for: .milliseconds(100))
                    guard isReady, !phrase.isEmpty, !Task.isCancelled else { return }
                    let photos = await searchModel.photos(like: phrase)
                    if !Task.isCancelled { found = photos }
                }
        case .photo(let photo):
            PhotoView(photo: photo, side: 768)
                .frame(width: side, height: side)
                .task(id: Work(input: photo, isReady: isReady)) {
                    guard isReady, let image = await PhotoLibrary.image(of: photo, side: 768) else { return }
                    let photos = await searchModel.photos(like: image)
                    if !Task.isCancelled { found = photos }
                }
        }
    }

    @ViewBuilder private var photosView: some View {
        if let failure = searchModel.failure {
            ContentUnavailableView(
                "Search is unavailable",
                systemImage: "exclamationmark.triangle",
                description: Text(failure)
            )
        }
        else if library.access == .denied || library.access == .restricted {
            ContentUnavailableView {
                Label("No access to photos", systemImage: "photo.badge.exclamationmark")
            } description: {
                Text("Allow access in Settings to search your photos. They never leave this phone.")
            } actions: {
                Link("Open Settings", destination: URL(string: UIApplication.openSettingsURLString)!)
            }
        }
        else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 0)], spacing: 0) {
                    ForEach(photos) { photo in
                        Button {
                            shown = photo
                        } label: {
                            PhotoView(photo: photo, side: 384).aspectRatio(1, contentMode: .fit)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Photo")
                    }
                }
            }
            .scrollDismissesKeyboard(.immediately)
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if library.access == .limited {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Choose Photos", systemImage: "photo.badge.plus") { library.chooseAccessiblePhotos() }
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            if subject == .camera {
                Button("Search with a phrase", systemImage: "magnifyingglass") { subject = .phrase }
            }
            else {
                Button("Return to the camera", systemImage: "viewfinder") { subject = .camera }
            }
        }
    }
}

/// The live view with the held frame over it, or the reason there is none.
private struct CameraView: View {
    let side: CGFloat
    let isRunning: Bool
    @Environment(SearchModel.self) private var searchModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var camera: Camera?
    @State private var failure: String?

    private var animation: Animation { reduceMotion ? .easeInOut : .spring(duration: 0.5) }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Color.black
            // The system stores a picture of a hidden app on disk, so nothing the camera saw may be in it.
            if scenePhase == .active {
                if let camera {
                    CameraPreview(camera: camera)
                    controls
                }
                if let failure {
                    Text(failure)
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .padding()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(width: side, height: side)
        .clipped()
        .task(id: isRunning) {
            guard isRunning else { return }
            do {
                if camera == nil { camera = try await Camera.open() }
                if let camera { await searchModel.follow(camera.frames()) }
            }
            catch { failure = error.localizedDescription }
        }
    }

    @ViewBuilder private var controls: some View {
        if let held = searchModel.held {
            Button {
                withAnimation(animation) { searchModel.release() }
            } label: {
                Color.clear.overlay { Image(decorative: held, scale: 1).resizable().scaledToFill() }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Return to live view")
            .transition(HeldFrameTransition(side: side, reduceMotion: reduceMotion))
            .id(ObjectIdentifier(held))
            // A view being removed otherwise sinks behind the live view.
            .zIndex(1)
        }
        Button {
            withAnimation(animation) { searchModel.hold() }
        } label: {
            Image(systemName: "pin.fill")
                .font(.title2)
                .frame(width: HeldFrameTransition.bubble, height: HeldFrameTransition.bubble)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel("Hold this view")
        .padding(HeldFrameTransition.margin)
        .zIndex(2)
    }
}

/// Shrinks the held frame from the whole live view into a bubble beside the button, and later shrinks it away.
private struct HeldFrameTransition: Transition {
    static let bubble: CGFloat = 64
    static let margin: CGFloat = 16

    let side: CGFloat
    let reduceMotion: Bool

    func body(content: Content, phase: TransitionPhase) -> some View {
        let isWhole = phase == .willAppear && !reduceMotion
        let size = isWhole ? side : Self.bubble
        content
            .frame(width: size, height: size)
            .clipShape(.rect(cornerRadius: isWhole ? 0 : size / 2))
            .contentShape(.rect(cornerRadius: size / 2))
            .scaleEffect(phase == .didDisappear && !reduceMotion ? 0.01 : 1)
            .opacity(phase.isIdentity || isWhole ? 1 : 0)
            .padding(.bottom, isWhole ? 0 : Self.margin)
            .padding(.trailing, isWhole ? 0 : Self.bubble + 2 * Self.margin)
    }
}

/// One photo to show to someone, with the search for similar ones a tap away.
private struct LargePhotoView: View {
    let photo: Photo
    let findSimilar: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            PhotoView(photo: photo, side: 1536, contentMode: .fit)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Close", systemImage: "xmark") { dismiss() }
                    }
                    ToolbarItem(placement: .bottomBar) {
                        Button("Find Similar Photos") {
                            findSimilar()
                            dismiss()
                        }
                    }
                }
        }
    }
}

private struct PhotoView: View {
    let photo: Photo
    let side: CGFloat
    var contentMode = ContentMode.fill
    @State private var image: CGImage?

    var body: some View {
        Color.clear
            .overlay {
                if let image { Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: contentMode) }
            }
            .clipped()
            .contentShape(Rectangle())
            .task(id: photo) { image = await PhotoLibrary.image(of: photo, side: side) }
    }
}
