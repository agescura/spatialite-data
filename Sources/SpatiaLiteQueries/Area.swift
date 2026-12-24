import Foundation

extension Geometry where Shape == Surface {
    /// The area in square meters, without a query. It is measured on a sphere, so it can be 1% wrong. To be more exact,
    /// project the geometry in a query and use `area()`.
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
    let points = ring.map { coordinate in
        (
            x: radius * coordinate.longitude * .pi / 180 * cos(latitude),
            y: radius * coordinate.latitude * .pi / 180
        )
    }
    let twiceArea = zip(points, points.dropFirst() + points.prefix(1)).reduce(0) { sum, pair in
        sum + pair.0.x * pair.1.y - pair.1.x * pair.0.y
    }
    return abs(twiceArea) / 2
}
