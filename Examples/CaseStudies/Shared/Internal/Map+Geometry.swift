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

struct MapCoordinates: Hashable {
    var coordinates: [CLLocationCoordinate2D]

    static func == (lhs: MapCoordinates, rhs: MapCoordinates) -> Bool {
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

extension MapCoordinates {
    init(_ coordinates: [Coordinate]) {
        self.init(coordinates: coordinates.map { CLLocationCoordinate2D($0) })
    }
}

extension Geometry<Curves> {
    var lines: [MapCoordinates] {
        coordinates.map { MapCoordinates($0) }
    }
}

// The areas of these case studies have no holes.
extension Geometry<SpatiaLiteQueries.Polygon> {
    var outerRing: MapCoordinates {
        MapCoordinates(coordinates.first ?? [])
    }
}

extension Geometry<Surface> {
    var outerRings: [MapCoordinates] {
        coordinates.compactMap(\.first).map { MapCoordinates($0) }
    }
}
