import Foundation
import SpatiaLiteQueries

extension Coordinate {
    /// The direction from here to another coordinate, in degrees from the north. The one of the
    /// package is for queries, and this one is for coordinates that are already in memory.
    func bearing(to other: Coordinate) -> Double {
        let latitude = latitude * .pi / 180
        let otherLatitude = other.latitude * .pi / 180
        let longitudes = (other.longitude - longitude) * .pi / 180
        let y = sin(longitudes) * cos(otherLatitude)
        let x = cos(latitude) * sin(otherLatitude) - sin(latitude) * cos(otherLatitude) * cos(longitudes)
        let degrees = atan2(y, x) * 180 / .pi
        return degrees < 0 ? degrees + 360 : degrees
    }
}

extension Double {
    /// The same direction, written so that an arrow takes the short way from the previous one: from
    /// 350° to 10° it turns 20°, not 340°.
    func closestTurn(to previous: Double) -> Double {
        previous + (self - previous).remainder(dividingBy: 360)
    }
}
