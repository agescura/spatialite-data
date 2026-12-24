import MapKit
import SpatiaLiteQueries
import SwiftUI

@available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
extension MapPolyline {
    /// A line on a SwiftUI map. If the geometry has several lines, draw each one of its `parts`.
    public init<Shape: SingleLine>(_ line: Geometry<Shape>, contourStyle: ContourStyle = .straight) {
        self.init(points: mapPoints(of: line), contourStyle: contourStyle)
    }
}

@available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
extension MapPolygon {
    /// An area on a SwiftUI map, with its holes. If the geometry has several areas, draw each one of its `parts`.
    public init(_ area: Geometry<SpatiaLiteQueries.Polygon>) {
        self.init(MKPolygon(area))
    }

    /// An area on a SwiftUI map, with its holes.
    public init(_ area: Geometry<PolygonZ>) {
        self.init(MKPolygon(area))
    }
}

extension MKPolyline {
    /// A line for an `MKMapView`.
    public convenience init<Shape: SingleLine>(_ line: Geometry<Shape>) {
        let points = mapPoints(of: line)
        self.init(points: points, count: points.count)
    }
}

extension MKPolygon {
    /// An area for an `MKMapView`, with its holes.
    public convenience init(_ area: Geometry<SpatiaLiteQueries.Polygon>) {
        self.init(rings: area.coordinates)
    }

    /// An area for an `MKMapView`, with its holes.
    public convenience init(_ area: Geometry<PolygonZ>) {
        self.init(rings: area.coordinates.map { $0.map(\.coordinate) })
    }

    private convenience init(rings: [[Coordinate]]) {
        let rings = rings.map { $0.map(mapPoint) }
        let outer = rings.first ?? []
        self.init(
            points: outer,
            count: outer.count,
            interiorPolygons: rings.dropFirst().map { MKPolygon(points: $0, count: $0.count) }
        )
    }
}

/// A line that crosses the 180° meridian goes on beyond the edge of the map. It does not come back through the whole world.
private func mapPoints<Shape: SingleLine>(of line: Geometry<Shape>) -> [MKMapPoint] {
    let world = MKMapSize.world.width
    return Shape._positions(line.coordinates).reduce(into: []) { points, coordinate in
        var point = mapPoint(coordinate)
        if let previous = points.last {
            point.x -= ((point.x - previous.x) / world).rounded() * world
        }
        points.append(point)
    }
}

/// MapKit has no point for a longitude beyond 180°.
private func mapPoint(_ coordinate: Coordinate) -> MKMapPoint {
    MKMapPoint(
        x: (coordinate.longitude + 180) / 360 * MKMapSize.world.width,
        y: MKMapPoint(CLLocationCoordinate2D(latitude: coordinate.latitude, longitude: 0)).y
    )
}
