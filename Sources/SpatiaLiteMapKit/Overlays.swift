import MapKit
import SpatiaLiteQueries
import SwiftUI

/// All the lines or the areas of a geometry on a SwiftUI map. A style goes to every one of them:
///
/// ```swift
/// Map {
///     MapGeometry(track.geometry)
///         .stroke(.blue, lineWidth: 5)
/// }
/// ```
///
/// For an `MKMapView`, use an `MKMultiPolyline` or an `MKMultiPolygon`.
@available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
public struct MapGeometry: MapContent {
    private let lines: [[MKMapPoint]]
    private let contourStyle: MapPolyline.ContourStyle
    private let areas: [MKPolygon]

    /// The lines of a geometry. If there is no geometry, as in the result of a function, it draws nothing.
    public init<Shape: Lineal>(_ geometry: Geometry<Shape>?, contourStyle: MapPolyline.ContourStyle = .straight) {
        lines = geometry.map { Shape._lines($0.coordinates).map(mapPoints) } ?? []
        self.contourStyle = contourStyle
        areas = []
    }

    /// The areas of a geometry, with their holes. If there is no geometry, as in the result of a function, it draws nothing.
    public init<Shape: Areal>(_ geometry: Geometry<Shape>?) {
        lines = []
        contourStyle = .straight
        areas = geometry.map { Shape._areas($0.coordinates).map(MKPolygon.init(rings:)) } ?? []
    }

    public var body: some MapContent {
        ForEach(lines.indices, id: \.self) { index in
            MapPolyline(points: lines[index], contourStyle: contourStyle)
        }
        ForEach(areas.indices, id: \.self) { index in
            MapPolygon(areas[index])
        }
    }
}

@available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
extension MapPolyline {
    /// A line on a SwiftUI map. If the geometry has several lines, use `MapGeometry`.
    public init<Shape: SingleLine>(_ line: Geometry<Shape>, contourStyle: ContourStyle = .straight) {
        self.init(points: mapPoints(of: Shape._positions(line.coordinates)), contourStyle: contourStyle)
    }
}

@available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
extension MapPolygon {
    /// An area on a SwiftUI map, with its holes. If the geometry has several areas, use `MapGeometry`.
    public init(_ area: Geometry<SpatiaLiteQueries.Polygon>) {
        self.init(MKPolygon(area))
    }

    /// An area on a SwiftUI map, with its holes.
    public init(_ area: Geometry<PolygonZ>) {
        self.init(MKPolygon(area))
    }
}

extension MKPolyline {
    /// A line for an `MKMapView`. If the geometry has several lines, use an `MKMultiPolyline`.
    public convenience init<Shape: SingleLine>(_ line: Geometry<Shape>) {
        self.init(positions: Shape._positions(line.coordinates))
    }

    fileprivate convenience init(positions: [Coordinate]) {
        let points = mapPoints(of: positions)
        self.init(points: points, count: points.count)
    }
}

extension MKMultiPolyline {
    /// All the lines of a geometry for an `MKMapView`, in only one overlay. Its renderer is an `MKMultiPolylineRenderer`.
    public convenience init<Shape: Lineal>(_ geometry: Geometry<Shape>) {
        self.init(Shape._lines(geometry.coordinates).map(MKPolyline.init(positions:)))
    }
}

extension MKPolygon {
    /// An area for an `MKMapView`, with its holes. If the geometry has several areas, use an `MKMultiPolygon`.
    public convenience init(_ area: Geometry<SpatiaLiteQueries.Polygon>) {
        self.init(rings: area.coordinates)
    }

    /// An area for an `MKMapView`, with its holes.
    public convenience init(_ area: Geometry<PolygonZ>) {
        self.init(rings: area.coordinates.map { $0.map(\.coordinate) })
    }

    fileprivate convenience init(rings: [[Coordinate]]) {
        let rings = rings.map { $0.map(mapPoint) }
        let outer = rings.first ?? []
        self.init(
            points: outer,
            count: outer.count,
            interiorPolygons: rings.dropFirst().map { MKPolygon(points: $0, count: $0.count) }
        )
    }
}

extension MKMultiPolygon {
    /// All the areas of a geometry for an `MKMapView`, with their holes, in only one overlay. Its renderer is an
    /// `MKMultiPolygonRenderer`.
    public convenience init<Shape: Areal>(_ geometry: Geometry<Shape>) {
        self.init(Shape._areas(geometry.coordinates).map(MKPolygon.init(rings:)))
    }
}

/// A line that crosses the 180° meridian goes on beyond the edge of the map. It does not come back through the whole world.
private func mapPoints(of positions: [Coordinate]) -> [MKMapPoint] {
    let world = MKMapSize.world.width
    return positions.reduce(into: []) { points, coordinate in
        var point = mapPoint(coordinate)
        if let previous = points.last {
            point.x -= ((point.x - previous.x) / world).rounded() * world
        }
        points.append(point)
    }
}

/// MapKit has no point for a longitude beyond 180°.
func mapPoint(_ coordinate: Coordinate) -> MKMapPoint {
    MKMapPoint(
        x: (coordinate.longitude + 180) / 360 * MKMapSize.world.width,
        y: MKMapPoint(CLLocationCoordinate2D(latitude: coordinate.latitude, longitude: 0)).y
    )
}
