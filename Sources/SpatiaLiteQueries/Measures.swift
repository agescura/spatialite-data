import StructuredQueriesCore

/// A position with a measure: a number that goes with it, for example the seconds when somebody was there. SQL calls it M.
public struct MeasuredCoordinate: Hashable, Sendable {
    /// The position on the map.
    public var coordinate: Coordinate
    /// The number of the position. For a time, it can be the `timeIntervalSince1970` of a `Date`.
    public var measure: Double

    public init(_ coordinate: Coordinate, measure: Double) {
        self.coordinate = coordinate
        self.measure = measure
    }
}

/// A shape whose positions have a measure. Only some functions keep the measures, so the result of the others does not have
/// them.
public protocol Measured: GeometryShape {
    /// The same shape, without the measures.
    associatedtype UnmeasuredShape: GeometryShape
}

/// One place with its measure.
public enum PointM: Measured {
    public typealias UnmeasuredShape = Point

    public static let _wkbType: UInt32 = 2001
    public static let _geoJSONType = "Point"

    public static func _write(_ position: MeasuredCoordinate, into writer: inout _WKBWriter) {
        writer.write(position.coordinate)
        writer.write(position.measure)
    }

    public static func _read(from reader: inout _WKBReader) throws -> MeasuredCoordinate {
        try reader.readMeasuredCoordinate()
    }

    public static func _geoJSONCoordinates(_ position: MeasuredCoordinate, precision: Int) -> String {
        GeoJSONText.position(position.coordinate, precision: precision)
    }

    public static func _queryFragment(for position: MeasuredCoordinate, srid: SRID) -> QueryFragment {
        """
        MakePointM(\(position.coordinate.longitude), \(position.coordinate.latitude), \(position.measure), \(raw: srid.rawValue))
        """
    }

    public static func _validate(_ position: MeasuredCoordinate, srid: SRID) throws {
        try GeometryEncodingError.checkPoint(position, srid: srid)
    }
}

/// One line with a measure in each position, for example a track with the time. `LineStringZM` also has the elevation.
///
/// `simplify(tolerance:)` and `portion(fromMeasure:toMeasure:)` keep the measures. The other functions that cut a line lose them,
/// and give a line without them.
public enum LineStringM: SingleLine, Measured {
    public typealias PointShape = PointM
    public typealias PartsShape = Curves
    public typealias UnmeasuredShape = LineString

    public static let _wkbType: UInt32 = 2002
    public static let _geoJSONType = "LineString"

    public static func _write(_ positions: [MeasuredCoordinate], into writer: inout _WKBWriter) {
        writer.write(positions)
    }

    public static func _read(from reader: inout _WKBReader) throws -> [MeasuredCoordinate] {
        try reader.readMeasuredCoordinates()
    }

    public static func _geoJSONCoordinates(_ positions: [MeasuredCoordinate], precision: Int) -> String {
        GeoJSONText.positions(positions.map(\.coordinate), precision: precision)
    }

    public static func _validate(_ positions: [MeasuredCoordinate], srid: SRID) throws {
        try GeometryEncodingError.checkLine(positions, srid: srid)
    }
}

/// Several lines with measures in one geometry, for example a track with pauses.
public enum MultiLineStringM: Lineal, Measured {
    public typealias PointShape = PointM
    public typealias PartsShape = Curves
    public typealias UnmeasuredShape = MultiLineString

    public static let _wkbType: UInt32 = 2005
    public static let _geoJSONType = "MultiLineString"

    public static func _write(_ lines: [[MeasuredCoordinate]], into writer: inout _WKBWriter) {
        writer.write(UInt32(lines.count))
        for line in lines {
            writer.writeHeader(LineStringM.self)
            LineStringM._write(line, into: &writer)
        }
    }

    public static func _read(from reader: inout _WKBReader) throws -> [[MeasuredCoordinate]] {
        let count = try reader.readCount()
        return try (0..<count).map { _ in try reader.readGeometry(LineStringM.self) }
    }

    public static func _geoJSONCoordinates(_ lines: [[MeasuredCoordinate]], precision: Int) -> String {
        GeoJSONText.list(lines) { LineStringM._geoJSONCoordinates($0, precision: precision) }
    }

    public static func _validate(_ lines: [[MeasuredCoordinate]], srid: SRID) throws {
        try GeometryEncodingError.checkParts(lines) { try LineStringM._validate($0, srid: srid) }
    }
}

/// One line with measures or several: what a function gives, as the part between two measures. A column cannot have it.
public enum CurvesM: Lineal, Measured {
    public typealias PointShape = PointM
    public typealias PartsShape = Curves
    public typealias UnmeasuredShape = Curves

    public static let _wkbType = MultiLineStringM._wkbType
    public static let _geoJSONType = MultiLineStringM._geoJSONType

    public static func _accepts(_ type: UInt32) -> Bool {
        type == LineStringM._wkbType || type == MultiLineStringM._wkbType
    }

    public static func _write(_ lines: [[MeasuredCoordinate]], into writer: inout _WKBWriter) {
        MultiLineStringM._write(lines, into: &writer)
    }

