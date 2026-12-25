//
// Copyright (c) Ash Vardanian
//

import SwiftUI

struct ContentView: View {
    @Environment(SearchModel.self) private var searchModel
    @Environment(PhotoLibrary.self) private var library
    @Environment(\.scenePhase) private var scenePhase
    @State private var isSearching = false
    @State private var similar: Photo?
    @State private var shown: Photo?

    private var isReady: Bool { searchModel.engine != nil && scenePhase == .active }

    var body: some View {
        ZStack {
            Color.midnight.ignoresSafeArea()
            if isSearching {
                SearchView(similar: similar, isReady: isReady, shown: $shown) {
                    withAnimation(.easeOut(duration: 0.215)) { isSearching = false }
                }
            }
            else {
                LiveView(isRunning: isReady && shown == nil, shown: $shown) {
                    similar = nil
                    withAnimation(.easeOut(duration: 0.215)) { isSearching = true }
                }
            }
        }
        .ignoresSafeArea(.keyboard)
        .fullScreenCover(item: $shown) { photo in
            LargePhotoView(photo: photo) {
                similar = photo
                isSearching = true
            }
        }
        .foregroundStyle(.white)
        .tint(.marigold)
        .preferredColorScheme(.dark)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .task { await searchModel.open() }
        .task { await library.open() }
        .task(id: Work(input: library.photos, isReady: isReady), priority: .utility) {
            if isReady { await searchModel.index(library.photos) }
        }
    }
}

/// Changes restart the work, and hiding the app stops it.
struct Work<Input: Equatable>: Equatable {
    let input: Input
    let isReady: Bool
}

extension Color {
    static let midnight = Color(red: 12 / 255, green: 19 / 255, blue: 37 / 255)
    static let cobalt = Color(red: 48 / 255, green: 78 / 255, blue: 220 / 255)
    static let marigold = Color(red: 1, green: 196 / 255, blue: 67 / 255)
    static let ivory = Color(red: 1, green: 251 / 255, blue: 240 / 255)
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
    /// The narrowest tile and its exact height.
    let tile: CGSize
    let rowSpacing: CGFloat
    @Binding var shown: Photo?
    @Environment(SearchModel.self) private var searchModel
    @Environment(PhotoLibrary.self) private var library
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let failure = searchModel.failure {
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
                let columns = [GridItem(.adaptive(minimum: tile.width), spacing: 6)]
                LazyVGrid(columns: columns, spacing: rowSpacing) {
                    ForEach(photos) { photo in
                        Button {
                            shown = photo
                        } label: {
                            PhotoView(photo: photo, side: 384).frame(height: tile.height)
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

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if searchModel.failure == nil, searchModel.indexedCount < library.photos.count {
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
                    .shadow(color: Color(red: 0.015, green: 0.023, blue: 0.115, opacity: 0.35), radius: 1.2, y: 2.3)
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
    let findSimilar: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            CloseButton { dismiss() }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, 15)
            PhotoView(photo: photo, side: 1536, contentMode: .fit)
                .accessibilityElement()
                .accessibilityLabel("Photo")
            SearchButton(title: "Find similar") {
                findSimilar()
                dismiss()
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
