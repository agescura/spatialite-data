import CoreLocation
import SpatiaLiteQueries

extension CLLocationCoordinate2D {
    /// The coordinate of a geometry, for MapKit and Core Location.
    public init(_ coordinate: Coordinate) {
        self.init(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    /// The coordinate of a point, for MapKit and Core Location.
    public init<Shape: SinglePoint>(_ point: Geometry<Shape>) {
        self.init(Shape._positions(point.coordinates)[0])
    }
}

extension CLLocation {
    /// The location of a coordinate, for example to know how far it is. It has no elevation, and its time is now.
    public convenience init(_ coordinate: Coordinate) {
        self.init(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    /// The location of a point, for example to know how far it is. It has no elevation, and its time is now.
    public convenience init(_ point: Geometry<Point>) {
        self.init(point.coordinates)
    }
}

extension Coordinate {
    /// The coordinate of a map or a location, for a geometry.
    public init(_ coordinate: CLLocationCoordinate2D) {
        self.init(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    /// Where the device was.
    public init(_ location: CLLocation) {
        self.init(location.coordinate)
    }
}

extension ElevatedCoordinate {
    /// Where the device was and how high, in meters above the sea. It is `nil` if the location has no elevation.
    public init?(_ location: CLLocation) {
        guard location.hasElevation else { return nil }
        self.init(Coordinate(location), elevation: location.altitude)
    }
}

extension MeasuredCoordinate {
    /// Where the device was, and when: the measure is the seconds since 1970.
    public init(_ location: CLLocation) {
        self.init(Coordinate(location), measure: location.timestamp.timeIntervalSince1970)
    }
}

extension ElevatedMeasuredCoordinate {
    /// Where the device was, how high, and when: the measure is the seconds since 1970. It is `nil` if the location has no
    /// elevation.
    public init?(_ location: CLLocation) {
        guard location.hasElevation else { return nil }
        self.init(
            Coordinate(location),
            elevation: location.altitude,
            measure: location.timestamp.timeIntervalSince1970
        )
    }
}

// They are disfavored because Geometry(.init(latitude: 41.387, longitude: 2.17)) could also be one of them.
extension SpatialGeometry where Shape == Point, Reference == WGS84 {
    /// The point of a coordinate of a map.
    @_disfavoredOverload
    public init(_ coordinate: CLLocationCoordinate2D) {
        self.init(Coordinate(coordinate))
    }

    /// The point where the device was.
    @_disfavoredOverload
    public init(_ location: CLLocation) {
        self.init(Coordinate(location))
    }
}

extension CLLocation {
    // Core Location says with an accuracy of 0 or less that the altitude means nothing.
    fileprivate var hasElevation: Bool {
        verticalAccuracy > 0
    }
}