    public static func _read(from reader: inout _WKBReader) throws -> [[MeasuredCoordinate]] {
        reader.geometryType == LineStringM._wkbType
            ? [try LineStringM._read(from: &reader)]
            : try MultiLineStringM._read(from: &reader)
    }

    public static func _geoJSONCoordinates(_ lines: [[MeasuredCoordinate]], precision: Int) -> String {
        MultiLineStringM._geoJSONCoordinates(lines, precision: precision)
    }

    public static func _validate(_ lines: [[MeasuredCoordinate]], srid: SRID) throws {
        try MultiLineStringM._validate(lines, srid: srid)
    }
}

extension MultiLineStringM: MultiPart { public typealias Part = LineStringM }
extension CurvesM: MultiPart { public typealias Part = LineStringM }

extension _GeometryCoding where Coordinates == MeasuredCoordinate {
    public static func _positions(_ position: MeasuredCoordinate) -> [Coordinate] { [position.coordinate] }
}

extension _GeometryCoding where Coordinates == [MeasuredCoordinate] {
    public static func _positions(_ line: [MeasuredCoordinate]) -> [Coordinate] { line.map(\.coordinate) }
}

extension _GeometryCoding where Coordinates == [[MeasuredCoordinate]] {
    public static func _positions(_ lines: [[MeasuredCoordinate]]) -> [Coordinate] { lines.joined().map(\.coordinate) }
}

extension PointM: ColumnShape {
    public static let _columnType = "POINT"
    public static let _dimension = "XYM"
}

extension LineStringM: ColumnShape {
    public static let _columnType = "LINESTRING"
    public static let _dimension = "XYM"
}

