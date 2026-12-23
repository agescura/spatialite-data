import Foundation

/// A geometry that SpatiaLite would save as `NULL`, or that has no length and no distance.
///
/// The database throws it inside the `underlyingError` of a `QueryBindingError`.
public enum GeometryEncodingError: Error, Equatable {
    case empty
    case lineWithOnePoint
}

extension GeometryEncodingError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .empty: "The geometry, or one of its parts, is empty."
        case .lineWithOnePoint: "A line needs two points or more, but this one has only one."
        }
    }
}

extension GeometryEncodingError {
    static func checkLine<Position>(_ positions: [Position]) throws {
        guard !positions.isEmpty else { throw Self.empty }
        guard positions.count > 1 else { throw Self.lineWithOnePoint }
    }

    static func checkRings<Position>(_ rings: [[Position]]) throws {
        guard !rings.isEmpty, !rings.contains(where: \.isEmpty) else { throw Self.empty }
    }

    static func checkParts<Part>(_ parts: [Part], _ check: (Part) throws -> Void) throws {
        guard !parts.isEmpty else { throw Self.empty }
        try parts.forEach(check)
    }
}
