import MapKit
import SpatiaLiteQueries

extension CLLocationCoordinate2D {
    init(_ coordinate: Coordinate) {
        self.init(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }
}

extension MKCoordinateRegion {
    static let barcelona = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 41.400, longitude: 2.168),
        span: MKCoordinateSpan(latitudeDelta: 0.08, longitudeDelta: 0.08)
    )
}

extension CGFloat {
    static var mapHeight: CGFloat {
        #if os(tvOS)
            400
        #elseif os(watchOS)
            120
        #else
            300
        #endif
    }
}

struct Ring: Hashable {
    var coordinates: [CLLocationCoordinate2D]

    static func == (lhs: Ring, rhs: Ring) -> Bool {
        lhs.coordinates.elementsEqual(rhs.coordinates) {
            $0.latitude == $1.latitude && $0.longitude == $1.longitude
        }
    }

    func hash(into hasher: inout Hasher) {
        for coordinate in coordinates {
            hasher.combine(coordinate.latitude)
            hasher.combine(coordinate.longitude)
        }
    }
}

extension Geometry<Surface> {
    // The areas of these case studies have no holes.
    var outerRings: [Ring] {
        coordinates.compactMap(\.first).map { Ring(coordinates: $0.map { CLLocationCoordinate2D($0) }) }
    }
}
