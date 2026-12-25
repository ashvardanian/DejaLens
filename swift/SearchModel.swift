/**
 *  @file swift/SearchModel.swift
 *  @author Ash Vardanian
 *  @date April 22, 2024
 *  @brief Compares the camera, phrases and photos with the photo library, all on the device.
 *
 *  `SearchEngine` is an actor that owns UForm's model and USearch's index and runs one call at a time.
 *  `SearchModel` stays on the main thread, decides what to search for, and publishes the results.
 *
 *  - A photo is stored as five vectors, for the whole picture and four overlapping quarters, under one
 *    key. Its rank is that of its best vector.
 *  - Live searching is one loop, paced by the camera's frames. The engine can't stop halfway, so when
 *    a view is held or released meanwhile, the answer to the older question is dropped.
 *  - Indexing is another loop, which starts a new pass whenever the library changes. Hiding the app
 *    cancels it, and it finishes its batch and saves in the time iOS grants.
 *  - Camera frames, the held frame and the phone's position stay in memory. Only the index is saved,
 *    outside of backups, in a file named after the model's hash.
 *  - Threads sleep between calls, and work slows down when the phone is hot or saving power.
 */

import Accelerate
import CoreLocation
import CryptoKit
import NumKong
import SwiftUI
import UForm
import USearch

// MARK: - Engine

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

// MARK: - Indexing

/// One pass over the library, which embeds the photos the index lacks and saves it now and then.
private struct Indexing {
    /// Photos embedded in one call, during which every search has to wait.
    private static let batchSize = 8
    /// Photos indexed between saves, as each one writes the whole index again.
    private static let photosPerSave = 512

    private let engine: SearchEngine
    private let total: Int
    private(set) var missing: ArraySlice<Photo> = []
    private var unsavedCount = 0

    /// Counts photos that can't be read too, or the progress would never end; a later pass tries them again.
    var indexedCount: Int { total - missing.count }

    /// Finds the photos to embed, so an interrupted pass resumes where it stopped.
    init(_ photos: [Photo], with engine: SearchEngine) async throws {
        self.engine = engine
        total = photos.count
        for photo in photos where try await !engine.contains(photo) { missing.append(photo) }
    }

    mutating func embedBatch() async throws {
        var batch: [(key: Key, image: CGImage)] = []
        for photo in missing.prefix(Self.batchSize) {
            if let image = await photo.image(.searched) { batch.append((photo.key, image)) }
        }
        missing = missing.dropFirst(Self.batchSize)
        guard !batch.isEmpty else { return }
        try await engine.insert(batch)
        unsavedCount += batch.count
        if unsavedCount >= Self.photosPerSave { try await save() }
    }

    mutating func save() async throws {
        guard unsavedCount > 0 else { return }
        try await engine.save()
        unsavedCount = 0
    }
}

// MARK: - Model

/// What to look for among the photos, apart from what the camera sees.
enum Subject: Equatable {
    case phrase(String), similar(Photo)
}

/// What the matches are closest to.
enum Compared: Equatable {
    case live, held(Exposure)
}

/// Whether searches are answered, or what to tell the user instead.
enum EngineState {
    case opening, ready(SearchEngine)
    /// The next question goes to `retried`, and one that works makes the engine ready again.
    case failed(String, retried: SearchEngine?)
}

/// What the camera sees or holds, the photos closest to it, and how much of the library is searchable.
@MainActor @Observable
final class SearchModel {
    /// An answer counts only while neither part has changed.
    private struct Question: Equatable {
        let compared: Compared
        let photos: Set<Key>?
    }

    /// The model file, the only setting to change for another model.
    nonisolated static let checkpoint = Bundle.main.url(forResource: "model", withExtension: "safetensors")!
    nonisolated static let wantedMatches = 30

    private(set) var engine: EngineState
    private(set) var compared = Compared.live
    private(set) var matches: [Photo] = []
    /// The one setting that narrows every kind of search.
    private(set) var nearby = Nearby.off
    private(set) var indexedCount = 0
    /// The library by key, as the engine answers in keys.
    private var photos: [Key: Photo] = [:]
    private var question: Question { Question(compared: compared, photos: nearby.photos) }

