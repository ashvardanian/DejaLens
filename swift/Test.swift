//
// Copyright (c) Ash Vardanian
//

import CoreGraphics
import CoreLocation
import CoreVideo
import Foundation
import Testing
import USearch

@testable import DejaLens

/// A picture whose 24 × 24 grid of colored blocks depends only on the seed.
private func picture(seed: UInt64) -> CGImage {
    var state = seed &* 0x9E37_79B9_7F4A_7C15 | 1
    let context = CGContext(
        data: nil,
        width: 240,
        height: 240,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    )!
    for cell in 0 ..< 576 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        let (red, green, blue) = (state & 255, state >> 8 & 255, state >> 16 & 255)
        context.setFillColor(red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255, alpha: 1)
        context.fill(CGRect(x: cell % 24 * 10, y: cell / 24 * 10, width: 10, height: 10))
    }
    return context.makeImage()!
}

struct SearchEngineTests {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    private func engine() throws -> SearchEngine {
        try SearchEngine(checkpoint: SearchModel.checkpoint, directory: directory)
    }

    @Test func aPictureOfOneCornerFindsThePhotoItCameFromOnce() async throws {
        let engine = try engine()
        for start in stride(from: UInt64(0), to: 48, by: 8) {
            try await engine.insert((start ..< start + 8).map { (Key($0), picture(seed: $0)) })
        }
        let corner = try #require(picture(seed: 42).cropping(to: regions(width: 240, height: 240)[4]))
        let found = try await engine.search(corner)
        #expect(found.first == Key(42))
        #expect(Set(found).count == found.count)
        #expect(found.count >= SearchModel.wantedMatches)
        #expect(try await engine.search("a mug").count >= SearchModel.wantedMatches)
    }

    @Test func aNearbyPhotoOutsideTheBestThirtyIsFound() async throws {
        let engine = try engine()
        let keys = (UInt64(0) ..< 48).map { Key($0) }
        for start in stride(from: 0, to: 48, by: 8) {
            try await engine.insert((start ..< start + 8).map { (keys[$0], picture(seed: UInt64($0))) })
        }
        let best = try await engine.search(picture(seed: 42)).prefix(SearchModel.wantedMatches)
        let nearby = Set(keys).subtracting(best)
        #expect(nearby.count == 48 - SearchModel.wantedMatches)
        #expect(try await Set(engine.search(picture(seed: 42), among: nearby)) == nearby)
        #expect(try await Set(engine.search("a mug", among: nearby)) == nearby)
    }

    @Test func aReopenedIndexKeepsWhatWasSavedAndLacksTheRest() async throws {
        let photos = (0 ..< 2).map { Photo(id: "\($0)", edited: nil) }
        let interrupted = try engine()
        try await interrupted.insert([(photos[0].key, picture(seed: 0))])
        try await interrupted.save()
        try await interrupted.insert([(photos[1].key, picture(seed: 1))])

        let resumed = try engine()
        #expect(try await resumed.contains(photos[0]))
        #expect(try await !resumed.contains(photos[1]))
        try await resumed.insert([(photos[1].key, picture(seed: 1))])
        try await resumed.save()
        #expect(try await engine().search(picture(seed: 1)).first == photos[1].key)
    }

    @Test func anEditedPhotoGetsANewKey() {
        #expect(Photo(id: "a", edited: .distantPast).key != Photo(id: "a", edited: .now).key)
    }

    @Test(arguments: [(3024, 4032), (1, 1)]) func regionsStayInsideAndReachEveryCorner(width: Int, height: Int) {
        let whole = CGRect(x: 0, y: 0, width: width, height: height)
        let regions = regions(width: width, height: height)
        #expect(regions.first == whole)
        #expect(regions.allSatisfy { whole.contains($0) && $0.width >= 1 && $0.height >= 1 })
        #expect(regions.dropFirst().reduce(CGRect.null) { $0.union($1) } == whole)
    }
}

struct AreaTests {
    /// Photos taken this many kilometers north of the equator, and one taken nowhere known.
    private func photos(at kilometers: [Double]) -> [Photo] {
        let places = kilometers.map { CLLocation(latitude: $0 / 111, longitude: 0) }
        return (places + [nil]).enumerated().map { Photo(id: "\($0)", edited: nil, location: $1) }
    }

