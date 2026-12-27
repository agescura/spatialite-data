import MapKit
// Who draws a geometry on a map also needs its coordinates.
@_exported import SpatiaLiteCoreLocation
import SpatiaLiteQueries
import SwiftUI

extension MKCoordinateRegion {
    /// The region that shows a whole geometry, for example a route, or the `extent()` of all the rows of a table.
    ///
    /// It has a margin on every side: 0.2 is 20% of its size, where the marker of a place fits. It is never smaller than some
    /// 500 meters, to show what is around a point. If the geometry is empty, there is no region.
    public init?<Shape>(containing geometry: Geometry<Shape>, margin: Double = 0.2) {
        let positions = Shape._positions(geometry.coordinates)
        guard let first = positions.first else { return nil }
        var (south, north) = (first.latitude, first.latitude)
        var (west, east) = (first.longitude, first.longitude)
        for position in positions {
            south = min(south, position.latitude)
            north = max(north, position.latitude)
            west = min(west, position.longitude)
            east = max(east, position.longitude)
        }
        // A route from 179° to -179° crosses the 180° meridian. An area with the same longitudes goes around the world. What
        // is narrower than half the world does not cross it, and then there is no need to sort the longitudes.
        let isNarrow = east - west <= 180 && west >= -180 && east <= 180
        if !isNarrow, !(Shape.self is any Areal.Type), !(Shape.self is GeometryCollection.Type) {
            (west, east) = closestTogether(positions.map(\.longitude))
        }

        self.init(
            center: CLLocationCoordinate2D(
                latitude: (south + north) / 2,
                longitude: ((west + east) / 2).remainder(dividingBy: 360)
            ),
            span: MKCoordinateSpan(
                latitudeDelta: min(max((north - south) * (1 + 2 * margin), smallestSpan), 180),
                longitudeDelta: min(max((east - west) * (1 + 2 * margin), smallestSpan), 360)
            )
        )
    }
}

extension MKMapRect {
    /// The rectangle that shows a whole geometry, for the `setVisibleMapRect` of an `MKMapView`.
    ///
    /// It is the one of `MKCoordinateRegion(containing:)` without the margin, because the view has its own `edgePadding`. If
    /// the geometry is empty, there is no rectangle.
    ///
    /// The maps of MapKit end at 85°, so what is beyond it is at the edge of the rectangle.
    public init?<Shape>(containing geometry: Geometry<Shape>) {
        guard let region = MKCoordinateRegion(containing: geometry, margin: 0) else { return nil }
        let halfHeight = region.span.latitudeDelta / 2
        let halfWidth = region.span.longitudeDelta / 2
        // Beyond 85° all has the same position, and beyond a pole it has none. A rectangle always needs some height.
        let edge = 85.0
        let north = min(max(region.center.latitude + halfHeight, smallestSpan - edge), edge)
        let south = max(min(region.center.latitude - halfHeight, edge - smallestSpan), -edge)
        // It can go beyond an edge of the world, as MapKit does for what crosses the 180° meridian.
        let northWest = mapPoint(Coordinate(latitude: north, longitude: region.center.longitude - halfWidth))
        let southEast = mapPoint(Coordinate(latitude: south, longitude: region.center.longitude + halfWidth))
        self.init(x: northWest.x, y: northWest.y, width: southEast.x - northWest.x, height: southEast.y - northWest.y)
    }
}

@available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
extension MapCameraPosition {
    /// The position that shows a whole geometry, for example a route, or the `extent()` of all the rows of a table:
    ///
    /// ```swift
    /// Map(initialPosition: .showing(track.geometry)) {
    ///     MapGeometry(track.geometry)
    /// }
    /// ```
    ///
    /// It is the region of `MKCoordinateRegion(containing:)`, with its margin. If the geometry is empty, or there is none,
    /// the map shows its content.
    public static func showing<Shape>(_ geometry: Geometry<Shape>?, margin: Double = 0.2) -> Self {
        guard let geometry, let region = MKCoordinateRegion(containing: geometry, margin: margin) else { return .automatic }
        return .region(region)
    }
}

extension SearchFrame {
    /// What a map shows, to load only the rows that are there.
    public static func region(_ region: MKCoordinateRegion) -> Self {
        .box(
            southWest: Coordinate(
                latitude: region.center.latitude - region.span.latitudeDelta / 2,
                longitude: region.center.longitude - region.span.longitudeDelta / 2
            ),
            northEast: Coordinate(
                latitude: region.center.latitude + region.span.latitudeDelta / 2,
                longitude: region.center.longitude + region.span.longitudeDelta / 2
            )
        )
    }
}

/// Some 500 meters, in degrees.
private let smallestSpan = 0.005

/// From 179° to -179° there are 2 degrees, and not 358, so the second one is 181°. The widest gap between two longitudes is
/// what the map does not show.
private func closestTogether(_ longitudes: [Double]) -> (west: Double, east: Double) {
    let sorted = longitudes.map { $0.remainder(dividingBy: 360) }.sorted()
    var (west, east) = (sorted.first ?? 0, sorted.last ?? 0)
    var widest = west + 360 - east
    for (longitude, next) in zip(sorted, sorted.dropFirst()) where next - longitude > widest {
        widest = next - longitude
        (west, east) = (next, longitude + 360)
    }
    return (west, east)
}
