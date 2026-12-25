/**
 *  @file swift/Nearby.swift
 *  @author Ash Vardanian
 *  @date December 25, 2026
 *  @brief Which photos were taken near the phone.
 *
 *  Photos without a location are never nearby. The area is worked out from the list already in memory,
 *  in meters, and nothing is asked of a map or a server. `SearchModel` follows the phone's position
 *  and passes the photos inside the area to each search. No screen turns this on yet.
 */

import CoreLocation
import USearch

/// The photos taken around the phone, and how far out they had to be looked for.
struct Area: Equatable, Sendable {
    private static let radii: [Measurement<UnitLength>] = [
        .init(value: 500, unit: .meters), .init(value: 2, unit: .kilometers),
        .init(value: 10, unit: .kilometers), .init(value: 50, unit: .kilometers),
    ]
    static let wantedPhotos = 10

    let center: CLLocation
    let radius: Measurement<UnitLength>
    let photos: Set<Key>

    /// Widens in steps until enough photos are inside, never narrower than the position is certain.
    init(around location: CLLocation, among library: some Sequence<Photo>) {
        let distances = library.compactMap { photo in
            photo.location.map { (key: photo.key, meters: $0.distance(from: location)) }
        }
        func inside(_ radius: Measurement<UnitLength>) -> [Key] {
            let meters = radius.converted(to: .meters).value
            return distances.filter { $0.meters <= meters }.map(\.key)
        }
        let widest = Self.radii.last!
        let wanted = min(Self.wantedPhotos, inside(widest).count)
        radius =
            Self.radii.first {
                $0.converted(to: .meters).value >= location.horizontalAccuracy && inside($0).count >= wanted
            } ?? widest
        photos = Set(inside(radius))
        center = location
    }
}

/// Whether every search covers all photos or only those taken near the phone.
enum Nearby: Equatable {
    /// Without a position, or with one that waits for the library to be listed.
    case locating(CLLocation?)
    case off, denied, inside(Area)

    /// The photos a search is narrowed to, or nil for all of them.
    var photos: Set<Key>? {
        if case .inside(let area) = self {
            area.photos
        }
        else {
            nil
        }
    }

    var position: CLLocation? {
        switch self {
        case .off, .denied: nil
        case .locating(let position): position
        case .inside(let area): area.center
        }
    }
}
