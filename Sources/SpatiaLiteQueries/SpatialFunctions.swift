import StructuredQueriesCore

// The relations return -1 if a geometry is missing, and SQL takes -1 as true. That is why they are compared with 1.
extension QueryExpression where QueryValue: SpatialValue {
    public func intersects<Other: QueryExpression>(
        _ other: Other
    ) -> SQLQueryExpression<Bool>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Reference == QueryValue.Reference {
        SQLQueryExpression("ST_Intersects(\(self), \(other)) = 1")
    }

    public func within<Other: QueryExpression>(
        _ other: Other
    ) -> SQLQueryExpression<Bool>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Reference == QueryValue.Reference {
        SQLQueryExpression("ST_Within(\(self), \(other)) = 1")
    }

    public func touches<Other: QueryExpression>(
        _ other: Other
    ) -> SQLQueryExpression<Bool>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Reference == QueryValue.Reference {
        SQLQueryExpression("ST_Touches(\(self), \(other)) = 1")
    }

    public func isCovered<Other: QueryExpression>(
        by other: Other
    ) -> SQLQueryExpression<Bool>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Shape: Areal, Other.QueryValue.Reference == QueryValue.Reference {
        SQLQueryExpression(covered("ST_CoveredBy(\(self), \(other))", "\(self)", "\(other)"))
    }
}

// Some functions crash if GEOS cannot build one of the geometries, for example an area with a ring of one point.
// ST_Intersects finds those before it asks GEOS, and then it does not answer 0 or 1.
private func covered(_ relation: QueryFragment, _ geometry: QueryFragment, _ other: QueryFragment) -> QueryFragment {
    "CASE ST_Intersects(\(geometry), \(other)) WHEN 1 THEN \(relation) = 1 ELSE 0 END"
}

private func measured(_ measure: QueryFragment, _ geometry: QueryFragment, _ other: QueryFragment) -> QueryFragment {
    "CASE WHEN ST_Intersects(\(geometry), \(other)) IN (0, 1) THEN \(measure) END"
}

extension QueryExpression where QueryValue: SpatialValue {
    // If the geometry has elevation, so do the points and the areas that come out of it.
    fileprivate func withoutElevation(_ result: QueryFragment) -> QueryFragment {
        QueryValue.Shape.canHaveElevation ? "CastToXY(\(result))" : result
    }

    // Where the geometries cross, ST_ClosestPoint gives the end of a line, a point of the edge of an area, or NULL.
    fileprivate func closestPoint<Other: QueryExpression>(toAny other: Other) -> QueryFragment
    where Other.QueryValue: SpatialValue {
        let common: QueryFragment
        let closest: QueryFragment
        if Other.QueryValue.Shape.self == Point.self {
            common = "\(other)"
            closest = "ifnull(ST_ClosestPoint(\(self), \(other)), \(other))"
        } else {
            common = "ST_PointOnSurface(ST_Intersection(\(self), \(other)))"
            closest = "ST_ClosestPoint(\(self), \(other))"
        }
        return withoutElevation(
            "CASE ST_Intersects(\(self), \(other)) WHEN 1 THEN \(common) WHEN 0 THEN \(closest) END"
        )
    }

    // Too far from its zone, ST_Transform gives infinite coordinates, and with a line of them ST_Buffer crashes.
    fileprivate func buffered(by distance: Double) -> QueryFragment {
        let buffer = withoutElevation("ST_Buffer(\(self), \(distance))")
        return QueryValue.Shape.canHaveLines ? "CASE WHEN MbrMaxX(\(self)) < 1e999 THEN \(buffer) END" : buffer
    }
}

// The checks also return -1 if the geometry is missing.
extension QueryExpression where QueryValue: SpatialValue {
    public func isValid() -> SQLQueryExpression<Bool> {
        SQLQueryExpression("ST_IsValid(\(self)) = 1")
    }

    public func invalidReason() -> SQLQueryExpression<String?> {
        // The reason of a valid geometry is "Valid Geometry".
        SQLQueryExpression("CASE ST_IsValid(\(self)) WHEN 0 THEN ST_IsValidReason(\(self)) END")
    }

