//
// Copyright (c) Ash Vardanian
//

import CoreLocation
import CryptoKit
import PhotosUI
import SwiftUI
import USearch

/// One photo in the library and the key its vectors are stored under.
struct Photo: Identifiable, Hashable, Sendable {
    let id: String
    let key: Key
    /// Where it was taken, if the camera knew.
    let location: CLLocation?

    /// Derives the key from the identifier and the edit date, so an edited photo is embedded again.
    init(id: String, edited: Date?, location: CLLocation? = nil) {
        self.id = id
        self.location = location
        let digest = SHA256.hash(data: Data("\(id) \(edited?.timeIntervalSince1970 ?? 0)".utf8))
        key = try! Key(bytes: Array(digest.prefix(16)))
    }

    static func == (left: Photo, right: Photo) -> Bool { left.key == right.key }
    func hash(into hasher: inout Hasher) { hasher.combine(key) }
}

/// Lists the photos the app may read, newest first, and follows their changes.
@MainActor @Observable
final class PhotoLibrary: NSObject, PHPhotoLibraryChangeObserver {
    private(set) var access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    private(set) var photos: [Photo] = []

    /// Asks for access and lists the photos it allows.
    func open() async {
        access = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard access == .authorized || access == .limited else { return }
        PHPhotoLibrary.shared().register(self)
        photos = await Self.fetch()
    }

    nonisolated func photoLibraryDidChange(_ change: PHChange) {
        Task { @MainActor in photos = await Self.fetch() }
    }

    /// Lets the person change which photos a limited permission covers.
    func chooseAccessiblePhotos() {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        guard let controller = scene?.keyWindow?.rootViewController else { return }
        PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: controller)
    }

    @concurrent private static func fetch() async -> [Photo] {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        var photos: [Photo] = []
        PHAsset.fetchAssets(with: .image, options: options).enumerateObjects { asset, _, _ in
            photos.append(
                Photo(id: asset.localIdentifier, edited: asset.modificationDate, location: asset.location)
            )
        }
        return photos
    }

    /// Reads a photo from this phone only, so one kept in iCloud comes as its small local preview.
    @concurrent nonisolated static func image(of photo: Photo, side: CGFloat) async -> CGImage? {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [photo.id], options: nil).firstObject else {
            return nil
        }
        for quality in [PHImageRequestOptionsDeliveryMode.highQualityFormat, .fastFormat] {
            let options = PHImageRequestOptions()
            options.deliveryMode = quality
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = false
            let image = await withCheckedContinuation { continuation in
                PHImageManager.default().requestImage(
                    for: asset,
                    targetSize: CGSize(width: side, height: side),
                    contentMode: .aspectFill,
                    options: options
                ) { image, _ in continuation.resume(returning: image) }
            }
            if let image { return image.cgImage }
        }
        return nil
    }
}
