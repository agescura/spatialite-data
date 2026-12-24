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
    private let line: [Coordinate]

    init(_ line: [Coordinate]) {
        self.line = line
    }

    var coordinates: [CLLocationCoordinate2D] {
        line.map { CLLocationCoordinate2D($0) }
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