extension MultiLineStringM: ColumnShape {
    public static let _columnType = "MULTILINESTRING"
    public static let _dimension = "XYM"
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Shape: Measured {
    /// The geometry without its measures, for the functions that cannot keep them.
    public func withoutMeasures() -> SQLQueryExpression<
        Spatial<QueryValue.Shape.UnmeasuredShape, QueryValue.Reference, QueryValue.Nullability>
    > {
        SQLQueryExpression(QueryValue.Shape._withoutMeasures("\(self)"))
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Shape == PointM {
    /// The measure of the point.
    public func measure() -> SQLQueryExpression<QueryValue.Nullability.Number> {
        SQLQueryExpression("ST_M(\(self))")
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Shape: Lineal & Measured {
    // Where there is only one position, ST_LocateBetween gives a point.
    func portionBetweenMeasures(_ start: some QueryExpression, _ end: some QueryExpression) -> QueryFragment {
        "ST_CollectionExtract(ST_LocateBetween(\(self), \(start), \(end)), \(raw: LineString._wkbType))"
    }

    /// The lowest measure of the line, for example when a track starts.
    public func minMeasure() -> SQLQueryExpression<QueryValue.Nullability.Number> {
        SQLQueryExpression("ST_MinM(\(self))")
    }

    /// The highest measure of the line, for example when a track ends.
    public func maxMeasure() -> SQLQueryExpression<QueryValue.Nullability.Number> {
        SQLQueryExpression("ST_MaxM(\(self))")
    }

    /// The part of the line between two measures, for example between two times. It has only the positions of the line, so it
    /// starts at the first one that is not before, and ends at the last one that is not after: `point(atMeasure:)` gives what
    /// is between two positions. It is `NULL` if there are not two positions, one after the other.
    public func portion<Start: QueryExpression, End: QueryExpression>(
        fromMeasure start: Start, toMeasure end: End
    ) -> SQLQueryExpression<Spatial<CurvesM, QueryValue.Reference, Nullable>>
    where
        Start.QueryValue: _OptionalPromotable, Start.QueryValue._Optionalized == Double?,
        End.QueryValue: _OptionalPromotable, End.QueryValue._Optionalized == Double?
    {
        SQLQueryExpression(withoutTheElevationOfTheResult(portionBetweenMeasures(start, end)))
    }

    /// The lines of all the rows, or of all the ones in a group, in one geometry, with their measures.
    public func collect() -> SQLQueryExpression<Spatial<CurvesM, QueryValue.Reference, Nullable>> {
        SQLQueryExpression(withoutTheElevationOfTheResult("ST_Collect(\(self))"))
    }

    // The lines with elevation have their own functions, which keep it. A function of an app for any line with measures does
    // not see them.
    private func withoutTheElevationOfTheResult(_ result: QueryFragment) -> QueryFragment {
        QueryValue.Shape.isElevatedAndMeasured ? "CastToXYM(\(result))" : result
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Shape: SingleLine & Measured {
    /// If each measure is higher than the one before, as the time in a track. `point(atMeasure:)` needs it.
    public func isTrajectory() -> SQLQueryExpression<Bool> {
        SQLQueryExpression("ST_IsValidTrajectory(\(self)) = 1")
    }

    /// Where the line has a measure, for example where somebody was at a time. Between two positions, it is in proportion.
    /// It is `NULL` before the first measure and after the last one, and if the line is not a trajectory.
    public func point<Measure: QueryExpression>(
        atMeasure measure: Measure
    ) -> SQLQueryExpression<Spatial<QueryValue.Shape.PointShape, QueryValue.Reference, Nullable>>
    where Measure.QueryValue: _OptionalPromotable, Measure.QueryValue._Optionalized == Double? {
        // Out of the line, the function gives one of its ends, as if somebody were there.
        SQLQueryExpression(
            calculatingOnce("\(self)", "\(measure)") { line, measure in
                """
                CASE WHEN \(measure) BETWEEN ST_MinM(\(line)) AND ST_MaxM(\(line)) \
                THEN ST_TrajectoryInterpolatePoint(\(line), \(measure)) END
                """
            }
        )
    }
}

extension QueryExpression
where QueryValue: SpatialValue, QueryValue.Reference: MetricReference, QueryValue.Shape: SingleLine & Measured {
    /// The measure of the line where it is closest to a point, for example when somebody passed by. If the line is there
    /// more than once, it is the first one.
    public func measure<Other: QueryExpression>(
        closestTo point: Other
    ) -> SQLQueryExpression<Double?>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Shape == Point, Other.QueryValue.Reference == QueryValue.Reference {
        SQLQueryExpression(
            calculatingOnce("\(self)", "\(point)") { line, point in
                ifItHasALength(line, "ST_InterpolatePoint(\(line), \(point))")
            }
        )
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Reference: MetricReference, QueryValue.Shape == LineString {
    /// The line with measures that go from one number to another in proportion to its length, for example the time of
    /// somebody who always goes at the same speed. It is `NULL` if the line has no length.
    public func addingMeasures(
        from start: Double, to end: Double
    ) -> SQLQueryExpression<Spatial<LineStringM, QueryValue.Reference, Nullable>> {
        SQLQueryExpression(measuresAdded(from: start, to: end))
    }
}

extension QueryExpression {
    func measuresAdded(from start: Double, to end: Double) -> QueryFragment {
        calculatingOnce("\(self)") { ifItHasALength($0, "ST_AddMeasure(\($0), \(start), \(end))") }
    }
}

extension QueryExpression
where
    QueryValue: SpatialValue, QueryValue.Reference: MetricReference, QueryValue.Shape: SingleLine & Measured,
    QueryValue.Shape.UnmeasuredShape: SingleLine
{
    /// The part of the line between two fractions of its length, which go from 0 at the start to 1 at the end, without its
    /// measures. `portion(fromMeasure:toMeasure:)` keeps them.
    public func portion<Start: QueryExpression, End: QueryExpression>(
        from start: Start = 0.0,
        to end: End = 1.0
    ) -> SQLQueryExpression<Spatial<QueryValue.Shape.UnmeasuredShape, QueryValue.Reference, Nullable>>
    where
        Start.QueryValue: _OptionalPromotable, Start.QueryValue._Optionalized == Double?,
        End.QueryValue: _OptionalPromotable, End.QueryValue._Optionalized == Double?
    {
        withoutMeasures().portion(from: start, to: end)
    }

    /// The point at a fraction of the length of the line, without its measure: 0 is the start, 1 is the end, and 0.5 is half
    /// the way. `point(atMeasure:)` keeps it.
    public func point<Fraction: QueryExpression>(
        at fraction: Fraction
    ) -> SQLQueryExpression<Spatial<QueryValue.Shape.UnmeasuredShape.PointShape, QueryValue.Reference, Nullable>>
    where Fraction.QueryValue: _OptionalPromotable, Fraction.QueryValue._Optionalized == Double? {
        withoutMeasures().point(at: fraction)
    }
}

// A function of an app for any line does not see these, and its result has no measures.
extension QueryExpression where QueryValue: SpatialValue, QueryValue.Reference: MetricReference, QueryValue.Shape: Lineal & Measured {
    /// The line with fewer points: without the ones that are closer than this to the new line. The others keep their measures.
    ///
    /// It only looks at where the points are, so a stop in the middle of a straight street can disappear. Then, the time between
    /// two points is in proportion to the distance, as if there had been no stop.
    public func simplify(tolerance meters: Double) -> SQLQueryExpression<Spatial<CurvesM, QueryValue.Reference, Nullable>> {
        SQLQueryExpression(withoutTheElevationOfTheResult(simplified(meters)))
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Reference == WGS84, QueryValue.Shape: Lineal & Measured {
    /// The line with fewer points: without the ones that are closer than this to the new line. The others keep their measures.
    /// A degree to the east is shorter than one to the north, so project the line to use meters.
    public func simplify(degrees: Double) -> SQLQueryExpression<Spatial<CurvesM, WGS84, Nullable>> {
        SQLQueryExpression(withoutTheElevationOfTheResult(simplified(degrees)))
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Shape: Lineal & Measured {
    func simplified(_ tolerance: Double) -> QueryFragment {
        "ST_SimplifyPreserveTopology(\(self), \(tolerance))"
    }
}

// Without a length, the functions divide by 0, or give a number that nobody calculated.
private func ifItHasALength(_ line: QueryFragment, _ result: QueryFragment) -> QueryFragment {
    "CASE WHEN ST_Length(\(line)) > 0 AND ST_Length(\(line)) < 1e999 THEN \(result) END"
}
