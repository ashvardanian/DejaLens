//
// Copyright (c) Ash Vardanian
//

import SwiftUI

/// The photos closest to a phrase, or to another photo.
struct SearchView: View {
    let similar: Photo?
    let isReady: Bool
    @Binding var shown: Photo?
    let close: () -> Void
    @Environment(SearchModel.self) private var searchModel
    @Environment(PhotoLibrary.self) private var library
    @State private var phrase = ""
    @State private var found: [Photo] = []
    @FocusState private var isTyping: Bool

    private var isBrowsing: Bool { similar == nil && phrase.isEmpty }
    private var photos: [Photo] { isBrowsing ? library.photos : found }

    var body: some View {
        GeometryReader { screen in
            let isBesideStatusBar = screen.safeAreaInsets.top > 40
            if screen.size.width > screen.size.height {
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        header(isBesideStatusBar: isBesideStatusBar)
                        Spacer(minLength: 0)
                        shutter
                    }
                    .frame(width: 402)
                    matches(scale: 1)
                }
            }
            else {
                VStack(spacing: 0) {
                    header(isBesideStatusBar: isBesideStatusBar)
                    matches(scale: screen.size.width > 600 ? 1.5 : 1)
                    shutter
                }
            }
        }
        .onAppear { isTyping = similar == nil }
        .task(id: Work(input: phrase, isReady: isReady)) {
            guard similar == nil else { return }
            try? await Task.sleep(for: .milliseconds(100))
            guard isReady, !phrase.isEmpty, !Task.isCancelled else { return }
            let photos = await searchModel.photos(like: phrase)
            if !Task.isCancelled { found = photos }
        }
        .task(id: Work(input: similar, isReady: isReady)) {
            guard isReady, let similar, let image = await PhotoLibrary.image(of: similar, side: 768) else { return }
            let photos = await searchModel.photos(like: image)
            if !Task.isCancelled { found = photos }
        }
    }

    private func header(isBesideStatusBar: Bool) -> some View {
        VStack(alignment: .leading, spacing: 15) {
            Text(similar == nil ? "SEARCH" : "SIMILAR TO")
                .font(.caption.weight(.semibold))
                .tracking(1.25)
                .padding(.leading, -1)
                .accessibilityAddTraits(.isHeader)
            if let similar {
                PhotoView(photo: similar, side: 384)
                    .frame(width: 50, height: 50)
                    .accessibilityElement()
                    .accessibilityLabel("Photo")
            }
            else {
                TextField(
                    "Search with a phrase",
                    text: $phrase,
                    prompt: Text("Describe a photo").foregroundStyle(.white.opacity(0.6))
                )
                .font(.custom("Poppins-SemiBold", size: 33, relativeTo: .largeTitle))
                .tracking(-1.65)
                .submitLabel(.search)
                .focused($isTyping)
                .frame(minHeight: 50)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, isBesideStatusBar ? -7 : 8)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .topTrailing) {
            CloseButton(action: close).padding(.trailing, 15).offset(y: isBesideStatusBar ? -17 : 0)
        }
        .background {
            AraratView(frame: CGRect(x: -9, y: -42, width: 416, height: 416), opacity: 0.55)
                .overlay {
                    LinearGradient(
                        colors: [
                            Color(red: 20 / 255, green: 57 / 255, blue: 211 / 255, opacity: 0.24),
                            Color(red: 30 / 255, green: 60 / 255, blue: 212 / 255, opacity: 0.08),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
                .ignoresSafeArea()
        }
    }

    private func matches(scale: CGFloat) -> some View {
        VStack(spacing: 16) {
            HStack {
                Text(isBrowsing ? "All photos" : "Closest matches").systemFont(19)
                Spacer()
                Text(photos.count, format: .number.precision(.integerLength(2...))).systemFont(18)
            }
            .padding(.leading, 14)
            .padding(.trailing, 15)
            MatchesView(
                photos: photos,
                tile: CGSize(width: 110 * scale, height: 160 * scale),
                rowSpacing: 6,
                shown: $shown
            )
        }
        .padding(.top, 16)
    }

    private var shutter: some View {
        ShutterRow(title: "Back to camera") {
            searchModel.release()
            close()
        }
    }
}
