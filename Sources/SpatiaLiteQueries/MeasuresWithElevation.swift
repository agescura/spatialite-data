import StructuredQueriesCore

/// A position with its elevation and a measure, for example where somebody was, how high, and when.
public struct ElevatedMeasuredCoordinate: Hashable, Sendable {
    /// The position on the map.
    public var coordinate: Coordinate
    /// The elevation in meters.
    public var elevation: Double
    /// The number of the position. For a time, it can be the `timeIntervalSince1970` of a `Date`.
    public var measure: Double

    public init(_ coordinate: Coordinate, elevation: Double, measure: Double) {
        self.coordinate = coordinate
        self.elevation = elevation
        self.measure = measure
    }

    var withoutMeasure: ElevatedCoordinate {
        ElevatedCoordinate(coordinate, elevation: elevation)
    }
}

/// One place with its elevation and its measure.
public enum PointZM: SinglePoint, Elevated, Measured {
    public typealias UnmeasuredShape = PointZ

    public static let _wkbType: UInt32 = 3001
    public static let _geoJSONType = "Point"

    public static func _write(_ position: ElevatedMeasuredCoordinate, into writer: inout _WKBWriter) {
        writer.write(position.coordinate)
        writer.write(position.elevation)
        writer.write(position.measure)
    }

    public static func _read(from reader: inout _WKBReader) throws -> ElevatedMeasuredCoordinate {
        try reader.readElevatedMeasuredCoordinate()
    }

    public static func _geoJSONCoordinates(_ position: ElevatedMeasuredCoordinate, precision: Int) -> String {
        GeoJSONText.position(position.withoutMeasure, precision: precision)
    }

    public static func _queryFragment(for position: ElevatedMeasuredCoordinate, srid: SRID) -> QueryFragment {
        """
        MakePointZM(\(position.coordinate.longitude), \(position.coordinate.latitude), \(position.elevation), \
        \(position.measure), \(raw: srid.rawValue))
        """
    }

    public static func _validate(_ position: ElevatedMeasuredCoordinate, srid: SRID) throws {
        try GeometryEncodingError.checkPoint(position, srid: srid)
    }
}

/// One line with elevation and a measure in each position, for example a hike with the time.
///
/// `simplify(tolerance:)`, `portion(from:to:)`, `portion(fromMeasure:toMeasure:)` and `point(at:)` keep both. The functions that
/// cut the line where it crosses something, as `intersection(_:)` or `union()`, give a line that only has elevation.
public enum LineStringZM: SingleLine, Elevated, Measured {
    public typealias PointShape = PointZM
    public typealias PartsShape = CurvesZ
    public typealias UnmeasuredShape = LineStringZ

    public static let _wkbType: UInt32 = 3002
    public static let _geoJSONType = "LineString"

    public static func _write(_ positions: [ElevatedMeasuredCoordinate], into writer: inout _WKBWriter) {
        writer.write(positions)
    }

    public static func _read(from reader: inout _WKBReader) throws -> [ElevatedMeasuredCoordinate] {
        try reader.readElevatedMeasuredCoordinates()
    }

    public static func _geoJSONCoordinates(_ positions: [ElevatedMeasuredCoordinate], precision: Int) -> String {
        GeoJSONText.positions(positions.map(\.withoutMeasure), precision: precision)
    }

    public static func _validate(_ positions: [ElevatedMeasuredCoordinate], srid: SRID) throws {
        try GeometryEncodingError.checkLine(positions, srid: srid)
    }
}

/// Several lines with elevation and measures in one geometry, for example a hike with pauses.
public enum MultiLineStringZM: Lineal, Elevated, Measured {
    public typealias PointShape = PointZM
    public typealias PartsShape = CurvesZ
    public typealias UnmeasuredShape = MultiLineStringZ

    public static let _wkbType: UInt32 = 3005
    public static let _geoJSONType = "MultiLineString"

    public static func _write(_ lines: [[ElevatedMeasuredCoordinate]], into writer: inout _WKBWriter) {
        writer.write(UInt32(lines.count))
        for line in lines {
            writer.writeHeader(LineStringZM.self)
            LineStringZM._write(line, into: &writer)
        }
    }

    public static func _read(from reader: inout _WKBReader) throws -> [[ElevatedMeasuredCoordinate]] {
        let count = try reader.readCount()
        return try (0..<count).map { _ in try reader.readGeometry(LineStringZM.self) }
    }

    public static func _geoJSONCoordinates(_ lines: [[ElevatedMeasuredCoordinate]], precision: Int) -> String {
        GeoJSONText.list(lines) { LineStringZM._geoJSONCoordinates($0, precision: precision) }
    }

    public static func _validate(_ lines: [[ElevatedMeasuredCoordinate]], srid: SRID) throws {
        try GeometryEncodingError.checkParts(lines) { try LineStringZM._validate($0, srid: srid) }
    }
}

/// One line with elevation and measures or several: what a function gives, as the part between two measures. A column
/// cannot have it.
public enum CurvesZM: Lineal, Elevated, Measured {
    public typealias PointShape = PointZM
    public typealias PartsShape = CurvesZ
    public typealias UnmeasuredShape = CurvesZ

    public static let _wkbType = MultiLineStringZM._wkbType
    public static let _geoJSONType = MultiLineStringZM._geoJSONType

    public static func _accepts(_ type: UInt32) -> Bool {
        type == LineStringZM._wkbType || type == MultiLineStringZM._wkbType
    }

