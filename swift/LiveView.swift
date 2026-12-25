/**
 *  @file swift/LiveView.swift
 *  @author Ash Vardanian
 *  @date April 29, 2024
 *  @brief The camera or a held frame, above the photos that look like it.
 *
 *  The camera runs only while this screen is visible, the app is active and no photo is open over it.
 *  It keeps running behind a held frame, so clearing that frame returns to a live picture at once.
 *
 *  - The live view and the held frame leave the screen whenever the app is not active, because iOS then
 *    saves a picture of the screen to disk.
 *  - Only the middle square of a frame is compared; the focus marks are a decoration.
 *  - With VoiceOver or Switch Control, one activation clears a held frame instead of two quick taps.
 */

import SwiftUI

/// What the camera sees, or the frame held instead of it, above the photos that look like it.
struct LiveView: View {
    private enum CameraState {
        case opening, open(Camera), failed(String)
    }

    /// What the upper part of the screen shows.
    private enum Sight {
        case nothing, live(Camera), held(Exposure), failed(String)
    }

    @Environment(SearchModel.self) private var searchModel
    @Environment(Navigation.self) private var navigation
    @Environment(\.screenLayout) private var layout
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverEnabled
    @Environment(\.accessibilitySwitchControlEnabled) private var isSwitchControlEnabled
    @State private var camera = CameraState.opening
    /// Forgotten after 360 milliseconds without a second one.
    @State private var firstTap: Date?
    /// Where the matches begin, which every backdrop fades towards.
    @State private var matchesTop: CGFloat = 0

    private var isRunning: Bool { scenePhase == .active && navigation.largePhoto == nil }

    private var openCamera: Camera? {
        guard case .open(let camera) = camera else { return nil }
        return camera
    }

    private var sight: Sight {
        switch (searchModel.compared, camera) {
        case (.live, .failed(let failure)): .failed(failure)
        // The system stores a picture of a hidden app on disk, so nothing the camera saw may be in it.
        case _ where scenePhase != .active: .nothing
        case (.held(let exposure), _): .held(exposure)
        case (.live, .open(let camera)): .live(camera)
        case (.live, .opening): .nothing
        }
    }

    var body: some View {
        let stack = layout.isWide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        stack {
            VStack(spacing: 0) {
                header
                GeometryReader { area in
                    picture(in: area.size).frame(width: area.size.width, height: area.size.height)
                }
            }
            .background(alignment: .top) { if layout.isWide { backdrop.ignoresSafeArea() } }
            VStack(spacing: 0) {
                heading
                MatchesView(photos: searchModel.matches, tile: CGSize(width: 80, height: 82), rowSpacing: 5)
                    .frame(height: layout.isWide ? nil : 2 * 82 * layout.tileScale + 5)
                shutter
            }
            .frame(width: layout.isWide ? 402 : nil)
            .onGeometryChange(for: CGFloat.self) {
                $0.frame(in: .global).minY
            } action: {
                matchesTop = $0
            }
        }
        .background(alignment: .top) { if !layout.isWide { backdrop.ignoresSafeArea() } }
        .task(id: isRunning) {
            guard isRunning, await searchModel.openedEngine() != nil else { return }
            do {
                let camera =
                    if let openCamera { openCamera }
                    else { try await Camera.open() }
                self.camera = .open(camera)
                await searchModel.follow(camera.frames())
            }
            catch { camera = .failed(error.localizedDescription) }
        }
        .task(id: firstTap) {
            guard firstTap != nil, (try? await Task.sleep(for: .milliseconds(360))) != nil else { return }
            firstTap = nil
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("Déjà\(Text("Lens").foregroundStyle(Color.marigold))")
                .font(.custom("Poppins-SemiBold", size: 25, relativeTo: .title))
                .tracking(-1.55)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            if case .live = sight {
                Circle().fill(Color.vermilion).frame(width: 8, height: 8)
                Text("LIVE").font(.caption.weight(.semibold)).tracking(1.25)
            }
        }
        .frame(minHeight: 32)
        .padding(.leading, 23)
        .padding(.trailing, 32)
        .padding(.top, layout.isBesideStatusBar ? -9 : 5)
    }

    @ViewBuilder private func picture(in area: CGSize) -> some View {
        switch sight {
        case .nothing: EmptyView()
        case .live:
            FocusMarks()
                .stroke(.white, lineWidth: 2)
                .frame(width: 186, height: min(282, area.height - 2))
                .padding(1)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .accessibilityHidden(true)
        case .held(let exposure):
            HeldExposure(exposure: exposure)
                .scaleEffect(min(area.width / 402, area.height / 384, 1.5))
                .offset(y: 4)
        case .failed(let failure):
            Text(failure).systemFont(17, .regular).multilineTextAlignment(.center).padding(.horizontal, 40)
        }
    }

    /// The live view, or cobalt behind a held frame, fading into the matches unless they are beside it.
    private var backdrop: some View {
        ZStack(alignment: .top) {
            switch sight {
            case .nothing, .failed: EmptyView()
            case .live(let camera):
                CameraPreview(camera: camera)
                    .overlay(alignment: .top) { fade(.cameraShade, .clear, height: 164) }
                    .overlay(alignment: .bottom) {
                        if !layout.isWide {
                            ZStack(alignment: .bottom) {
                                fade(.clear, .midnight, height: 354)
                                fade(.clear, .midnight.opacity(0.74), height: 240)
                            }
                        }
                    }
                    .frame(height: layout.isWide ? nil : matchesTop + 201)
            case .held:
                AraratView(frame: CGRect(x: -54, y: -69, width: 550, height: 550), opacity: 0.79)
                    .overlay(alignment: .top) { fade(.artShade, .clear, height: 166) }
                    .overlay(alignment: .bottom) { if !layout.isWide { fade(.clear, .midnight, height: 293) } }
                    .frame(height: layout.isWide ? nil : matchesTop + 45)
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
            SearchButton(title: "Search") { navigation.show(.search(.phrase(""))) }
        }
        .padding(.leading, 16)
        .padding(.trailing, 21)
        .padding(.bottom, 2)
    }

    @ViewBuilder private var shutter: some View {
        switch searchModel.compared {
        case .live:
            ShutterRow(title: "Hold frame", action: hold).disabled(openCamera == nil)
        case .held:
            ShutterRow(
                title: "Double-tap to clear",
                symbol: firstTap == nil ? "lock" : "refresh",
                color: firstTap == nil ? .marigold : .white,
                action: tapHeld
            )
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Clear the held frame")
        }
    }

    private func hold() {
        guard let exposure = openCamera?.exposure else { return }
        withAnimation(.easeOut(duration: 0.235)) { searchModel.hold(exposure) }
    }

    /// Clears on the second tap, or at once where a double tap already means one activation.
    private func tapHeld() {
        guard firstTap != nil || isVoiceOverEnabled || isSwitchControlEnabled else {
            firstTap = .now
            return
        }
        firstTap = nil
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
    let exposure: Exposure

    private var time: String {
        exposure.date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
    }

    var body: some View {
        VStack(spacing: 0) {
            Image(decorative: exposure.image, scale: 1)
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
        .shadow(color: .printShadow, radius: 12.5, y: 11)
        .rotationEffect(.degrees(-3.3))
        .accessibilityElement()
        .accessibilityLabel("Frame held at \(time)")
    }
}
