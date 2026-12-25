//
// Copyright (c) Ash Vardanian
//

import Accelerate
import CoreLocation
import CryptoKit
import NumKong
import SwiftUI
import UForm
import USearch

/// The whole picture and its four overlapping quarters, each two thirds of its width and height.
func regions(width: Int, height: Int) -> [CGRect] {
    let quarter = CGSize(width: (width * 2 + 2) / 3, height: (height * 2 + 2) / 3)
    let right = CGFloat(width) - quarter.width
    let bottom = CGFloat(height) - quarter.height
    let corners = [(0, 0), (right, 0), (0, bottom), (right, bottom)].map { CGPoint(x: $0, y: $1) }
    return [CGRect(x: 0, y: 0, width: width, height: height)] + corners.map { CGRect(origin: $0, size: quarter) }
}

/// Owns the model and the index, and runs one call at a time off the main thread.
actor SearchEngine {
    /// The longest side of a region handed to the model, which resizes it further to its own grid.
    private static let regionSide = 384

    /// An iPhone has two fast cores, and more threads only burn power waiting for each other.
    private static let threads = 2

    private let model: Model
    private let modelExecutor: UForm.Executor
    private let modelArena: UForm.Arena
    private let index: DenseIndex
    private let indexExecutor: USearch.Executor
    private let indexArena: USearch.Arena
    private let indexFile: URL

    /// Opens the index stored under the model's hash, or starts one, so another model never reads its vectors.
    init(checkpoint: URL, directory: URL) throws {
        model = try Model.loadRam(path: checkpoint.path)
        modelExecutor = try UForm.Executor.forRam(threads: Self.threads)
        modelArena = try UForm.Arena(on: modelExecutor)
        indexExecutor = try USearch.Executor.forRam(threads: Self.threads)
        indexArena = try USearch.Arena(on: indexExecutor)

        let hash = SHA256.hash(data: try Data(contentsOf: checkpoint, options: .mappedIfSafe))
        let name = hash.map { String(format: "%02x", $0) }.joined()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        indexFile = directory.appending(path: "\(name).safegraphs")
        if let saved = try? DenseIndex.loadRam(indexFile.path) {
            index = saved
        }
        else {
            // Inner products compare only directions here, as every vector is normalized before it is stored or searched.
            let dimensions = try model.describe().dimensions
            index = try DenseIndex.initRam(DenseOptions(dimensions: dimensions, metric: .inner, quantization: .bf16))
        }
        try modelExecutor.drain(mood: .parked)
        try indexExecutor.drain(mood: .parked)
    }

    /// Whether the photo is already indexed.
    func contains(_ photo: Photo) throws -> Bool { try index.contains(key: photo.key) }

    /// Stores every region of each photo under that photo's key, all of the photos or none.
    func insert(_ photos: [(key: Key, image: CGImage)]) throws {
        defer { park() }
        let vectors = try embed(photos.map(\.image))
        let keys = photos.flatMap { Array(repeating: $0.key, count: vectors.rows / photos.count) }
        try index.on(indexExecutor).insert(keys: keys, vectors: RowsView(vectors))
    }

    /// Replaces the stored index only once the new one is complete.
    func save() throws {
        defer { park() }
        let partial = indexFile.deletingLastPathComponent().appending(path: "partial.safegraphs")
        try index.on(indexExecutor).save(path: partial.path)
        _ = try FileManager.default.replaceItemAt(indexFile, withItemAt: partial)
    }

    /// Ranks the photos, or only the given ones, by how well they match a phrase.
    func search(_ text: String, among photos: Set<Key>? = nil) throws -> [Key] {
        defer { park() }
        let encoded = try model.on(modelExecutor).textEncode([text], arena: modelArena)
        return try closest(to: normalized(encoded.embeddings!), among: photos)
    }

    /// Ranks the photos, or only the given ones, by how well they match a picture.
    func search(_ image: CGImage, among photos: Set<Key>? = nil) throws -> [Key] {
        defer { park() }
        return try closest(to: embed([image]), among: photos)
    }

    /// Lets the engines' threads sleep, as otherwise they poll for the next call and drain the battery.
    private func park() {
        try? modelExecutor.drain(mood: .parked)
        try? indexExecutor.drain(mood: .parked)
    }

    /// Ranks each photo once, by the best match between any of its regions and any of the rows.
    private func closest(to rows: Tensor<Float>, among photos: Set<Key>?) throws -> [Key] {
        // The derived breadth found 24 photos among 10,000, short of a full screen.
        // A walk could end before it reaches the few photos given, so those are found by a scan.
        let config = DenseSearchConfig(
            expansionFactor: 256,
            traversal: photos == nil ? .walk : .scan,
            predicate: photos.map { photos in .each { photos.contains($0) } }
        )
        let matches = try index.on(indexExecutor).search(
            RowsView(rows),
            // One photo may take as many places as it has regions.
            wanted: SearchModel.wantedMatches * 5,
            arena: indexArena,
            config: config
        )
        var distances: [Key: Distance] = [:]
        for match in matches.joined() {
            distances[match.key] = min(distances[match.key] ?? match.distance, match.distance)
        }
        return distances.sorted { $0.value < $1.value }.map(\.key)
    }

    private func embed(_ images: [CGImage]) throws -> Tensor<Float> {
        let crops = images.flatMap { image in
            regions(width: image.width, height: image.height).compactMap { image.cropping(to: $0) }.map(Self.pixels)
        }
        let encoded = try model.on(modelExecutor).imageEncodePixels(
            crops.map(\.bytes),
            heights: crops.map(\.height),
            widths: crops.map(\.width),
            arena: modelArena
        )
        return try normalized(encoded.embeddings!)
    }

    private func normalized(_ rows: Rows) throws -> Tensor<Float> {
        let values = rows.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        let scaled = stride(from: 0, to: values.count, by: rows.columns).flatMap { start in
            let row = values[start ..< start + rows.columns]
            return vDSP.divide(row, vDSP.sumOfSquares(row).squareRoot())
        }
        return try Tensor.fromArray(scaled, rows: rows.count, columns: rows.columns)
    }

    /// Draws an image as the interleaved 8-bit RGB the model reads.
    private static func pixels(of image: CGImage) -> (bytes: [UInt8], height: UInt32, width: UInt32) {
        let scale = min(1, Double(regionSide) / Double(max(image.width, image.height)))
        let width = max(1, Int(Double(image.width) * scale))
        let height = max(1, Int(Double(image.height) * scale))
        let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        var bytes = [UInt8](repeating: 0, count: width * height * 3)
        bytes.withUnsafeMutableBytes { bytes in
            let (rows, columns) = (vImagePixelCount(height), vImagePixelCount(width))
            var source = vImage_Buffer(data: context.data, height: rows, width: columns, rowBytes: width * 4)
            var target = vImage_Buffer(data: bytes.baseAddress, height: rows, width: columns, rowBytes: width * 3)
            vImageConvert_RGBA8888toRGB888(&source, &target, vImage_Flags(kvImageNoFlags))
        }
        return (bytes, UInt32(height), UInt32(width))
    }
}