    init(engine: EngineState = .opening) { self.engine = engine }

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
                return .ready(engine)
            }.value
        }
        catch { engine = .failed("\(error)", retried: nil) }
    }

    /// The engine once it has opened, or nil if it can't.
    func openedEngine() async -> SearchEngine? {
        for await state in Observations({ self.engine }) {
            switch state {
            case .opening: continue
            case .ready(let engine): return engine
            case .failed(_, let retried): return retried
            }
        }
        return nil
    }

    /// Keeps the index up to date with the library until cancelled.
    func index(_ library: PhotoLibrary) async {
        for await listed in Observations({ library.photos }) {
            photos = Dictionary(listed.map { ($0.key, $0) }) { first, _ in first }
            if let position = nearby.position { look(around: position) }
            // Hiding the app cancels this task, and without the assertion iOS suspends it before the save.
            let assertion = UIApplication.shared.beginBackgroundTask()
            defer { UIApplication.shared.endBackgroundTask(assertion) }
            await ask { engine in
                var indexing = try await Indexing(listed, with: engine)
                indexedCount = indexing.indexedCount
                // A changed library ends the pass early, and the next one starts from the new list.
                do {
                    while !indexing.missing.isEmpty, !Task.isCancelled, library.photos == listed {
                        try await indexing.embedBatch()
                        indexedCount = indexing.indexedCount
                        if ProcessInfo.processInfo.isStrained { try? await Task.sleep(for: .seconds(2)) }
                    }
                }
                catch {
                    try? await indexing.save()
                    throw error
                }
                try await indexing.save()
            }
        }
    }

    /// Searches by the newest frame, or once by a held one, until the frames end.
    func follow(_ frames: AsyncStream<Camera.Frame>) async {
        var asked: Question?
        var nextSearch = ContinuousClock.now
        for await frame in frames {
            let question = question
            let image =
                switch compared {
                case .live: ContinuousClock.now < nextSearch ? nil : frame.image
                case .held(let exposure): question == asked ? nil : exposure.image
                }
            guard let image else { continue }
            asked = question
            // Three searches a second look live, and more would only heat the phone.
            nextSearch = .now + (ProcessInfo.processInfo.isStrained ? .seconds(2) : .milliseconds(333))
            let photos = await closest { try await $0.search(image, among: $1) }
            guard let photos, question == self.question, !Task.isCancelled else { continue }
            matches = photos
        }
    }

    /// The photos closest to a subject, unless the search is cancelled for a newer one.
    func photos(like subject: Subject) async throws -> [Photo] {
        let photos: [Photo]?
        switch subject {
        case .phrase(let phrase):
            // Typing on cancels this wait, so only a pause starts a search.
            try await Task.sleep(for: .milliseconds(100))
            photos = await closest { try await $0.search(phrase, among: $1) }
        case .similar(let photo):
            guard let image = await photo.image(.searched) else { return [] }
            photos = await closest { try await $0.search(image, among: $1) }
        }
        try Task.checkCancellation()
        return photos ?? []
    }

    /// Compares one exposure instead of the live view until it is released.
    func hold(_ exposure: Exposure) { compared = .held(exposure) }

    func release() { compared = .live }

    /// Switches between all photos and those taken nearby.
    func toggleNearby() { nearby = nearby == .off ? .locating(nil) : .off }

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
        catch { if !Task.isCancelled { nearby = .off } }
    }

    /// Narrows every search to the photos taken around a position.
    func look(around position: CLLocation) {
        // Before the library is read, every place would seem to have no photos.
        nearby = photos.isEmpty ? .locating(position) : .inside(Area(around: position, among: photos.values))
    }

    private func closest(_ search: (SearchEngine, Set<Key>?) async throws -> [Key]) async -> [Photo]? {
        await ask { engine in
            let keys = try await search(engine, nearby.photos)
            return Array(keys.lazy.compactMap { self.photos[$0] }.prefix(Self.wantedMatches))
        }
    }

    /// The engine's answer, or nil when it can't open or fails.
    private func ask<Answer>(_ question: (SearchEngine) async throws -> Answer) async -> Answer? {
        guard let engine = await openedEngine() else { return nil }
        do {
            let answer = try await question(engine)
            if case .failed = self.engine { self.engine = .ready(engine) }
            return answer
        }
        catch {
            self.engine = .failed("\(error)", retried: engine)
            return nil
        }
    }
}

extension ProcessInfo {
    /// Whether the phone is hot or saving power, so work should slow down.
    var isStrained: Bool { isLowPowerModeEnabled || thermalState == .serious || thermalState == .critical }
}
