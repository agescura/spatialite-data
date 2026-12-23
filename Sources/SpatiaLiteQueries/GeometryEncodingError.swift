import Foundation

/// A geometry that SpatiaLite would save as `NULL`, that has no length and no distance, or that can crash GEOS.
///
/// The database throws it inside the `underlyingError` of a `QueryBindingError`.
public enum GeometryEncodingError: Error, Equatable {
    case empty
    case lineWithOnePoint
    case notFinite
}

extension GeometryEncodingError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .empty: "The geometry, or one of its parts, is empty."
        case .lineWithOnePoint: "A line needs two points or more, but this one has only one."
        case .notFinite: "A coordinate of the geometry is NaN or infinite."
        }
    }
}

protocol Position {
    var isFinite: Bool { get }
}

extension Coordinate: Position {
    var isFinite: Bool { latitude.isFinite && longitude.isFinite }
}

extension ElevatedCoordinate: Position {
    var isFinite: Bool { coordinate.isFinite && elevation.isFinite }
}

extension GeometryEncodingError {
    // GEOS crashes if a ring starts at NaN: it is not equal to itself, so the ring is never closed.
    static func checkPoint(_ position: some Position) throws {
        guard position.isFinite else { throw Self.notFinite }
    }

    static func checkLine(_ positions: [some Position]) throws {
        guard !positions.isEmpty else { throw Self.empty }
        guard positions.count > 1 else { throw Self.lineWithOnePoint }
        try positions.forEach(checkPoint)
    }

    static func checkRings(_ rings: [[some Position]]) throws {
        guard !rings.isEmpty, !rings.contains(where: \.isEmpty) else { throw Self.empty }
        try rings.joined().forEach(checkPoint)
    }

    static func checkParts<Part>(_ parts: [Part], _ check: (Part) throws -> Void) throws {
        guard !parts.isEmpty else { throw Self.empty }
        try parts.forEach(check)
    }
}
