import Foundation

/// A geometry that SpatiaLite would save as `NULL`, that has no length and no distance, or that can crash GEOS.
///
/// The database throws it inside the `underlyingError` of a `QueryBindingError`.
public enum GeometryEncodingError: Error, Equatable {
    /// It has no coordinates, or one of its parts has none.
    case empty
    /// A line needs two points or more.
    case lineWithOnePoint
    /// The ring of an area needs three points or more, without the one that closes it.
    case ringWithTooFewPoints
    /// A coordinate is NaN or infinite.
    case notFinite
    /// There is nothing beyond the poles. Usually the latitude and the longitude are swapped, or are in meters.
    case latitudeOutOfRange
}

extension GeometryEncodingError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .empty: "The geometry, or one of its parts, is empty."
        case .lineWithOnePoint: "A line needs two points or more, but this one has only one."
        case .ringWithTooFewPoints: "A ring needs three points or more."
        case .notFinite: "A coordinate of the geometry is NaN or infinite."
        case .latitudeOutOfRange: "A latitude of the geometry is not between -90 and 90."
        }
    }
}

protocol Position: Equatable {
    var latitude: Double { get }
    var isFinite: Bool { get }
}

extension Coordinate: Position {
    var isFinite: Bool { latitude.isFinite && longitude.isFinite }
}

extension ElevatedCoordinate: Position {
    var latitude: Double { coordinate.latitude }
    var isFinite: Bool { coordinate.isFinite && elevation.isFinite }
}

extension MeasuredCoordinate: Position {
    var latitude: Double { coordinate.latitude }
    var isFinite: Bool { coordinate.isFinite && measure.isFinite }
}

extension ElevatedMeasuredCoordinate: Position {
    var latitude: Double { coordinate.latitude }
    var isFinite: Bool { coordinate.isFinite && elevation.isFinite && measure.isFinite }
}

extension GeometryEncodingError {
    // GEOS crashes if a ring starts at NaN: it is not equal to itself, so the ring is never closed.
    static func checkPoint(_ position: some Position, srid: SRID) throws {
        guard position.isFinite else { throw Self.notFinite }
        // Beyond 180 degrees of longitude there is the other side of the meridian, and the other systems are in meters.
        guard srid != .wgs84 || abs(position.latitude) <= 90 else { throw Self.latitudeOutOfRange }
    }

    static func checkLine(_ positions: [some Position], srid: SRID) throws {
        guard !positions.isEmpty else { throw Self.empty }
        guard positions.count > 1 else { throw Self.lineWithOnePoint }
        for position in positions { try checkPoint(position, srid: srid) }
    }

    static func checkRings(_ rings: [[some Position]], srid: SRID) throws {
        guard !rings.isEmpty, !rings.contains(where: \.isEmpty) else { throw Self.empty }
        for position in rings.joined() { try checkPoint(position, srid: srid) }
        // A point that is again at the end only closes the ring.
        let hasEnoughPoints = rings.allSatisfy { $0.count - ($0.first == $0.last ? 1 : 0) >= 3 }
        guard hasEnoughPoints else { throw Self.ringWithTooFewPoints }
    }

    static func checkParts<Part>(_ parts: [Part], _ check: (Part) throws -> Void) throws {
        guard !parts.isEmpty else { throw Self.empty }
        try parts.forEach(check)
    }
}