    public static func _write(_ lines: [[ElevatedMeasuredCoordinate]], into writer: inout _WKBWriter) {
        MultiLineStringZM._write(lines, into: &writer)
    }

    public static func _read(from reader: inout _WKBReader) throws -> [[ElevatedMeasuredCoordinate]] {
        reader.geometryType == LineStringZM._wkbType
            ? [try LineStringZM._read(from: &reader)]
            : try MultiLineStringZM._read(from: &reader)
    }

    public static func _geoJSONCoordinates(_ lines: [[ElevatedMeasuredCoordinate]], precision: Int) -> String {
        MultiLineStringZM._geoJSONCoordinates(lines, precision: precision)
    }

    public static func _validate(_ lines: [[ElevatedMeasuredCoordinate]], srid: SRID) throws {
        try MultiLineStringZM._validate(lines, srid: srid)
    }
}

extension MultiLineStringZM: MultiPart { public typealias Part = LineStringZM }
extension CurvesZM: MultiPart { public typealias Part = LineStringZM }

extension _GeometryCoding where Coordinates == ElevatedMeasuredCoordinate {
    public static func _positions(_ position: ElevatedMeasuredCoordinate) -> [Coordinate] { [position.coordinate] }
}

extension _GeometryCoding where Coordinates == [ElevatedMeasuredCoordinate] {
    public static func _positions(_ line: [ElevatedMeasuredCoordinate]) -> [Coordinate] { line.map(\.coordinate) }
}

extension _GeometryCoding where Coordinates == [[ElevatedMeasuredCoordinate]] {
    public static func _positions(_ lines: [[ElevatedMeasuredCoordinate]]) -> [Coordinate] { lines.joined().map(\.coordinate) }
}

extension PointZM: ColumnShape {
    public static let _columnType = "POINT"
    public static let _dimension = "XYZM"
}

extension LineStringZM: ColumnShape {
    public static let _columnType = "LINESTRING"
    public static let _dimension = "XYZM"
}

extension MultiLineStringZM: ColumnShape {
    public static let _columnType = "MULTILINESTRING"
    public static let _dimension = "XYZM"
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Shape == PointZM {
    /// The measure of the point.
    public func measure() -> SQLQueryExpression<QueryValue.Nullability.Number> {
        SQLQueryExpression("ST_M(\(self))")
    }
}

// The same as the ones of the lines without elevation, but the result has it.
extension QueryExpression where QueryValue: SpatialValue, QueryValue.Shape: Lineal & Measured, QueryValue.Shape.PointShape == PointZM {
    /// The part of the line between two measures, with its elevation. It has only the positions of the line, so it starts at
    /// the first one that is not before, and ends at the last one that is not after. It is `NULL` if there are not two
    /// positions, one after the other.
    public func portion<Start: QueryExpression, End: QueryExpression>(
        fromMeasure start: Start, toMeasure end: End
    ) -> SQLQueryExpression<Spatial<CurvesZM, QueryValue.Reference, Nullable>>
    where
        Start.QueryValue: _OptionalPromotable, Start.QueryValue._Optionalized == Double?,
        End.QueryValue: _OptionalPromotable, End.QueryValue._Optionalized == Double?
    {
        SQLQueryExpression(portionBetweenMeasures(start, end))
    }

    /// The lines of all the rows, or of all the ones in a group, in one geometry, with their elevation and their measures.
    public func collect() -> SQLQueryExpression<Spatial<CurvesZM, QueryValue.Reference, Nullable>> {
        SQLQueryExpression("ST_Collect(\(self))")
    }
}

extension QueryExpression
where
    QueryValue: SpatialValue, QueryValue.Reference: MetricReference, QueryValue.Shape: Lineal & Measured,
    QueryValue.Shape.PointShape == PointZM
{
    /// The line with fewer points: without the ones that are closer than this to the new line. The others keep their elevation
    /// and their measures.
    ///
    /// It only looks at where the points are on the map, so a stop in the middle of a straight street can disappear. Then, the
    /// time between two points is in proportion to the distance, as if there had been no stop.
    public func simplify(tolerance meters: Double) -> SQLQueryExpression<Spatial<CurvesZM, QueryValue.Reference, Nullable>> {
        SQLQueryExpression(simplified(meters))
    }
}

extension QueryExpression
where
    QueryValue: SpatialValue, QueryValue.Reference == WGS84, QueryValue.Shape: Lineal & Measured,
    QueryValue.Shape.PointShape == PointZM
{
    /// The line with fewer points: without the ones that are closer than this to the new line. The others keep their elevation
    /// and their measures. A degree to the east is shorter than one to the north, so project the line to use meters.
    public func simplify(degrees: Double) -> SQLQueryExpression<Spatial<CurvesZM, WGS84, Nullable>> {
        SQLQueryExpression(simplified(degrees))
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Reference: MetricReference, QueryValue.Shape == LineStringZ {
    /// The line with measures that go from one number to another in proportion to its length, for example the time of
    /// somebody who always goes at the same speed. It keeps the elevation. It is `NULL` if the line has no length.
    public func addingMeasures(
        from start: Double, to end: Double
    ) -> SQLQueryExpression<Spatial<LineStringZM, QueryValue.Reference, Nullable>> {
        SQLQueryExpression(measuresAdded(from: start, to: end))
    }
}
