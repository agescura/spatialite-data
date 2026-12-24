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
