/**
 *  @file swift/ContentView.swift
 *  @author Ash Vardanian
 *  @date April 13, 2024
 *  @brief Switches between the live and search screens, and holds the views they share.
 *
 *  This view only starts and stops the long work of `SearchModel` and `PhotoLibrary`: changing screens
 *  interrupts none of it, and hiding the app cancels indexing until it is shown again. The views below
 *  find what they share in the environment: the two models, `Navigation` and the `ScreenLayout`.
 *
 *  The held frame belongs to `SearchModel`, which is why it is still there after the search screen's X.
 *  "Back to camera" lets it go.
 */

import SwiftUI

enum Screen {
    case live, search(Subject)
}

/// Where the person is in the app: the screen, and the photo opened over it.
@MainActor @Observable
final class Navigation {
    var screen = Screen.live
    var largePhoto: Photo?

    func show(_ screen: Screen) {
        withAnimation(.easeOut(duration: 0.215)) { self.screen = screen }
    }

    /// Ignores a text field that reports its text after the search was closed.
    func type(_ phrase: String) {
        if case .search(.phrase) = screen { screen = .search(.phrase(phrase)) }
    }
}

struct ContentView: View {
    @Environment(SearchModel.self) private var searchModel
    @Environment(PhotoLibrary.self) private var library
    @Environment(\.scenePhase) private var scenePhase
    @State private var navigation = Navigation()

    var body: some View {
        GeometryReader { screen in
            ZStack {
                Color.midnight.ignoresSafeArea()
                switch navigation.screen {
                case .live: LiveView()
                case .search(let subject): SearchView(subject: subject)
                }
            }
            .environment(\.screenLayout, ScreenLayout(size: screen.size, topInset: screen.safeAreaInsets.top))
        }
        .ignoresSafeArea(.keyboard)
        .fullScreenCover(item: $navigation.largePhoto) { LargePhotoView(photo: $0) }
        .environment(navigation)
        .foregroundStyle(.white)
        .tint(.marigold)
        .preferredColorScheme(.dark)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .task { await searchModel.open() }
        .task { await library.open() }
        .task(id: scenePhase, priority: .utility) {
            if scenePhase == .active { await searchModel.index(library) }
        }
    }
}

// MARK: - Shared Style

extension Color {
    static let midnight = Color(0x0C1325)
    static let cobalt = Color(0x304EDC)
    static let marigold = Color(0xFFC443)
    static let ivory = Color(0xFFFBF0)
    static let vermilion = Color(0xFF5429)

    /// Laid over the camera, the art and the search header, to keep text on them readable.
    static let cameraShade = Color(0x061230, opacity: 0.85)
    static let artShade = Color(0x0326A5, opacity: 0.32)
    static let headerShades = [Color(0x1439D3, opacity: 0.24), Color(0x1E3CD4, opacity: 0.08)]
    static let printShadow = Color(0x061A22, opacity: 0.4)
    static let markShadow = Color(0x04061D, opacity: 0.35)

    private init(_ hex: Int, opacity: Double = 1) {
        func channel(_ shift: Int) -> Double { Double(hex >> shift & 0xFF) / 255 }
        self.init(red: channel(16), green: channel(8), blue: channel(0), opacity: opacity)
    }
}

/// The system font at a size between the standard text styles, still following Dynamic Type.
private struct ScaledSystemFont: ViewModifier {
    @ScaledMetric var size: CGFloat
    let weight: Font.Weight

    func body(content: Content) -> some View { content.font(.system(size: size, weight: weight)) }
}

extension View {
    func systemFont(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> some View {
        modifier(ScaledSystemFont(size: size, weight: weight))
    }
}

/// How the screens fit the window, worked out once for all of them.
struct ScreenLayout {
    var size = CGSize.zero
    var topInset: CGFloat = 0

    /// Whether a notch or Dynamic Island makes the status bar tall enough for a header to move up into it.
    var isBesideStatusBar: Bool { topInset > 40 }

    var isWide: Bool { size.width > size.height }

    /// Larger tiles on an iPad in portrait, where the drawn ones would look tiny.
    var tileScale: CGFloat { size.width > 600 && !isWide ? 1.5 : 1 }
}

extension EnvironmentValues {
    @Entry var screenLayout = ScreenLayout()
}

// MARK: - Shared Views

/// Ararat in cobalt, stretched with the width it is drawn for on a phone 402 points wide.
struct AraratView: View {
    let frame: CGRect
    let opacity: Double

