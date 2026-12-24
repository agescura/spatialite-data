import StructuredQueriesCore

/// What the coordinates of a geometry mean: their coordinate reference system. Two geometries in different systems
/// cannot be compared.
public protocol SpatialReference {}

/// A reference system that a column can have. Declare one for each system that the app uses. If it is in meters, it is
/// also a `MetricReference`, and then the lengths and the areas can be measured:
///
/// ```swift
/// enum ETRS89UTM31N: StoredReference, MetricReference {
///     static let srid: SRID = 25831
/// }
/// ```
public protocol StoredReference: SpatialReference, SendableMetatype {
    /// The number of the system, which is its EPSG code.
    static var srid: SRID { get }
}

/// The system of the GPS and of most maps, in degrees of latitude and longitude.
public enum WGS84: StoredReference {
    public static let srid = SRID.wgs84
}

/// A reference system in meters, as the UTM zones, where lengths and areas can be measured.
///
/// Web Mercator (EPSG:3857) is not one of them: its meters are only true at the equator.
public protocol MetricReference: SpatialReference, SendableMetatype {}

/// The system of a geometry after `transform(to:)` with a UTM zone, which the compiler does not know. It is in meters.
public enum Projected: MetricReference {}

/// If a geometry can be `NULL`, and then also what is measured with it.
public protocol SpatialNullability {
    /// What a distance or a length is: `Double` or `Double?`.
    associatedtype Number: QueryRepresentable
    /// What a text is, as the GeoJSON: `String` or `String?`.
    associatedtype Text: QueryRepresentable
}

/// There is always a geometry.
public enum NotNull: SpatialNullability {
    public typealias Number = Double
    public typealias Text = String
}

/// There can be no geometry, as in the intersection of two areas that are apart.
public enum Nullable: SpatialNullability {
    public typealias Number = Double?
    public typealias Text = String?
}

/// What has a geometry in a query: a column, a `Geometry`, or the result of a function.
public protocol SpatialValue<Shape, Reference> {
    /// A point, a line, an area, or several of them.
    associatedtype Shape: GeometryShape
    /// The reference system of its coordinates.
    associatedtype Reference: SpatialReference
    /// If it can be `NULL`.
    associatedtype Nullability: SpatialNullability
}

/// The result of a spatial function. It can go into another function, and `asGeometry()` reads it.
public enum Spatial<
    Shape: GeometryShape,
    Reference: SpatialReference,
    Nullability: SpatialNullability
>: SpatialValue {}

/// A geometry in WGS 84, for the property of a table and for the values of a query:
///
/// ```swift
/// @Table struct Fountain {
///     let id: Int
///     var location: Geometry<Point>
/// }
///
/// let fountain = Fountain(id: 1, location: Geometry(Coordinate(latitude: 41.387, longitude: 2.17)))
/// ```
public typealias Geometry<Shape: GeometryShape> = SpatialGeometry<Shape, WGS84>

/// A geometry in the reference system of a column. In WGS 84, its name is `Geometry`.
public struct SpatialGeometry<Shape: GeometryShape, Reference: StoredReference>: SpatialValue, Hashable, Sendable {
    public typealias Nullability = NotNull

    /// One position in a point, an array of them in a line, and an array of rings in an area. If the shape has several
    /// points, lines or areas, an array of what each one has.
    public var coordinates: Shape.Coordinates

    /// A geometry with these coordinates. If they are not right, as a line with only one point, the database throws a
    /// `GeometryEncodingError` when it uses the geometry.
    public init(_ coordinates: Shape.Coordinates) {
        self.coordinates = coordinates
    }

    /// Reads a geometry in WKB, a binary format that most databases and libraries know. If it is another shape, it
    /// throws a `GeometryDecodingError`.
    public init(wkb bytes: [UInt8]) throws {
        var reader = _WKBReader(bytes, format: .wkb)
        self.coordinates = try reader.readGeometry(Shape.self)
    }

    /// Reads a geometry in the format of SpatiaLite, as a column has it. If it is another shape, or is in another
    /// reference system, it throws a `GeometryDecodingError`.
    public init(spatiaLiteBlob bytes: [UInt8]) throws {
        var reader = _WKBReader(bytes, format: .spatiaLite)
        let coordinates = try reader.readGeometry(Shape.self)
        guard reader.srid == Reference.srid.rawValue else {
            throw GeometryDecodingError.unexpectedSRID(reader.srid ?? 0)
        }
        self.coordinates = coordinates
    }

    /// The geometry in WKB, a binary format that most databases and libraries know. It does not say the reference
    /// system.
    public var wkb: [UInt8] {
        Shape._wkb(coordinates)
    }

    /// The geometry in GeoJSON, without a query. The precision is the number of decimals: with 6, it is some 10
    /// centimeters. GeoJSON is always in WGS 84, so transform a geometry that is in another reference system.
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

/// The number of a UTM zone, which `SRID.utm(around:)` gives.
public struct ProjectedSRID: Hashable, Sendable {
    /// The EPSG code of the zone.
    public let rawValue: Int

    fileprivate init(rawValue: Int) {
        self.rawValue = rawValue
    }
}

/// The number of a reference system, which is its EPSG code.
public struct SRID: RawRepresentable, Hashable, Sendable, ExpressibleByIntegerLiteral {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public init(integerLiteral value: Int) {
        self.rawValue = value
    }

    /// The system of the GPS and of most maps, in degrees.
    public static let wgs84: SRID = 4326

    /// The UTM zone of a place, to measure in meters around it. A zone is 6 degrees wide, and the lengths in it are
    /// 0.1% wrong at most. The farther from it, the more they are.
    public static func utm(around coordinate: Coordinate) -> ProjectedSRID {
        // There is no zone for it. SpatiaLite does not know this system, so a query that transforms to it throws.
        guard coordinate.isFinite else { return ProjectedSRID(rawValue: -1) }
        // The limits come before Int, because it traps if the number is too big.
        let zone = Int(min(max(((coordinate.longitude + 180) / 6).rounded(.down) + 1, 1), 60))
        return ProjectedSRID(rawValue: (coordinate.latitude >= 0 ? 32_600 : 32_700) + zone)
    }
}
