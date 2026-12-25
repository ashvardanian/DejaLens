//
// Copyright (c) Ash Vardanian
//

import CoreLocation
import USearch

/// The photos taken around the phone, and how far out they had to be looked for.
struct Area: Equatable, Sendable {
    private static let radii: [Measurement<UnitLength>] = [
        .init(value: 500, unit: .meters), .init(value: 2, unit: .kilometers),
        .init(value: 10, unit: .kilometers), .init(value: 50, unit: .kilometers),
    ]
    static let wantedPhotos = 10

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
    }
}

/// Whether every search covers all photos or only those taken near the phone.
enum Nearby: Equatable {
    case off, locating, denied, inside(Area)

    var area: Area? {
        if case .inside(let area) = self {
            area
        }
        else {
            nil
        }
    }
}
