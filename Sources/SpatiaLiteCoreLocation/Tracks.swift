import CoreLocation
import SpatiaLiteQueries

extension SpatialGeometry where Shape == LineString, Reference == WGS84 {
    /// The line through some locations, in their order. The ones without a valid position are left out.
    public init(locations: [CLLocation]) {
        self.init(positions(of: locations) { Coordinate($0) })
    }
}

extension SpatialGeometry where Shape == LineStringZ, Reference == WGS84 {
    /// The line through some locations, with their elevation. The ones that have no elevation, or no valid position, are left
    /// out.
    public init(locations: [CLLocation]) {
        self.init(positions(of: locations) { ElevatedCoordinate($0) })
    }
}

extension SpatialGeometry where Shape == LineStringM, Reference == WGS84 {
    /// The line through some locations, with the seconds since 1970 of each one. The ones without a valid position are left
    /// out.
    public init(locations: [CLLocation]) {
        self.init(positions(of: locations) { MeasuredCoordinate($0) })
    }

    /// The positions for Core Location. The measures have to be the seconds since 1970. The geometry does not know how exact
    /// they are, so their horizontal accuracy is 0.
    public var locations: [CLLocation] {
        coordinates.map { position in
            CLLocation(position.coordinate, elevation: nil, time: position.measure)
        }
    }
}

extension SpatialGeometry where Shape == LineStringZM, Reference == WGS84 {
    /// The line through some locations, with their elevation and the seconds since 1970 of each one. The ones that have no
    /// elevation, or no valid position, are left out.
    public init(locations: [CLLocation]) {
        self.init(positions(of: locations) { ElevatedMeasuredCoordinate($0) })
    }

    /// The positions for Core Location, for example for the route of a workout. The measures have to be the seconds since 1970.
    ///
    /// The geometry does not know how exact they are, so their horizontal accuracy is 0. The vertical one is 1 meter, because
    /// with 0 there is no elevation.
    public var locations: [CLLocation] {
        coordinates.map { position in
            CLLocation(position.coordinate, elevation: position.elevation, time: position.measure)
        }
    }
}

// The parts are in an array of arrays, as the coordinates of the geometry.
extension SpatialGeometry where Shape == MultiLineString, Reference == WGS84 {
    /// A track with pauses: the locations of each part, in their order. The ones without a valid position are left out, and
    /// then the parts with less than two, which are not a line.
    public init(locations parts: [[CLLocation]]) {
        self.init(lines(of: parts) { Coordinate($0) })
    }
}

extension SpatialGeometry where Shape == MultiLineStringZ, Reference == WGS84 {
    /// A track with pauses: the locations of each part, with their elevation. The ones that have no elevation, or no valid
    /// position, are left out, and then the parts with less than two, which are not a line.
    public init(locations parts: [[CLLocation]]) {
        self.init(lines(of: parts) { ElevatedCoordinate($0) })
    }
}

extension SpatialGeometry where Shape == MultiLineStringM, Reference == WGS84 {
    /// A track with pauses: the locations of each part, with the seconds since 1970 of each one. The ones without a valid
    /// position are left out, and then the parts with less than two, which are not a line.
    public init(locations parts: [[CLLocation]]) {
        self.init(lines(of: parts) { MeasuredCoordinate($0) })
    }
}

extension SpatialGeometry where Shape == MultiLineStringZM, Reference == WGS84 {
    /// A track with pauses: the locations of each part, with their elevation and the seconds since 1970 of each one. The ones
    /// that have no elevation, or no valid position, are left out, and then the parts with less than two, which are not a line.
    public init(locations parts: [[CLLocation]]) {
        self.init(lines(of: parts) { ElevatedMeasuredCoordinate($0) })
    }
}

// Core Location says with a negative accuracy that the coordinate means nothing.
private func positions<Position>(of locations: [CLLocation], position: (CLLocation) -> Position?) -> [Position] {
    locations.filter { $0.horizontalAccuracy >= 0 }.compactMap(position)
}

private func lines<Position>(of parts: [[CLLocation]], position: (CLLocation) -> Position?) -> [[Position]] {
    parts.map { positions(of: $0, position: position) }.filter { $0.count > 1 }
}

extension CLLocation {
    fileprivate convenience init(_ coordinate: Coordinate, elevation: Double?, time: Double) {
        self.init(
            coordinate: CLLocationCoordinate2D(coordinate),
            altitude: elevation ?? 0,
            horizontalAccuracy: 0,
            verticalAccuracy: elevation == nil ? -1 : 1,
            timestamp: Date(timeIntervalSince1970: time)
        )
    }
}
