/**
 *  @file swift/SearchView.swift
 *  @author Ash Vardanian
 *  @date April 22, 2024
 *  @brief The photos closest to a phrase or to another photo.
 *
 *  The phrase and its results last only as long as this screen. A new subject cancels the search for
 *  the last one, whose results are dropped. An empty phrase shows the whole library,
 *  newest first.
 */

import SwiftUI

/// The photos closest to a phrase, or to another photo.
struct SearchView: View {
    let subject: Subject
    @Environment(SearchModel.self) private var searchModel
    @Environment(PhotoLibrary.self) private var library
    @Environment(Navigation.self) private var navigation
    @Environment(\.screenLayout) private var layout
    @State private var found: [Photo] = []
    @FocusState private var isTyping: Bool

    private var isBrowsing: Bool { subject == .phrase("") }
    private var photos: [Photo] { isBrowsing ? library.photos : found }

    var body: some View {
        Group {
            if layout.isWide {
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        header
                        Spacer(minLength: 0)
                        shutter
                    }
                    .frame(width: 402)
                    matches
                }
            }
            else {
                VStack(spacing: 0) {
                    header
                    matches
                    shutter
                }
            }
        }
        .onAppear { if case .phrase = subject { isTyping = true } }
        .task(id: subject) {
            guard !isBrowsing, let photos = try? await searchModel.photos(like: subject) else { return }
            found = photos
        }
    }

    private func title(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .tracking(1.25)
            .padding(.leading, -1)
            .accessibilityAddTraits(.isHeader)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 15) {
            switch subject {
            case .similar(let photo):
                title("SIMILAR TO")
                PhotoView(photo: photo, size: .thumbnail)
                    .frame(width: 50, height: 50)
                    .accessibilityElement()
                    .accessibilityLabel("Photo")
            case .phrase(let phrase):
                title("SEARCH")
                TextField(
                    "Search with a phrase",
                    text: Binding {
                        phrase
                    } set: {
                        navigation.type($0)
                    },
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
        .padding(.top, layout.isBesideStatusBar ? -7 : 8)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .topTrailing) {
            CloseButton { navigation.show(.live) }.padding(.trailing, 15).offset(y: layout.isBesideStatusBar ? -17 : 0)
        }
        .background {
            AraratView(frame: CGRect(x: -9, y: -42, width: 416, height: 416), opacity: 0.55)
                .overlay {
                    LinearGradient(colors: Color.headerShades, startPoint: .top, endPoint: .bottom)
                }
                .ignoresSafeArea()
        }
    }

    private var matches: some View {
        VStack(spacing: 16) {
            HStack {
                Text(isBrowsing ? "All photos" : "Closest matches").systemFont(19)
                Spacer()
                Text(photos.count, format: .number.precision(.integerLength(2...))).systemFont(18)
            }
            .padding(.leading, 14)
            .padding(.trailing, 15)
            MatchesView(photos: photos, tile: CGSize(width: 110, height: 160), rowSpacing: 6)
        }
        .padding(.top, 16)
    }

    private var shutter: some View {
        ShutterRow(title: "Back to camera") {
            searchModel.release()
            navigation.show(.live)
        }
    }
}