/// What the camera sees or holds, the photos closest to it, and how much of the library is searchable.
@MainActor @Observable
final class SearchModel {
    /// The model file, the only setting to change for another model.
    nonisolated static let checkpoint = Bundle.main.url(forResource: "model", withExtension: "safetensors")!
    nonisolated static let wantedMatches = 30

    private(set) var matches: [Photo] = []
    /// The frame compared instead of the live ones, kept only in memory.
    private(set) var held: CGImage?
    private(set) var heldAt = Date.distantPast
    @ObservationIgnored private(set) var newest: Camera.Frame?
    /// The search allowed to change the matches; starting or dropping one cancels the last.
    @ObservationIgnored private(set) var showing: Task<Void, Never>?
    @ObservationIgnored private var isPacing = false
    private(set) var indexedCount = 0
    private(set) var failure: String?
    private(set) var engine: SearchEngine?
    private var photos: [Key: Photo] = [:]
    /// The one setting that narrows every kind of search; changing it drops results for the old area.
    private(set) var nearby = Nearby.off {
        didSet {
            guard nearby.area != oldValue.area else { return }
            showing?.cancel()
            if let held { show(held) }
        }
    }
    /// The phone's last position, kept only in memory while nearby photos are wanted.
    @ObservationIgnored private var location: CLLocation?

    init(engine: SearchEngine? = nil) { self.engine = engine }

    /// Loads the model and the stored index.
    func open() async {
        do {
            engine = try await Task.detached {
                // Kept out of backups, so nothing derived from the photos leaves the phone.
                var directory = URL.applicationSupportDirectory.appending(path: "Indexes")
                let engine = try SearchEngine(checkpoint: Self.checkpoint, directory: directory)
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try directory.setResourceValues(values)
                return engine
            }.value
        }
        catch { failure = "\(error)" }
    }

