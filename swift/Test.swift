/**
 *  @file swift/Test.swift
 *  @author Ash Vardanian
 *  @date December 24, 2026
 *  @brief Tests for searching, indexing, nearby areas and held frames.
 *
 *  They need a checkpoint in the app, but not a trained one: a picture is searched for by itself or by
 *  one of its own regions, which match exactly under any weights. Pictures are drawn from a seed and
 *  camera frames come from a stream, so no test needs a camera or a photo library.
 *
 *  The held-frame tests block the engine with a semaphore, which makes a result arrive late on purpose.
 */

import CoreGraphics
import CoreLocation
import CoreVideo
import Foundation
import Testing
import USearch

@testable import DejaLens

/// A picture whose 24 × 24 grid of colored blocks depends only on the seed.
private func picture(seed: UInt64) -> CGImage {
    // A xorshift generator, started from the seed times the golden ratio so that close seeds differ.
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
    for cell in 0 ..< 24 * 24 {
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

    @Test @MainActor func aFailedSearchIsAskedAgain() async throws {
        let model = SearchModel(engine: .failed("A failed search", retried: try engine()))
        _ = try await model.photos(like: .phrase("a mug"))
        guard case .ready = model.engine else {
            Issue.record("The engine that answered still counts as failed")
            return
        }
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
        let kilometersPerDegree = 111.0
        let places = kilometers.map { CLLocation(latitude: $0 / kilometersPerDegree, longitude: 0) }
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

/// Photos named "0" to "7", the last four taken far from the others, and a drawn picture in place of the camera.
@MainActor final class HeldFrameTests {
    private static let places = [CLLocation(latitude: 0, longitude: 0), CLLocation(latitude: 9, longitude: 0)]
    private let engine: SearchEngine
    private let model: SearchModel
    /// What the camera delivers a hundred times a second, or nil while it delivers nothing.
    private var frame: Camera.Frame?

    init() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        engine = try SearchEngine(checkpoint: SearchModel.checkpoint, directory: directory)
        model = SearchModel(engine: .ready(engine))
        let photos = (0 ..< 8).map { Photo(id: "\($0)", edited: nil, location: Self.places[$0 / 4]) }
        try await engine.insert(photos.map { ($0.key, picture(seed: UInt64($0.id)!)) })
        let indexing = Task { [model] in await model.index(PhotoLibrary(photos: photos)) }
        try await wait { self.model.indexedCount == photos.count }
        indexing.cancel()

        let frames = AsyncStream.makeStream(of: Camera.Frame.self, bufferingPolicy: .bufferingNewest(1))
        Task { [model] in await model.follow(frames.stream) }
        Task { [weak self] in
            while let self {
                if let frame { frames.continuation.yield(frame) }
                try? await Task.sleep(for: .milliseconds(10))
            }
            frames.continuation.finish()
        }
    }

    private func wait(until isTrue: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(20)
        while !isTrue() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    /// Returns once the engine has answered what was asked before and is blocked.
    private func blockEngine() async -> DispatchSemaphore {
        let gate = DispatchSemaphore(value: 0)
        let entered = AsyncStream.makeStream(of: Void.self)
        Task { [engine] in await engine.block(until: gate, entered: entered.continuation) }
        for await _ in entered.stream {}
        return gate
    }

    /// Lets the engine answer the one search that waits behind the gate, and blocks it again.
    private func answerOne(behind gate: DispatchSemaphore) async throws -> DispatchSemaphore {
        async let next = blockEngine()
        try await Task.sleep(for: .milliseconds(100))
        gate.signal()
        let nextGate = await next
        try await Task.sleep(for: .milliseconds(100))
        return nextGate
    }

    private func exposure(_ seed: UInt64) -> Exposure { Exposure(image: picture(seed: seed), date: .now) }

    private func see(_ seed: UInt64) async throws {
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
        frame = Camera.Frame(pixels: pixels!)
        // Longer than the pause between live searches.
        try await Task.sleep(for: .milliseconds(400))
    }

    @Test func aLiveResultArrivingAfterCaptureIsDropped() async throws {
        var gate = await blockEngine()
        try await see(1)
        model.hold(exposure(2))
        gate = try await answerOne(behind: gate)
        #expect(model.matches.isEmpty)
        gate.signal()
        try await wait { !self.model.matches.isEmpty }
        #expect(model.matches.first?.id == "2")

        try await see(3)
        #expect(model.matches.first?.id == "2", "A live frame was searched while another was held")
    }

    @Test func aHeldResultArrivingAfterReleaseIsDropped() async throws {
        try await see(1)
        try await wait { self.model.matches.first?.id == "1" }
        frame = nil
        var gate = await blockEngine()
        model.hold(exposure(2))
        try await see(3)
        model.release()
        gate = try await answerOne(behind: gate)
        #expect(model.matches.first?.id == "1")
        gate.signal()
        try await wait { self.model.matches.first?.id == "3" }
    }

    @Test func aResultForTheOldAreaIsDropped() async throws {
        model.look(around: Self.places[0])
        var gate = await blockEngine()
        try await see(1)
        model.look(around: Self.places[1])
        gate = try await answerOne(behind: gate)
        #expect(model.matches.isEmpty)

        model.hold(exposure(1))
        gate.signal()
        try await wait { Set(self.model.matches.map(\.id)) == ["4", "5", "6", "7"] }
        model.look(around: Self.places[0])
        try await wait { Set(self.model.matches.map(\.id)) == ["0", "1", "2", "3"] }
    }
}
