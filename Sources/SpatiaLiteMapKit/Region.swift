import MapKit
// Who draws a geometry on a map also needs its coordinates.
@_exported import SpatiaLiteCoreLocation
import SpatiaLiteQueries

extension MKCoordinateRegion {
    /// The region that shows a whole geometry, for example a route, or the `extent()` of all the rows of a table.
    ///
    /// It has a margin on every side: 0.2 is 20% of its size, where the marker of a place fits. It is never smaller than some
    /// 500 meters, to show what is around a point. If the geometry is empty, there is no region.
    public init?<Shape>(containing geometry: Geometry<Shape>, margin: Double = 0.2) {
        let positions = Shape._positions(geometry.coordinates)
        let latitudes = positions.map(\.latitude)
        var longitudes = positions.map(\.longitude)
        // A route from 179° to -179° crosses the 180° meridian. An area with the same longitudes goes around the world.
        if !(Shape.self is any Areal.Type), !(Shape.self is GeometryCollection.Type) {
            longitudes = closestTogether(longitudes)
        }
        guard
            let south = latitudes.min(), let north = latitudes.max(),
            let west = longitudes.min(), let east = longitudes.max()
        else { return nil }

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
private func closestTogether(_ longitudes: [Double]) -> [Double] {
    let sorted = longitudes.map { $0.remainder(dividingBy: 360) }.sorted()
    guard let first = sorted.first, let last = sorted.last else { return [] }
    var widest = first + 360 - last
    var west = first
    for (longitude, next) in zip(sorted, sorted.dropFirst()) where next - longitude > widest {
        widest = next - longitude
        west = next
    }
    return sorted.map { $0 < west ? $0 + 360 : $0 }
}
