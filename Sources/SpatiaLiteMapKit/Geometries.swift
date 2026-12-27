import MapKit
import SpatiaLiteQueries

extension SpatialGeometry where Shape == LineString, Reference == WGS84 {
    /// The line of an overlay, for example the `polyline` of an `MKRoute`.
    ///
    /// Cut a line that crosses the 180° meridian in two parts before you save it: for a database, it goes around the world. The
    /// latitudes beyond 85° are at 85°, because the maps of MapKit end there.
    public init(_ polyline: MKPolyline) {
        self.init(positions(of: polyline))
    }
}

extension SpatialGeometry where Shape == MultiLineString, Reference == WGS84 {
    /// The lines of an overlay, as the ones that `MKGeoJSONDecoder` reads.
    ///
    /// Cut a line that crosses the 180° meridian in two parts before you save it: for a database, it goes around the world. The
    /// latitudes beyond 85° are at 85°, because the maps of MapKit end there. To read a GeoJSON without that limit, use
    /// `fromGeoJSON(_:)`.
    public init(_ multiPolyline: MKMultiPolyline) {
        self.init(multiPolyline.polylines.map { positions(of: $0) })
    }
}

extension SpatialGeometry where Shape == SpatiaLiteQueries.Polygon, Reference == WGS84 {
    /// The area of an overlay, with its holes.
    ///
    /// Cut an area that crosses the 180° meridian in two parts before you save it: for a database, it goes around the world.
    /// The latitudes beyond 85° are at 85°, because the maps of MapKit end there. To read a GeoJSON without that limit, use
    /// `fromGeoJSON(_:)`.
    public init(_ polygon: MKPolygon) {
        self.init(rings(of: polygon))
    }
}

extension SpatialGeometry where Shape == MultiPolygon, Reference == WGS84 {
    /// The areas of an overlay, with their holes, as the ones that `MKGeoJSONDecoder` reads.
    ///
    /// Cut an area that crosses the 180° meridian in two parts before you save it: for a database, it goes around the world.
    /// The latitudes beyond 85° are at 85°, because the maps of MapKit end there. To read a GeoJSON without that limit, use
    /// `fromGeoJSON(_:)`.
    public init(_ multiPolygon: MKMultiPolygon) {
        self.init(multiPolygon.polygons.map { rings(of: $0) })
    }
}

private func positions(of shape: MKMultiPoint) -> [Coordinate] {
    UnsafeBufferPointer(start: shape.points(), count: shape.pointCount).map { Coordinate($0.coordinate) }
}

private func rings(of polygon: MKPolygon) -> [[Coordinate]] {
    [positions(of: polygon)] + (polygon.interiorPolygons ?? []).map { positions(of: $0) }
}
