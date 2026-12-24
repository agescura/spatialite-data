import StructuredQueriesCore

public protocol SpatialReference {}

public protocol StoredReference: SpatialReference, SendableMetatype {
    static var srid: SRID { get }
}

public enum WGS84: StoredReference {
    public static let srid = SRID.wgs84
}

/// A reference system in meters, as the UTM zones, where lengths and areas can be measured.
///
/// Web Mercator (EPSG:3857) is not one of them: its meters are only true at the equator.
public protocol MetricReference: SpatialReference, SendableMetatype {}

public enum Projected: MetricReference {}

public protocol SpatialNullability {
    associatedtype Number: QueryRepresentable
    associatedtype Text: QueryRepresentable
}

public enum NotNull: SpatialNullability {
    public typealias Number = Double
    public typealias Text = String
}

public enum Nullable: SpatialNullability {
    public typealias Number = Double?
    public typealias Text = String?
}

public protocol SpatialValue<Shape, Reference> {
    associatedtype Shape: GeometryShape
    associatedtype Reference: SpatialReference
    associatedtype Nullability: SpatialNullability
}

public enum Spatial<
    Shape: GeometryShape,
    Reference: SpatialReference,
    Nullability: SpatialNullability
>: SpatialValue {}

public typealias Geometry<Shape: GeometryShape> = SpatialGeometry<Shape, WGS84>

public struct SpatialGeometry<Shape: GeometryShape, Reference: StoredReference>: SpatialValue, Hashable, Sendable {
    public typealias Nullability = NotNull

    public var coordinates: Shape.Coordinates

    public init(_ coordinates: Shape.Coordinates) {
        self.coordinates = coordinates
    }

    public init(wkb bytes: [UInt8]) throws {
        var reader = _WKBReader(bytes, format: .wkb)
        self.coordinates = try reader.readGeometry(Shape.self)
    }

    public init(spatiaLiteBlob bytes: [UInt8]) throws {
        var reader = _WKBReader(bytes, format: .spatiaLite)
        let coordinates = try reader.readGeometry(Shape.self)
        guard reader.srid == Reference.srid.rawValue else {
            throw GeometryDecodingError.unexpectedSRID(reader.srid ?? 0)
        }
        self.coordinates = coordinates
    }

    public var wkb: [UInt8] {
        Shape._wkb(coordinates)
    }

    public func geoJSONString(precision: Int = 6) -> String {
        Shape._geoJSON(coordinates, precision: precision)
    }
}

extension SpatialGeometry where Shape: MultiPart {
    /// Each one of its points, lines or areas, for example to draw them on a map.
    public var parts: [SpatialGeometry<Shape.Part, Reference>] {
        coordinates.map { SpatialGeometry<Shape.Part, Reference>($0) }
    }
}

extension SpatialGeometry: QueryBindable {
    // SQLiteData saves these bytes as they are when it syncs with iCloud or calls a database function, so they are the
    // ones that SpatiaLite writes, not WKB.
    public var queryBinding: QueryBinding {
        do {
            try Shape._validate(coordinates, srid: Reference.srid)
            return .blob(Shape._spatiaLiteBlob(coordinates, srid: Reference.srid))
        } catch {
            return .invalid(error)
        }
    }

    public var queryFragment: QueryFragment {
        do {
            try Shape._validate(coordinates, srid: Reference.srid)
            return Shape._queryFragment(for: coordinates, srid: Reference.srid)
        } catch {
            return "\(QueryBinding.invalid(error))"
        }
    }

    public init(decoder: inout some QueryDecoder) throws {
        guard let bytes = try decoder.decode([UInt8].self) else {
            throw QueryDecodingError.missingRequiredColumn
        }
        try self.init(spatiaLiteBlob: bytes)
    }
}

extension Optional: SpatialValue where Wrapped: SpatialValue {
    public typealias Shape = Wrapped.Shape
    public typealias Reference = Wrapped.Reference
    public typealias Nullability = Nullable
}

public struct ProjectedSRID: Hashable, Sendable {
    public let rawValue: Int

    fileprivate init(rawValue: Int) {
        self.rawValue = rawValue
    }
}

public struct SRID: RawRepresentable, Hashable, Sendable, ExpressibleByIntegerLiteral {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public init(integerLiteral value: Int) {
        self.rawValue = value
    }

    public static let wgs84: SRID = 4326

    public static func utm(around coordinate: Coordinate) -> ProjectedSRID {
        // There is no zone for it. SpatiaLite does not know this system, so a query that transforms to it throws.
        guard coordinate.isFinite else { return ProjectedSRID(rawValue: -1) }
        // The limits come before Int, because it traps if the number is too big.
        let zone = Int(min(max(((coordinate.longitude + 180) / 6).rounded(.down) + 1, 1), 60))
        return ProjectedSRID(rawValue: (coordinate.latitude >= 0 ? 32_600 : 32_700) + zone)
    }
}
