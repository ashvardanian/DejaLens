//
// Copyright (c) Ash Vardanian
//

import SwiftUI

/// What the camera sees, or the frame held instead of it, above the photos that look like it.
struct LiveView: View {
    let isRunning: Bool
    @Binding var shown: Photo?
    let search: () -> Void
    @Environment(SearchModel.self) private var searchModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverEnabled
    @Environment(\.accessibilitySwitchControlEnabled) private var isSwitchControlEnabled
    @State private var camera: Camera?
    @State private var failure: String?
    @State private var isWaitingForSecondTap = false
    /// Where the matches begin, which every backdrop fades towards.
    @State private var matchesTop: CGFloat = 0

    /// The system stores a picture of a hidden app on disk, so nothing the camera saw may be in it.
    private var held: CGImage? { scenePhase == .active ? searchModel.held : nil }
    private var isLive: Bool { scenePhase == .active && camera != nil && searchModel.held == nil }

    var body: some View {
        GeometryReader { screen in
            let isWide = screen.size.width > screen.size.height
            let scale: CGFloat = !isWide && screen.size.width > 600 ? 1.5 : 1
            let tile = CGSize(width: 80 * scale, height: 82 * scale)
            let layout = isWide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                scene(isBesideStatusBar: screen.safeAreaInsets.top > 40)
                    .background(alignment: .top) { if isWide { backdrop(isWide: true).ignoresSafeArea() } }
                VStack(spacing: 0) {
                    heading
                    MatchesView(photos: searchModel.matches, tile: tile, rowSpacing: 5, shown: $shown)
                        .frame(height: isWide ? nil : 2 * tile.height + 5)
                    shutter
                }
                .frame(width: isWide ? 402 : nil)
                .onGeometryChange(for: CGFloat.self) {
                    $0.frame(in: .global).minY
                } action: {
                    matchesTop = $0
                }
            }
            .background(alignment: .top) { if !isWide { backdrop(isWide: false).ignoresSafeArea() } }
        }
        .task(id: isRunning) {
            guard isRunning else { return }
            do {
                if camera == nil { camera = try await Camera.open() }
                if let camera { await searchModel.follow(camera.frames()) }
            }
            catch { failure = error.localizedDescription }
        }
        .task(id: isWaitingForSecondTap) {
            guard isWaitingForSecondTap else { return }
            try? await Task.sleep(for: .milliseconds(360))
            isWaitingForSecondTap = false
        }
    }

    private func scene(isBesideStatusBar: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Déjà\(Text("Lens").foregroundStyle(Color.marigold))")
                    .font(.custom("Poppins-SemiBold", size: 25, relativeTo: .title))
                    .tracking(-1.55)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if isLive {
                    Circle().fill(Color(red: 1, green: 84 / 255, blue: 41 / 255)).frame(width: 8, height: 8)
                    Text("LIVE").font(.caption.weight(.semibold)).tracking(1.25)
                }
            }
            .frame(minHeight: 32)
            .padding(.leading, 23)
            .padding(.trailing, 32)
            .padding(.top, isBesideStatusBar ? -9 : 5)
            GeometryReader { area in
                Group {
                    if let held {
                        HeldExposure(image: held, date: searchModel.heldAt)
                            .scaleEffect(min(area.size.width / 402, area.size.height / 384, 1.5))
                            .offset(y: 4)
                    }
                    else if let failure {
                        Text(failure).systemFont(17, .regular).multilineTextAlignment(.center).padding(.horizontal, 40)
                    }
                    else if isLive {
                        FocusMarks()
                            .stroke(.white, lineWidth: 2)
                            .frame(width: 186, height: min(282, area.size.height - 2))
                            .padding(1)
                            .frame(maxHeight: .infinity, alignment: .bottom)
                            .accessibilityHidden(true)
                    }
                }
                .frame(width: area.size.width, height: area.size.height)
            }
        }
    }

    /// The live view, or cobalt behind a held frame, fading into the matches unless they are beside it.
    private func backdrop(isWide: Bool) -> some View {
        ZStack(alignment: .top) {
            if held != nil {
                AraratView(frame: CGRect(x: -54, y: -69, width: 550, height: 550), opacity: 0.79)
                    .overlay(alignment: .top) {
                        fade(Color(red: 3 / 255, green: 38 / 255, blue: 165 / 255, opacity: 0.32), .clear, height: 166)
                    }
                    .overlay(alignment: .bottom) { if !isWide { fade(.clear, .midnight, height: 293) } }
                    .frame(height: isWide ? nil : matchesTop + 45)
            }
            else if isLive, let camera {
                CameraPreview(camera: camera)
                    .overlay(alignment: .top) {
                        fade(Color(red: 6 / 255, green: 18 / 255, blue: 48 / 255, opacity: 0.85), .clear, height: 164)
                    }
                    .overlay(alignment: .bottom) {
                        if !isWide {
                            ZStack(alignment: .bottom) {
                                fade(.clear, .midnight, height: 354)
                                fade(.clear, .midnight.opacity(0.74), height: 240)
                            }
                        }
                    }
                    .frame(height: isWide ? nil : matchesTop + 201)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .clipped()
        .accessibilityHidden(true)
    }

    private func fade(_ top: Color, _ bottom: Color, height: CGFloat) -> some View {
        LinearGradient(colors: [top, bottom], startPoint: .top, endPoint: .bottom).frame(height: height)
    }

    private var heading: some View {
        HStack {
            Text("^[\(searchModel.matches.count) match](inflect: true)").systemFont(19)
            Spacer()
            SearchButton(title: "Search", action: search)
        }
        .padding(.leading, 16)
        .padding(.trailing, 21)
        .padding(.bottom, 2)
    }

    @ViewBuilder private var shutter: some View {
        if searchModel.held == nil {
            ShutterRow(title: "Hold frame") {
                withAnimation(.easeOut(duration: 0.235)) { searchModel.hold() }
            }
            .disabled(camera == nil)
        }
        else {
            ShutterRow(
                title: "Double-tap to clear",
                symbol: isWaitingForSecondTap ? "refresh" : "lock",
                color: isWaitingForSecondTap ? .white : .marigold,
                action: tapHeld
            )
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Clear the held frame")
        }
    }

    /// Clears on the second tap, or at once where a double tap already means one activation.
    private func tapHeld() {
        guard isWaitingForSecondTap || isVoiceOverEnabled || isSwitchControlEnabled else {
            isWaitingForSecondTap = true
            return
        }
        isWaitingForSecondTap = false
        withAnimation(.easeOut(duration: 0.14)) { searchModel.release() }
    }
}

/// The corners of a frame.
private struct FocusMarks: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            for (x, inwardX) in [(rect.minX, 18.0), (rect.maxX, -18.0)] {
                for (y, inwardY) in [(rect.minY, 18.0), (rect.maxY, -18.0)] {
                    path.move(to: CGPoint(x: x + inwardX, y: y))
                    path.addLine(to: CGPoint(x: x, y: y))
                    path.addLine(to: CGPoint(x: x, y: y + inwardY))
                }
            }
        }
    }
}

/// The held frame as a tilted print with the time it was taken.
private struct HeldExposure: View {
    let image: CGImage
    let date: Date

    private var time: String {
        date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
    }

    var body: some View {
        VStack(spacing: 0) {
            Image(decorative: image, scale: 1)
                .resizable()
                .scaledToFill()
                .frame(width: 282, height: 293)
                .clipped()
                .padding(.top, 10)
            HStack(spacing: 8) {
                Image("lock").font(.system(size: 13)).frame(width: 16)
                Text("FRAME HELD").font(.system(size: 11, weight: .semibold)).tracking(1.25)
                Spacer()
                Text(time).font(.system(size: 14, weight: .semibold))
            }
            .padding(.leading, 17)
            .padding(.trailing, 18)
            .frame(maxHeight: .infinity)
        }
        .foregroundStyle(Color.midnight)
        .frame(width: 302, height: 344)
        .background(Color.ivory, in: .rect(cornerRadius: 1))
        .compositingGroup()
        .shadow(color: Color(red: 6 / 255, green: 26 / 255, blue: 34 / 255, opacity: 0.4), radius: 12.5, y: 11)
        .rotationEffect(.degrees(-3.3))
        .accessibilityElement()
        .accessibilityLabel("Frame held at \(time)")
    }
}
