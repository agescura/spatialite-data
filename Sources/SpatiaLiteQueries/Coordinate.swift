import Foundation

/// A position in degrees. In a reference system in meters, the longitude is the x and the latitude is the y.
public struct Coordinate: Hashable, Sendable {
    /// The degrees to the north of the equator. They are negative to the south.
    public let latitude: Double
    /// The degrees to the east of Greenwich. They are negative to the west.
    public let longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }
}

extension Coordinate {
    /// The point of the coordinate, for the functions of a query: `$0.location.distance(to: here.point)`.
    public var point: Geometry<Point> {
        Geometry(self)
    }

    /// The direction to another coordinate, in degrees from the north: the east is 90. It is `nil` if both are the same place.
    /// It is what `bearing(to:)` gives in a query, for the coordinates that are already in memory.
    public func bearing(to other: Coordinate) -> Double? {
        let (start, end) = (latitude * .pi / 180, other.latitude * .pi / 180)
        let turn = (other.longitude - longitude) * .pi / 180
        let x = sin(turn) * cos(end)
        let y = cos(start) * sin(end) - sin(start) * cos(end) * cos(turn)
        guard x != 0 || y != 0 else { return nil }
        return atan2(x, y) * 180 / .pi + (x < 0 ? 360 : 0)
    }

    /// The place where somebody is after some meters in a direction, on the WGS 84 ellipsoid. For example, it is the end of an
    /// arrow on a map, or the place that somebody points at with a compass.
    ///
    /// - Parameters:
    ///   - meters: The distance. With a negative one, it goes the other way.
    ///   - bearing: The direction at the start, in degrees from the north: the east is 90.
    public func destination(meters: Double, bearing: Double) -> Coordinate {
        // The direct formula of Vincenty.
        let (longRadius, shortRadius, flattening) = (6_378_137.0, 6_356_752.314245179, 1 / 298.257223563)
        let direction = bearing * .pi / 180
        // The latitude on a sphere around the ellipsoid.
        let tangent = (1 - flattening) * tan(latitude * .pi / 180)
        let cosine = 1 / (1 + tangent * tangent).squareRoot()
        let sine = tangent * cosine
        let start = atan2(tangent, cos(direction))
        let sineAtEquator = cosine * sin(direction)
        let squaredCosine = 1 - sineAtEquator * sineAtEquator
        let u = squaredCosine * (longRadius * longRadius - shortRadius * shortRadius) / (shortRadius * shortRadius)
        let a = 1 + u / 16_384 * (4_096 + u * (-768 + u * (320 - 175 * u)))
        let b = u / 1_024 * (256 + u * (-128 + u * (74 - 47 * u)))
        var angle = meters / (shortRadius * a)
        // Each turn is hundreds of times closer than the one before, so 10 are more than what a Double can say.
        for _ in 0..<10 {
            let middle = cos(2 * start + angle)
            let inner = cos(angle) * (2 * middle * middle - 1)
                - b / 6 * middle * (4 * sin(angle) * sin(angle) - 3) * (4 * middle * middle - 3)
            angle = meters / (shortRadius * a) + b * sin(angle) * (middle + b / 4 * inner)
        }
        let middle = cos(2 * start + angle)
        let x = sine * sin(angle) - cosine * cos(angle) * cos(direction)
        let end = atan2(
            sine * cos(angle) + cosine * sin(angle) * cos(direction),
            (1 - flattening) * (sineAtEquator * sineAtEquator + x * x).squareRoot()
        )
        let turn = atan2(sin(angle) * sin(direction), cosine * cos(angle) - sine * sin(angle) * cos(direction))
        let c = flattening / 16 * squaredCosine * (4 + flattening * (4 - 3 * squaredCosine))
        let difference = turn - (1 - c) * flattening * sineAtEquator
            * (angle + c * sin(angle) * (middle + c * cos(angle) * (2 * middle * middle - 1)))
        let degrees = longitude + difference * 180 / .pi
        return Coordinate(
            latitude: end * 180 / .pi,
            longitude: abs(degrees) <= 180 ? degrees : degrees - (degrees / 360).rounded() * 360
        )
    }
}