    private func area(accuracy: Double = 5, _ kilometers: [Double]) -> Area {
        let here = CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: 0, longitude: 0),
            altitude: 0,
            horizontalAccuracy: accuracy,
            verticalAccuracy: 0,
            timestamp: .now
        )
        return Area(around: here, among: photos(at: kilometers))
    }

    @Test func anAreaWidensUntilItHoldsEnoughPhotos() {
        let close = Array(repeating: 0.1, count: 9)
        #expect(area(close + [0.2, 1]).radius == Measurement(value: 500, unit: .meters))
        #expect(area(close + [5, 40]).radius == Measurement(value: 10, unit: .kilometers))
        #expect(area(close + [5, 40]).photos.count == 10)
        // Widening past the last photo would only make the area sound less near.
        #expect(area([0.1, 1]).radius == Measurement(value: 2, unit: .kilometers))
        #expect(area([60]).photos.isEmpty)
        // An approximate position may be kilometers off.
        #expect(area(accuracy: 3000, close + [0.2]).radius == Measurement(value: 10, unit: .kilometers))
    }
}

extension SearchEngine {
    /// Keeps every later call waiting until the gate opens.
    fileprivate func block(until gate: DispatchSemaphore, entered: AsyncStream<Void>.Continuation) {
        entered.finish()
        gate.wait()
    }
}

/// Photos named "0" to "7", the last four taken far from the others, and a stream of frames in place of the camera.
@MainActor struct HeldFrameTests {
    private static let places = [CLLocation(latitude: 0, longitude: 0), CLLocation(latitude: 9, longitude: 0)]
    let engine: SearchEngine
    let model: SearchModel
    let gate = DispatchSemaphore(value: 0)
    let frames = AsyncStream.makeStream(of: Camera.Frame.self)

    init() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        engine = try SearchEngine(checkpoint: SearchModel.checkpoint, directory: directory)
        model = SearchModel(engine: engine)
        let photos = (0 ..< 8).map { Photo(id: "\($0)", edited: nil, location: Self.places[$0 / 4]) }
        try await engine.insert(photos.map { ($0.key, picture(seed: UInt64($0.id)!)) })
        await model.index(photos)
        let (model, stream) = (model, frames.stream)
        Task { await model.follow(stream) }
    }

    private func blockEngine() async {
        let entered = AsyncStream.makeStream(of: Void.self)
        Task { [engine, gate] in await engine.block(until: gate, entered: entered.continuation) }
        for await _ in entered.stream {}
    }

    private func show(_ seed: UInt64) async {
        var pixels: CVPixelBuffer?
        CVPixelBufferCreate(nil, 240, 240, kCVPixelFormatType_32BGRA, nil, &pixels)
        CVPixelBufferLockBaseAddress(pixels!, [])
        CGContext(
            data: CVPixelBufferGetBaseAddress(pixels!),
            width: 240,
            height: 240,
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(pixels!),
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        )!.draw(picture(seed: seed), in: CGRect(x: 0, y: 0, width: 240, height: 240))
        CVPixelBufferUnlockBaseAddress(pixels!, [])
        frames.continuation.yield(Camera.Frame(pixels: pixels!))
        while model.newest?.pixels !== pixels { await Task.yield() }
    }

    @Test func aLiveResultArrivingAfterCaptureIsDropped() async throws {
        await blockEngine()
        await show(1)
        let live = try #require(model.showing)
        await show(2)
        model.hold()
        let held = try #require(model.showing)
        gate.signal()
        await live.value
        #expect(model.matches.first?.id != "1")
        await held.value
        #expect(model.matches.first?.id == "2")

        try await Task.sleep(for: .milliseconds(400))
        await show(3)
        #expect(model.showing == held, "A live frame was searched while another was held")
    }

    @Test func aHeldResultArrivingAfterReleaseIsDropped() async throws {
        await show(1)
        await model.showing?.value
        await blockEngine()
        await show(2)
        model.hold()
        let held = try #require(model.showing)
        model.release()
        gate.signal()
        await held.value
        #expect(model.held == nil)
        #expect(model.matches.first?.id == "1")

        try await Task.sleep(for: .milliseconds(400))
        await show(3)
        await model.showing?.value
        #expect(model.matches.first?.id == "3")
    }
    @Test func aResultForTheOldAreaIsDropped() async throws {
        model.look(around: Self.places[0])
        await blockEngine()
        await show(1)
        let old = try #require(model.showing)
        model.look(around: Self.places[1])
        gate.signal()
        await old.value
        #expect(model.matches.isEmpty)

        model.hold()
        await model.showing?.value
        #expect(Set(model.matches.map(\.id)) == ["4", "5", "6", "7"])
        model.look(around: Self.places[0])
        await model.showing?.value
        #expect(Set(model.matches.map(\.id)) == ["0", "1", "2", "3"], "The held frame ignored the new area")
    }
}