    public func isSimple() -> SQLQueryExpression<Bool> {
        SQLQueryExpression("ST_IsSimple(\(self)) = 1")
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Shape: Areal {
    public func makeValid() -> SQLQueryExpression<Spatial<Surface, QueryValue.Reference, Nullable>> {
        // GEOSMakeValid can leave lines where an area has no width, and two areas with an edge in common, which are
        // not valid until they are one.
        let areas: QueryFragment = """
            ST_CollectionExtract(\(repaired("EnsureClosedRings(\(self))")), \(raw: Polygon._wkbType))
            """
        return SQLQueryExpression(withoutElevation("ST_UnaryUnion(\(areas))"))
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Shape: Lineal {
    public func makeValid() -> SQLQueryExpression<Spatial<QueryValue.Shape.PartsShape, QueryValue.Reference, Nullable>> {
        SQLQueryExpression(repaired("\(self)"))
    }
}

// GEOSMakeValid crashes if GEOS cannot build the geometry, for example with a ring of one point. SpatiaLite finds those
// before it asks GEOS, and only then the reason starts with "Invalid: ".
private func repaired(_ geometry: QueryFragment) -> QueryFragment {
    """
    CASE WHEN ST_IsValidReason(\(geometry)) NOT LIKE 'Invalid: %' THEN GEOSMakeValid(\(geometry), 0) END
    """
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Reference: StoredReference {
    @_disfavoredOverload
    public func closestPoint<Other: QueryExpression>(
        to point: Other
    ) -> SQLQueryExpression<Spatial<Point, QueryValue.Reference, Nullable>>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Shape == Point, Other.QueryValue.Reference == QueryValue.Reference {
        SQLQueryExpression(closestPoint(toAny: point))
    }
}

extension QueryExpression where QueryValue: SpatialValue {
    public func ifNull<Other: QueryExpression>(
        _ other: Other
    ) -> SQLQueryExpression<Spatial<QueryValue.Shape, QueryValue.Reference, Other.QueryValue.Nullability>>
    where
        Other.QueryValue: SpatialValue,
        Other.QueryValue.Shape == QueryValue.Shape,
        Other.QueryValue.Reference == QueryValue.Reference
    {
        SQLQueryExpression("COALESCE(\(self), \(other))")
    }
}

extension QueryExpression where QueryValue: SpatialValue {
    /// The rectangle around the geometries of all the rows, for example to show them on a map. It is `NULL` if there are no
    /// rows, and it goes around the whole world if there are some at both sides of the 180° meridian.
    public func extent() -> SQLQueryExpression<Spatial<Polygon, QueryValue.Reference, Nullable>> {
        SQLQueryExpression("Extent(\(self))")
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Shape == Point {
    /// The points of all the rows, or of all the ones in a group.
    public func collect() -> SQLQueryExpression<Spatial<MultiPoint, QueryValue.Reference, Nullable>> {
        // ST_Collect gives a POINT if there is only one.
        SQLQueryExpression("CastToMultiPoint(ST_Collect(\(self)))")
    }
}

extension QueryExpression where QueryValue: SpatialValue {
    /// The center of the geometry. After `collect()`, it is the average of all the points. The center of an area can be
    /// outside of it, for example if it has the shape of a U: `pointOnSurface()` is always inside.
    public func centroid() -> SQLQueryExpression<Spatial<Point, QueryValue.Reference, Nullable>> {
        SQLQueryExpression("ST_Centroid(\(self))")
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Reference == WGS84, QueryValue.Shape == Point {
    /// The center of the cell where the point is, in a grid that covers the world. To show how many points there are in each
    /// part of a map, and not hundreds of them, group the rows by it.
    public func gridCell(degrees: Double) -> SQLQueryExpression<Spatial<Point, WGS84, Nullable>> {
        SQLQueryExpression("SnapToGrid(\(self), \(degrees))")
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Reference: MetricReference, QueryValue.Shape == Point {
    /// The center of the cell where the point is, in a grid of squares.
    public func gridCell(meters: Double) -> SQLQueryExpression<Spatial<Point, QueryValue.Reference, Nullable>> {
        SQLQueryExpression("SnapToGrid(\(self), \(meters))")
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Shape: Lineal {
    public func collect() -> SQLQueryExpression<Spatial<QueryValue.Shape.PartsShape, QueryValue.Reference, Nullable>> {
        SQLQueryExpression("ST_Collect(\(self))")
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Shape == MultiPoint {
    public func concaveHull(factor: Double = 3) -> SQLQueryExpression<Spatial<Surface, QueryValue.Reference, Nullable>> {
        SQLQueryExpression("ConcaveHull(\(self), \(factor))")
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Shape: Areal {
    public func intersection<Other: QueryExpression>(
        _ other: Other
    ) -> SQLQueryExpression<Spatial<Surface, QueryValue.Reference, Nullable>>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Shape: Areal, Other.QueryValue.Reference == QueryValue.Reference {
        // Where two areas only touch, ST_Intersection gives lines and points.
        SQLQueryExpression(
            withoutElevation("ST_CollectionExtract(ST_Intersection(\(self), \(other)), \(raw: Polygon._wkbType))")
        )
    }

    public func difference<Other: QueryExpression>(
        _ other: Other
    ) -> SQLQueryExpression<Spatial<Surface, QueryValue.Reference, Nullable>>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Shape: Areal, Other.QueryValue.Reference == QueryValue.Reference {
        SQLQueryExpression(withoutElevation("ST_Difference(\(self), \(other))"))
    }

    public func contains<Other: QueryExpression>(
        _ other: Other
    ) -> SQLQueryExpression<Bool>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Reference == QueryValue.Reference {
        SQLQueryExpression("ST_Contains(\(self), \(other)) = 1")
    }

    public func covers<Other: QueryExpression>(
        _ other: Other
    ) -> SQLQueryExpression<Bool>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Reference == QueryValue.Reference {
        SQLQueryExpression(covered("ST_Covers(\(self), \(other))", "\(self)", "\(other)"))
    }

    public func union() -> SQLQueryExpression<Spatial<Surface, QueryValue.Reference, Nullable>> {
        SQLQueryExpression(withoutElevation("ST_Union(\(self))"))
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Shape == Polygon {
    public func exteriorRing() -> SQLQueryExpression<Spatial<LineString, QueryValue.Reference, QueryValue.Nullability>> {
        SQLQueryExpression("ST_ExteriorRing(\(self))")
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Shape: Lineal {
    public func intersection<Other: QueryExpression>(
        _ other: Other
    ) -> SQLQueryExpression<Spatial<QueryValue.Shape.PartsShape, QueryValue.Reference, Nullable>>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Shape: Areal, Other.QueryValue.Reference == QueryValue.Reference {
        // Where a line only touches an area, ST_Intersection gives points.
        SQLQueryExpression("ST_CollectionExtract(ST_Intersection(\(self), \(other)), \(raw: LineString._wkbType))")
    }

    public func difference<Other: QueryExpression>(
        _ other: Other
    ) -> SQLQueryExpression<Spatial<QueryValue.Shape.PartsShape, QueryValue.Reference, Nullable>>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Shape: Areal, Other.QueryValue.Reference == QueryValue.Reference {
        SQLQueryExpression("ST_Difference(\(self), \(other))")
    }

    /// The points where the line crosses or touches another one. It is `NULL` if there are none. Where both lines go the same
    /// way, there are no points.
    public func crossings<Other: QueryExpression>(
        with other: Other
    ) -> SQLQueryExpression<Spatial<MultiPoint, QueryValue.Reference, Nullable>>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Shape: Lineal, Other.QueryValue.Reference == QueryValue.Reference {
        SQLQueryExpression(
            withoutElevation(
                """
                CastToMultiPoint(\
                ST_CollectionExtract(ST_Intersection(\(self), \(other)), \(raw: Point._wkbType)))
                """
            )
        )
    }

    public func union() -> SQLQueryExpression<Spatial<QueryValue.Shape.PartsShape, QueryValue.Reference, Nullable>> {
        SQLQueryExpression("ST_Union(\(self))")
    }

    public func dissolvePoints() -> SQLQueryExpression<Spatial<MultiPoint, QueryValue.Reference, Nullable>> {
        SQLQueryExpression(withoutElevation("ST_DissolvePoints(\(self))"))
    }

    public func reverse() -> SQLQueryExpression<Spatial<QueryValue.Shape, QueryValue.Reference, QueryValue.Nullability>> {
        SQLQueryExpression("ST_Reverse(\(self))")
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Shape: SingleLine {
    public func startPoint() -> SQLQueryExpression<
        Spatial<QueryValue.Shape.PointShape, QueryValue.Reference, QueryValue.Nullability>
    > {
        SQLQueryExpression("ST_StartPoint(\(self))")
    }

    public func endPoint() -> SQLQueryExpression<
        Spatial<QueryValue.Shape.PointShape, QueryValue.Reference, QueryValue.Nullability>
    > {
        SQLQueryExpression("ST_EndPoint(\(self))")
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Shape: Lineal {
    public func startPoint() -> SQLQueryExpression<
        Spatial<QueryValue.Shape.PointShape, QueryValue.Reference, Nullable>
    > {
        SQLQueryExpression("ST_StartPoint(ST_GeometryN(\(self), 1))")
    }

    public func endPoint() -> SQLQueryExpression<
        Spatial<QueryValue.Shape.PointShape, QueryValue.Reference, Nullable>
    > {
        SQLQueryExpression("ST_EndPoint(ST_GeometryN(\(self), ST_NumGeometries(\(self))))")
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Shape: SingleLine, QueryValue.Shape.PointShape == PointZ {
    /// How many meters the line goes up. What it goes down does not count.
    public func ascent() -> SQLQueryExpression<QueryValue.Nullability.Number> {
        SQLQueryExpression("UphillHeight(\(self))")
    }

    /// How many meters the line goes down. What it goes up does not count.
    public func descent() -> SQLQueryExpression<QueryValue.Nullability.Number> {
        SQLQueryExpression("DownhillHeight(\(self))")
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Shape: Lineal, QueryValue.Shape.PointShape == PointZ {
    /// How many meters the lines go up. What is between the end of one and the start of the next does not count.
    public func ascent() -> SQLQueryExpression<QueryValue.Nullability.Number> {
        SQLQueryExpression(sumOfParts("UphillHeight"))
    }

    /// How many meters the lines go down. What is between the end of one and the start of the next does not count.
    public func descent() -> SQLQueryExpression<QueryValue.Nullability.Number> {
        SQLQueryExpression(sumOfParts("DownhillHeight"))
    }

    // These functions give NULL if there are several lines.
    private func sumOfParts(_ height: QueryFragment) -> QueryFragment {
        """
        (WITH RECURSIVE "parts"("part") AS (\
        SELECT 1 UNION ALL SELECT "part" + 1 FROM "parts" WHERE "part" < ST_NumGeometries(\(self))) \
        SELECT sum(\(height)(ST_GeometryN(\(self), "part"))) FROM "parts")
        """
    }
}

extension Geometry where Shape == Point {
    public static func make(
        latitude: some QueryExpression<Double>,
        longitude: some QueryExpression<Double>
    ) -> SQLQueryExpression<Geometry<Point>> {
        SQLQueryExpression("MakePoint(\(longitude), \(latitude), \(raw: SRID.wgs84.rawValue))")
    }
}

extension Geometry where Shape == MultiLineString {
    public static func fromGeoJSON(_ text: String) -> SQLQueryExpression<Geometry<MultiLineString>?> {
        SQLQueryExpression(
            "CastToMultiLineString(CastToXY(SetSRID(GeomFromGeoJSON(\(bind: text)), \(raw: SRID.wgs84.rawValue))))"
        )
    }
}

extension Geometry where Shape == GeometryCollection {
    public static func fromGeoJSON(_ text: String) -> SQLQueryExpression<Geometry<GeometryCollection>?> {
        SQLQueryExpression(
            "CastToGeometryCollection(SetSRID(GeomFromGeoJSON(\(bind: text)), \(raw: SRID.wgs84.rawValue)))"
        )
    }
}

extension QueryExpression where QueryValue: SpatialValue {
    /// The geometry in meters, to measure it.
    public func transform(
        to srid: ProjectedSRID
    ) -> SQLQueryExpression<Spatial<QueryValue.Shape, Projected, QueryValue.Nullability>> {
        SQLQueryExpression("ST_Transform(\(self), \(srid.rawValue))")
    }

    /// The geometry in the reference system of a column, to save it there or to compare it with the geometries of others.
    public func transform<Reference: StoredReference>(
        to reference: Reference.Type
    ) -> SQLQueryExpression<Spatial<QueryValue.Shape, Reference, QueryValue.Nullability>> {
        SQLQueryExpression("ST_Transform(\(self), \(raw: Reference.srid.rawValue))")
    }

    public func transformToWGS84() -> SQLQueryExpression<Spatial<QueryValue.Shape, WGS84, QueryValue.Nullability>> {
        transform(to: WGS84.self)
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Reference == WGS84 {
    // A type cannot combine the nullability of two geometries, so every distance is declared twice.
    public func distance<Other: QueryExpression>(
        to point: Other
    ) -> SQLQueryExpression<QueryValue.Nullability.Number>
    where
        Other.QueryValue: SpatialValue,
        Other.QueryValue.Shape == Point,
        Other.QueryValue.Reference == WGS84,
        Other.QueryValue.Nullability == NotNull
    {
        SQLQueryExpression("ST_Distance(\(closestPoint(to: point)), \(point), 1)")
    }

    @_disfavoredOverload
    public func distance<Other: QueryExpression>(
        to point: Other
    ) -> SQLQueryExpression<Double?>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Shape == Point, Other.QueryValue.Reference == WGS84 {
        SQLQueryExpression("ST_Distance(\(closestPoint(to: point)), \(point), 1)")
    }

    // SpatiaLite looks for the closest point in degrees, but a degree of longitude is shorter than a degree of
    // latitude. The scale is how much shorter, on the WGS 84 ellipsoid, at the latitude of the point.
    public func closestPoint<Other: QueryExpression>(
        to point: Other
    ) -> SQLQueryExpression<Spatial<Point, WGS84, Nullable>>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Shape == Point, Other.QueryValue.Reference == WGS84 {
        let cosine: QueryFragment = "cos(radians(ST_Y(\(point))))"
        let scale: QueryFragment = "(\(cosine) * (1 + 0.00673949674 * pow(\(cosine), 2)))"
        return SQLQueryExpression(
            withoutElevation(
                """
                CASE ST_Intersects(\(self), \(point)) WHEN 1 THEN \(point) \
                WHEN 0 THEN ifnull(ScaleCoords(ST_ClosestPoint(\
                ScaleCoords(\(self), \(scale), 1), ScaleCoords(\(point), \(scale), 1)\
                ), 1 / \(scale), 1), \(point)) END
                """
            )
        )
    }

    @available(*, unavailable, message: "One of the two has to be a point. Project both with 'transform(to:)' first.")
    public func distance<Other: QueryExpression>(
        to other: Other
    ) -> SQLQueryExpression<QueryValue.Nullability.Number>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Reference == WGS84, Other.QueryValue.Nullability == NotNull {
        fatalError()
    }

    @available(*, unavailable, message: "One of the two has to be a point. Project both with 'transform(to:)' first.")
    public func distance<Other: QueryExpression>(
        to other: Other
    ) -> SQLQueryExpression<Double?>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Reference == WGS84 {
        fatalError()
    }

    @available(*, unavailable, message: "The other one has to be a point. Project both with 'transform(to:)' first.")
    public func closestPoint<Other: QueryExpression>(
        to other: Other
    ) -> SQLQueryExpression<Spatial<Point, WGS84, Nullable>>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Reference == WGS84 {
        fatalError()
    }

    public func geoJSON(precision: Int = 6) -> SQLQueryExpression<QueryValue.Nullability.Text> {
        SQLQueryExpression("AsGeoJSON(\(self), \(precision))")
    }

    public func wkt() -> SQLQueryExpression<QueryValue.Nullability.Text> {
        SQLQueryExpression("AsText(\(self))")
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Reference == WGS84, QueryValue.Shape == Point {
    public func distance<Other: QueryExpression>(
        to point: Other
    ) -> SQLQueryExpression<QueryValue.Nullability.Number>
    where
        Other.QueryValue: SpatialValue,
        Other.QueryValue.Shape == Point,
        Other.QueryValue.Reference == WGS84,
        Other.QueryValue.Nullability == NotNull
    {
        SQLQueryExpression("ST_Distance(\(self), \(point), 1)")
    }

    @_disfavoredOverload
    public func distance<Other: QueryExpression>(
        to point: Other
    ) -> SQLQueryExpression<Double?>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Shape == Point, Other.QueryValue.Reference == WGS84 {
        SQLQueryExpression("ST_Distance(\(self), \(point), 1)")
    }

    public func distance<Other: QueryExpression>(
        to other: Other
    ) -> SQLQueryExpression<QueryValue.Nullability.Number>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Reference == WGS84, Other.QueryValue.Nullability == NotNull {
        SQLQueryExpression(other.distance(to: self).queryFragment)
    }

    @_disfavoredOverload
    public func distance<Other: QueryExpression>(
        to other: Other
    ) -> SQLQueryExpression<Double?>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Reference == WGS84 {
        SQLQueryExpression(other.distance(to: self).queryFragment)
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Nullability == NotNull {
    public func byteCount() -> SQLQueryExpression<Int> {
        SQLQueryExpression("length(\(self))")
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Reference: StoredReference, QueryValue.Nullability == NotNull {
    public func asGeometry() -> SQLQueryExpression<SpatialGeometry<QueryValue.Shape, QueryValue.Reference>> {
        SQLQueryExpression(queryFragment)
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Reference: StoredReference, QueryValue.Nullability == Nullable {
    public func asGeometry() -> SQLQueryExpression<SpatialGeometry<QueryValue.Shape, QueryValue.Reference>?> {
        SQLQueryExpression(queryFragment)
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Reference == WGS84, QueryValue.Shape: Lineal {
    public func length() -> SQLQueryExpression<QueryValue.Nullability.Number> {
        SQLQueryExpression("ST_Length(\(self), 1)")
    }

    public func length<Area: QueryExpression>(
        within area: Area
    ) -> SQLQueryExpression<Double?>
    where Area.QueryValue: SpatialValue, Area.QueryValue.Shape: Areal, Area.QueryValue.Reference == WGS84 {
        // A line on the edge is not within the area, and then the intersection is the whole line.
        SQLQueryExpression(
            """
            CASE WHEN \(within(area)) THEN ST_Length(\(self), 1) \
            ELSE ST_Length(ST_Intersection(\(self), \(area)), 1) END
            """
        )
    }

    public func simplify(degrees: Double) -> SQLQueryExpression<Spatial<QueryValue.Shape.PartsShape, WGS84, Nullable>> {
        SQLQueryExpression("ST_SimplifyPreserveTopology(\(self), \(degrees))")
    }
}

extension QueryExpression where QueryValue: SpatialValue {
    public func compressed() -> SQLQueryExpression<QueryValue> {
        SQLQueryExpression("CompressGeometry(\(self))")
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Reference == WGS84 {
    public func buffer(degrees: Double) -> SQLQueryExpression<Spatial<Surface, WGS84, Nullable>> {
        SQLQueryExpression(buffered(by: degrees))
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Reference == WGS84, QueryValue.Shape: Areal {
    public func simplify(degrees: Double) -> SQLQueryExpression<Spatial<Surface, WGS84, Nullable>> {
        SQLQueryExpression(withoutElevation("ST_SimplifyPreserveTopology(\(self), \(degrees))"))
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Reference: MetricReference {
    public func buffer(meters: Double) -> SQLQueryExpression<Spatial<Surface, QueryValue.Reference, Nullable>> {
        SQLQueryExpression(buffered(by: meters))
    }

    public func distance<Other: QueryExpression>(
        to other: Other
    ) -> SQLQueryExpression<QueryValue.Nullability.Number>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Reference == QueryValue.Reference, Other.QueryValue.Nullability == NotNull {
        SQLQueryExpression("ST_Distance(\(self), \(other))")
    }

    @_disfavoredOverload
    public func distance<Other: QueryExpression>(
        to other: Other
    ) -> SQLQueryExpression<Double?>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Reference == QueryValue.Reference {
        SQLQueryExpression("ST_Distance(\(self), \(other))")
    }

    public func closestPoint<Other: QueryExpression>(
        to other: Other
    ) -> SQLQueryExpression<Spatial<Point, QueryValue.Reference, Nullable>>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Reference == QueryValue.Reference {
        SQLQueryExpression(closestPoint(toAny: other))
    }

    public func hausdorffDistance<Other: QueryExpression>(
        to other: Other
    ) -> SQLQueryExpression<Double?>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Reference == QueryValue.Reference {
        SQLQueryExpression(measured("ST_HausdorffDistance(\(self), \(other))", "\(self)", "\(other)"))
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Reference: MetricReference, QueryValue.Shape: Lineal {
    public func length() -> SQLQueryExpression<Double?> {
        SQLQueryExpression("ST_Length(\(self))")
    }

    public func simplify(tolerance meters: Double) -> SQLQueryExpression<Spatial<QueryValue.Shape.PartsShape, QueryValue.Reference, Nullable>> {
        SQLQueryExpression("ST_SimplifyPreserveTopology(\(self), \(meters))")
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Reference: MetricReference, QueryValue.Shape: Areal {
    public func area() -> SQLQueryExpression<Double?> {
        SQLQueryExpression("ST_Area(\(self))")
    }

    public func simplify(tolerance meters: Double) -> SQLQueryExpression<Spatial<Surface, QueryValue.Reference, Nullable>> {
        SQLQueryExpression(withoutElevation("ST_SimplifyPreserveTopology(\(self), \(meters))"))
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Reference: MetricReference, QueryValue.Shape: SingleLine {
    public func points(every meters: Double) -> SQLQueryExpression<Spatial<MultiPoint, QueryValue.Reference, Nullable>> {
        // The function never ends with a line that cannot be projected, and crashes with a line of one point. A value of
        // SQLite has 1 GB at most, which is 34 million points.
        SQLQueryExpression(
            """
            CASE WHEN ST_Length(\(self)) / \(meters) BETWEEN 1 AND 34000000 \
            THEN CastToXY(Line_Interpolate_Equidistant_Points(\(self), \(meters))) END
            """
        )
    }

    /// The part of the line between two fractions of its length, which go from 0 at the start to 1 at the end.
    /// `fraction(closestTo:)` gives the one of a point. If there is nothing between them, the part is `NULL`.
    public func portion<Start: QueryExpression, End: QueryExpression>(
        from start: Start = 0.0,
        to end: End = 1.0
    ) -> SQLQueryExpression<Spatial<QueryValue.Shape, QueryValue.Reference, Nullable>>
    where
        Start.QueryValue: _OptionalPromotable, Start.QueryValue._Optionalized == Double?,
        End.QueryValue: _OptionalPromotable, End.QueryValue._Optionalized == Double?
    {
        // The function crashes with a line of one point, which has no length.
        SQLQueryExpression(
            "CASE WHEN ST_Length(\(self)) < 1e999 THEN Line_Substring(\(self), \(start), \(end)) END"
        )
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Reference: MetricReference, QueryValue.Shape: Lineal {
    public func fraction<Other: QueryExpression>(
        closestTo point: Other
    ) -> SQLQueryExpression<Double?>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Shape == Point, Other.QueryValue.Reference == QueryValue.Reference {
        SQLQueryExpression(measured("Line_Locate_Point(\(self), \(point))", "\(self)", "\(point)"))
    }

    /// The length from the start of the line to the closest place to a point. It sorts what is near a route in the order in
    /// which somebody passes by.
    public func length<Other: QueryExpression>(
        upTo point: Other
    ) -> SQLQueryExpression<Double?>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Shape == Point, Other.QueryValue.Reference == QueryValue.Reference {
        SQLQueryExpression("(ST_Length(\(self)) * \(fraction(closestTo: point)))")
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Shape: Areal {
    public func pointOnSurface() -> SQLQueryExpression<Spatial<Point, QueryValue.Reference, Nullable>> {
        SQLQueryExpression(withoutElevation("ST_PointOnSurface(\(self))"))
    }
}
