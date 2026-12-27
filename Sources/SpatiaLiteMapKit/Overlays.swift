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
/// When a view updates, the map only changes if the geometry is another one. For all the rows of a query, use
/// `MapGeometries`, and for an `MKMapView`, an `MKMultiPolyline` or an `MKMultiPolygon`.
@available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
public struct MapGeometry<Shape: GeometryShape>: MapContent {
    // SwiftUI compares them, and if they are the same, it does not call the body. So nothing is converted before it: the
    // points of MapKit cannot be compared, and an MKPolygon is always another one.
    private let geometry: Geometry<Shape>?
    private let contourStyle: MapPolyline.ContourStyle

    /// The lines of a geometry. If there is no geometry, as in the result of a function, it draws nothing.
    public init(_ geometry: Geometry<Shape>?, contourStyle: MapPolyline.ContourStyle = .straight) where Shape: Lineal {
        self.init(geometry: geometry, contourStyle: contourStyle)
    }

    /// The areas of a geometry, with their holes. If there is no geometry, as in the result of a function, it draws nothing.
    public init(_ geometry: Geometry<Shape>?) where Shape: Areal {
        self.init(geometry: geometry, contourStyle: .straight)
    }

    fileprivate init(geometry: Geometry<Shape>?, contourStyle: MapPolyline.ContourStyle) {
        self.geometry = geometry
        self.contourStyle = contourStyle
    }

    public var body: some MapContent {
        let lines = (Shape.self as? any Lineal.Type).map { self.lines($0) } ?? []
        let areas = (Shape.self as? any Areal.Type).map { self.areas($0) } ?? []
        ForEach(lines.indices, id: \.self) { index in
            MapPolyline(points: lines[index], contourStyle: contourStyle)
        }
        ForEach(areas.indices, id: \.self) { index in
            MapPolygon(areas[index])
        }
    }

    private func lines<Lines: Lineal>(_: Lines.Type) -> [[MKMapPoint]] {
        guard let geometry = geometry as? Geometry<Lines> else { return [] }
        return Lines._lines(geometry.coordinates).map(mapPoints)
    }

    private func areas<Areas: Areal>(_: Areas.Type) -> [MKPolygon] {
        guard let geometry = geometry as? Geometry<Areas> else { return [] }
        return Areas._areas(geometry.coordinates).map(MKPolygon.init(rings:))
    }
}

/// The lines or the areas of all the rows of a query on a SwiftUI map, with the same style:
///
/// ```swift
/// Map {
///     MapGeometries(streets, geometry: \.path)
///         .stroke(.gray, lineWidth: 1)
/// }
/// ```
///
/// When a view updates, the map only changes if a geometry is another one. A `ForEach` always updates all its rows, and with
/// some hundreds of them the map loses frames, so use one only if each row has its own style.
@available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
public struct MapGeometries<ID: Hashable, Shape: GeometryShape>: MapContent {
    private struct Row: Identifiable, Equatable {
        let id: ID
        let geometry: Geometry<Shape>?
    }

    // SwiftUI compares the rows, and if they are the same, it does not call the body and there is no ForEach to update. The
    // rest of a row is not here, so another name does not change the map.
    private let rows: [Row]
    private let contourStyle: MapPolyline.ContourStyle

    /// The lines of all the rows. A row without a geometry draws nothing.
    public init<Rows: Sequence>(
        _ rows: Rows,
        contourStyle: MapPolyline.ContourStyle = .straight,
        geometry: (Rows.Element) -> Geometry<Shape>?
    ) where Rows.Element: Identifiable, Rows.Element.ID == ID, Shape: Lineal {
        self.rows = rows.map { Row(id: $0.id, geometry: geometry($0)) }
        self.contourStyle = contourStyle
    }

    /// The areas of all the rows, with their holes. A row without a geometry draws nothing.
    public init<Rows: Sequence>(
        _ rows: Rows,
        geometry: (Rows.Element) -> Geometry<Shape>?
    ) where Rows.Element: Identifiable, Rows.Element.ID == ID, Shape: Areal {
        self.rows = rows.map { Row(id: $0.id, geometry: geometry($0)) }
        contourStyle = .straight
    }

    public var body: some MapContent {
        ForEach(rows) { row in
            MapGeometry(geometry: row.geometry, contourStyle: contourStyle)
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
        self.init([geometry])
    }

    /// The lines of all the rows of a query for an `MKMapView`, with the same style. It is faster than an overlay for each
    /// row, because the map has only one renderer.
    public convenience init<Shape: Lineal>(_ geometries: some Sequence<Geometry<Shape>>) {
        self.init(geometries.flatMap { Shape._lines($0.coordinates).map(MKPolyline.init(positions:)) })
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
        self.init([geometry])
    }

    /// The areas of all the rows of a query for an `MKMapView`, with the same style. It is faster than an overlay for each
    /// row, because the map has only one renderer.
    public convenience init<Shape: Areal>(_ geometries: some Sequence<Geometry<Shape>>) {
        self.init(geometries.flatMap { Shape._areas($0.coordinates).map(MKPolygon.init(rings:)) })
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
