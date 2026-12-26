import Foundation

extension Geometry where Shape == Surface {
    /// The area in square meters, without a query. It is measured on a sphere, so it can be 1% wrong. To be more exact,
    /// project the geometry in a query and use `area()`. An area can cross the 180° meridian.
    public var squareMeters: Double {
        coordinates.reduce(0) { total, rings in
            guard let outer = rings.first else { return total }
            return total + ringArea(outer) - rings.dropFirst().reduce(0) { $0 + ringArea($1) }
        }
    }
}

private func ringArea(_ ring: [Coordinate]) -> Double {
    guard ring.count >= 3 else { return 0 }
    let radius = 6_371_008.8
    let latitude = ring.map(\.latitude).reduce(0, +) / Double(ring.count) * .pi / 180
    let points = zip(ring, withoutJumps(ring.map(\.longitude))).map { coordinate, longitude in
        (
            x: radius * longitude * .pi / 180 * cos(latitude),
            y: radius * coordinate.latitude * .pi / 180
        )
    }
    let twiceArea = zip(points, points.dropFirst() + points.prefix(1)).reduce(0) { sum, pair in
        sum + pair.0.x * pair.1.y - pair.1.x * pair.0.y
    }
    return abs(twiceArea) / 2
}

/// From 179° to -179° there are 2 degrees, and not 358, so the second one is 181°. But from -180° to 180° there is the whole
/// world.
private func withoutJumps(_ longitudes: [Double]) -> [Double] {
    longitudes.reduce(into: []) { result, longitude in
        guard let previous = result.last, abs(longitude - previous) != 360 else { return result.append(longitude) }
        result.append(longitude - ((longitude - previous) / 360).rounded() * 360)
    }
}