    var body: some View {
        GeometryReader { area in
            let stretch = area.size.width / 402
            Color.cobalt
                .overlay(alignment: .topLeading) {
                    Image("ararat")
                        .resizable()
                        .frame(width: frame.width * stretch, height: frame.height)
                        .offset(x: frame.minX * stretch, y: frame.minY)
                        .opacity(opacity)
                        .blendMode(.luminosity)
                }
                .clipped()
                .compositingGroup()
        }
        .accessibilityHidden(true)
    }
}

/// The matching photos, or the reason there are none.
struct MatchesView: View {
    let photos: [Photo]
    /// The narrowest tile and its exact height, as drawn for a phone.
    let tile: CGSize
    let rowSpacing: CGFloat
    @Environment(Navigation.self) private var navigation
    @Environment(SearchModel.self) private var searchModel
    @Environment(PhotoLibrary.self) private var library
    @Environment(\.screenLayout) private var layout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if case .failed(let failure, _) = searchModel.engine {
            notice("Search is unavailable. \(failure)")
        }
        else if library.access == .denied || library.access == .restricted {
            notice("Allow access in Settings to search your photos. They never leave this phone.") {
                Link("Open Settings", destination: URL(string: UIApplication.openSettingsURLString)!)
            }
        }
        else if library.access != .notDetermined, library.photos.isEmpty {
            notice("There are no photos to search yet.") { choosePhotos }
        }
        else {
            ScrollView {
                let columns = [GridItem(.adaptive(minimum: tile.width * layout.tileScale), spacing: 6)]
                LazyVGrid(columns: columns, spacing: rowSpacing) {
                    ForEach(photos) { photo in
                        Button {
                            navigation.largePhoto = photo
                        } label: {
                            PhotoView(photo: photo, size: .thumbnail).frame(height: tile.height * layout.tileScale)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Photo")
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.34), value: photos)
                choosePhotos
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.immediately)
            .padding(.horizontal, 14)
        }
    }

    @ViewBuilder private var choosePhotos: some View {
        if library.access == .limited {
            Button("Choose more photos") { library.chooseAccessiblePhotos() }
        }
    }

    private func notice(_ text: LocalizedStringKey, @ViewBuilder action: () -> some View = { EmptyView() }) -> some View
    {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(text)
                action().foregroundStyle(Color.marigold)
            }
            .systemFont(17, .regular)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
        }
    }
}

/// The round button between its metering ticks, under the progress of indexing.
struct ShutterRow: View {
    let title: LocalizedStringKey
    /// The badge that tells a held frame from the live ones.
    var symbol: String?
    var color = Color.marigold
    let action: () -> Void
    @Environment(SearchModel.self) private var searchModel
    @Environment(PhotoLibrary.self) private var library

    private var isIndexing: Bool {
        if case .failed = searchModel.engine {
            false
        }
        else {
            searchModel.indexedCount < library.photos.count
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if isIndexing {
                    Text("Indexed \(searchModel.indexedCount) of \(library.photos.count) photos")
                        .font(.caption.monospacedDigit())
                }
                Color.clear.frame(height: 22)
            }
            .fixedSize(horizontal: false, vertical: true)
            Button(action: action) {
                VStack(spacing: 8) {
                    shutter
                    Text(title).systemFont(14, .medium)
                }
            }
            .buttonStyle(.plain)
            .background(alignment: .top) { ticks.frame(height: 90) }
            .padding(.bottom, 7)
        }
        .frame(maxWidth: .infinity)
    }

    private var shutter: some View {
        Circle()
            .fill(color)
            .padding(7)
            .overlay {
                Image("mark")
                    .clipShape(.circle)
                    .shadow(color: .markShadow, radius: 1.2, y: 2.3)
            }
            .overlay(alignment: .bottomTrailing) {
                if let symbol {
                    Image(symbol)
                        .font(.system(size: 14.5))
                        .foregroundStyle(Color.midnight)
                        .frame(width: 28, height: 28)
                        .background(color, in: .circle)
                        .padding(5)
                }
            }
            .frame(width: 88, height: 88)
    }

    private var ticks: some View {
        HStack(spacing: 7.8) {
            ForEach(-12 ..< 12) { index in
                let step = index < 0 ? -index - 1 : index
                Rectangle()
                    .fill(step == 0 ? Color.marigold.opacity(0.95) : .white.opacity(0.35))
                    .frame(width: 1.2, height: step.isMultiple(of: 4) ? 14 : 6)
                    .padding(.leading, index == 0 ? 128 : 0)
            }
        }
        .fixedSize()
        .accessibilityHidden(true)
    }
}

/// One photo to show to someone, with the search for similar ones a tap away.
private struct LargePhotoView: View {
    let photo: Photo
    @Environment(Navigation.self) private var navigation

    var body: some View {
        VStack(spacing: 0) {
            CloseButton { navigation.largePhoto = nil }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, 15)
            PhotoView(photo: photo, size: .large, contentMode: .fit)
                .accessibilityElement()
                .accessibilityLabel("Photo")
            SearchButton(title: "Find similar") {
                navigation.screen = .search(.similar(photo))
                navigation.largePhoto = nil
            }
        }
        .foregroundStyle(.white)
        .background(Color.midnight)
    }
}

struct CloseButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image("close").font(.system(size: 23)).frame(width: 44, height: 44).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close")
    }
}

struct SearchButton: View {
    let title: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image("search").systemFont(18.5, .regular).frame(minWidth: 22)
                Text(title).systemFont(17)
            }
            .frame(minHeight: 52)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

struct PhotoView: View {
    let photo: Photo
    let size: PictureSize
    var contentMode = ContentMode.fill
    @State private var image: CGImage?

    var body: some View {
        Color.clear
            .overlay {
                if let image { Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: contentMode) }
            }
            .clipped()
            .contentShape(Rectangle())
            .task(id: photo) { image = await photo.image(size) }
    }
}