    /// Embeds the photos the index lacks, so an interrupted run resumes where it stopped.
    func index(_ library: [Photo]) async {
        guard let engine else { return }
        // Hiding the app cancels this task, and without the assertion iOS suspends it before the save.
        let assertion = UIApplication.shared.beginBackgroundTask()
        defer { UIApplication.shared.endBackgroundTask(assertion) }
        photos = Dictionary(library.map { ($0.key, $0) }) { first, _ in first }
        if let location { look(around: location) }
        do {
            var missing: [Photo] = []
            for photo in library where try await !engine.contains(photo) { missing.append(photo) }
            indexedCount = library.count - missing.count
            guard !missing.isEmpty else { return }

            var unsavedCount = 0
            while !missing.isEmpty, !Task.isCancelled {
                var batch: [(key: Key, image: CGImage)] = []
                for photo in missing.prefix(8) {
                    if let image = await PhotoLibrary.image(of: photo, side: 768) { batch.append((photo.key, image)) }
                }
                missing.removeFirst(min(8, missing.count))
                if !batch.isEmpty { try await engine.insert(batch) }
                indexedCount += batch.count
                unsavedCount += batch.count
                if unsavedCount >= 512 {
                    try await engine.save()
                    unsavedCount = 0
                }
                if ProcessInfo.processInfo.isStrained { try? await Task.sleep(for: .seconds(2)) }
            }
            try await engine.save()
        }
        catch { failure = "\(error)" }
    }

    /// Searches by the newest frame, one at a time, but keeps reading frames so the live view never freezes.
    func follow(_ frames: AsyncStream<Camera.Frame>) async {
        for await frame in frames {
            newest = frame
            guard held == nil, !isPacing, let image = frame.image else { continue }
            isPacing = true
            let search = show(image)
            Task {
                // Three searches a second look live, and more would only heat the phone.
                try? await Task.sleep(for: ProcessInfo.processInfo.isStrained ? .seconds(2) : .milliseconds(333))
                await search.value
                isPacing = false
            }
        }
        newest = nil
        if held == nil { showing?.cancel() }
    }

    /// Keeps the newest frame and compares only that one until it is released.
    func hold() {
        guard let image = newest?.image else { return }
        held = image
        heldAt = .now
        show(image)
    }

    /// Drops the held frame and returns to live matching.
    func release() {
        held = nil
        showing?.cancel()
    }

    /// Switches between all photos and those taken nearby.
    func toggleNearby() {
        nearby = nearby == .off ? .locating : .off
        location = nil
    }

    /// Follows the phone while nearby photos are wanted, asking for permission the first time.
    func followLocation() async {
        let session = CLServiceSession(authorization: .whenInUse)
        defer { session.invalidate() }
        do {
            for try await update in CLLocationUpdate.liveUpdates() where nearby != .off {
                if update.authorizationDenied || update.authorizationDeniedGlobally || update.authorizationRestricted {
                    nearby = .denied
                }
                else if let location = update.location {
                    look(around: location)
                }
            }
        }
        catch { if !Task.isCancelled { toggleNearby() } }
    }

    /// Narrows every search to the photos taken around a position.
    func look(around location: CLLocation) {
        self.location = location
        // Before the library is read, every place would seem to have no photos.
        guard !photos.isEmpty else { return }
        nearby = .inside(Area(around: location, among: photos.values))
    }

    /// The photos closest to a phrase.
    func photos(like phrase: String) async -> [Photo] { await closest { try await $0.search(phrase, among: $1) } ?? [] }

    /// The photos closest to a picture.
    func photos(like image: CGImage) async -> [Photo] { await closest { try await $0.search(image, among: $1) } ?? [] }

    @discardableResult private func show(_ image: CGImage) -> Task<Void, Never> {
        showing?.cancel()
        let task = Task {
            guard let photos = await closest({ try await $0.search(image, among: $1) }), !Task.isCancelled else {
                return
            }
            matches = photos
        }
        showing = task
        return task
    }

    private func closest(_ search: (SearchEngine, Set<Key>?) async throws -> [Key]) async -> [Photo]? {
        guard let engine else { return nil }
        do {
            let keys = try await search(engine, nearby.area?.photos)
            return Array(keys.lazy.compactMap { self.photos[$0] }.prefix(Self.wantedMatches))
        }
        catch {
            failure = "\(error)"
            return nil
        }
    }
}

extension ProcessInfo {
    /// Whether the phone is hot or saving power, so work should slow down.
    var isStrained: Bool { isLowPowerModeEnabled || thermalState == .serious || thermalState == .critical }
}
