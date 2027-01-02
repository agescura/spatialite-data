import StructuredQueriesCore

// The relations return -1 if a geometry is missing, and SQL takes -1 as true. That is why they are compared with 1.
extension QueryExpression where QueryValue: SpatialValue {
    /// If the two geometries have something in common, even if they only touch.
    public func intersects<Other: QueryExpression>(
        _ other: Other
    ) -> SQLQueryExpression<Bool>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Reference == QueryValue.Reference {
        SQLQueryExpression("ST_Intersects(\(self), \(other)) = 1")
    }

    /// If the geometry is inside another one. What is only on the edge of an area is not inside: `isCovered(by:)` also
    /// takes it.
    public func isWithin<Other: QueryExpression>(
        _ other: Other
    ) -> SQLQueryExpression<Bool>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Reference == QueryValue.Reference {
        SQLQueryExpression("ST_Within(\(self), \(other)) = 1")
    }

    /// If the two geometries only touch, as two districts with a border in common.
    public func touches<Other: QueryExpression>(
        _ other: Other
    ) -> SQLQueryExpression<Bool>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Reference == QueryValue.Reference {
        SQLQueryExpression("ST_Touches(\(self), \(other)) = 1")
    }

    /// If a line goes through another one, or is partly inside an area and partly outside. Two areas never cross: they
    /// overlap.
    public func crosses<Other: QueryExpression>(
        _ other: Other
    ) -> SQLQueryExpression<Bool>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Reference == QueryValue.Reference {
        SQLQueryExpression("ST_Crosses(\(self), \(other)) = 1")
    }

    /// If two areas have a part in common, and each one also has a part of its own. It also compares two lines, or two
    /// groups of points, but not a line with an area: they cross.
    public func overlaps<Other: QueryExpression>(
        _ other: Other
    ) -> SQLQueryExpression<Bool>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Reference == QueryValue.Reference {
        SQLQueryExpression("ST_Overlaps(\(self), \(other)) = 1")
    }

    /// If the two geometries are the same place, even if their points start somewhere else or go the other way.
    public func isEqual<Other: QueryExpression>(
        to other: Other
    ) -> SQLQueryExpression<Bool>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Reference == QueryValue.Reference {
        SQLQueryExpression("ST_Equals(\(self), \(other)) = 1")
    }

    /// If the two geometries have nothing in common. If one of them is missing, they are neither disjoint nor intersect.
    public func isDisjoint<Other: QueryExpression>(
        from other: Other
    ) -> SQLQueryExpression<Bool>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Reference == QueryValue.Reference {
        SQLQueryExpression("ST_Disjoint(\(self), \(other)) = 1")
    }

    /// If no part of the geometry is outside of an area. It can be on the edge.
    public func isCovered<Other: QueryExpression>(
        by other: Other
    ) -> SQLQueryExpression<Bool>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Shape: Areal, Other.QueryValue.Reference == QueryValue.Reference {
        guard !QueryValue.Shape.isPoint else { return intersects(other) }
        return SQLQueryExpression(calculatingOnce("\(self)", "\(other)") { covered("ST_CoveredBy", $0, $1) })
    }
}

// Some functions crash if GEOS cannot build one of the geometries, for example an area with a ring of one point.
// ST_Intersects finds those before it asks GEOS, and then it does not answer 0 or 1. An area covers a point if they
// intersect, so for a point ST_Intersects is already the answer.
private func covered(_ relation: QueryFragment, _ geometry: QueryFragment, _ other: QueryFragment) -> QueryFragment {
    "CASE ST_Intersects(\(geometry), \(other)) WHEN 1 THEN \(relation)(\(geometry), \(other)) = 1 ELSE 0 END"
}

// With IN (0, 1), SQLite would calculate the geometries in every row, even if they are always the same.
private func measured(_ measure: QueryFragment, _ geometry: QueryFragment, _ other: QueryFragment) -> QueryFragment {
    "CASE WHEN ST_Intersects(\(geometry), \(other)) BETWEEN 0 AND 1 THEN \(measure)(\(geometry), \(other)) END"
}

extension QueryExpression where QueryValue: SpatialValue {
    // If the geometry has elevation, so do the points and the areas that come out of it.
    fileprivate func withoutElevation(_ result: QueryFragment) -> QueryFragment {
        QueryValue.Shape.canHaveElevation ? "CastToXY(\(result))" : result
    }

    // SpatiaLite gives a measure of 0 to every point of what GEOS makes. Where a line crosses itself, it would have two.
    fileprivate func withoutMeasures(_ result: QueryFragment) -> QueryFragment {
        QueryValue.Shape._withoutMeasures(result)
    }

    // Where the geometries cross, ST_ClosestPoint gives the end of a line, a point of the edge of an area, or NULL.
    fileprivate func closestPoint<Other: QueryExpression>(toAny other: Other) -> QueryFragment
    where Other.QueryValue: SpatialValue {
        calculatingOnce("\(self)", "\(other)") { geometry, other in
            let common: QueryFragment
            let closest: QueryFragment
            if Other.QueryValue.Shape.self == Point.self {
                common = other
                closest = "ifnull(ST_ClosestPoint(\(geometry), \(other)), \(other))"
            } else {
                common = "ST_PointOnSurface(ST_Intersection(\(geometry), \(other)))"
                closest = "ST_ClosestPoint(\(geometry), \(other))"
            }
            return withoutElevation(
                "CASE ST_Intersects(\(geometry), \(other)) WHEN 1 THEN \(common) WHEN 0 THEN \(closest) END"
            )
        }
    }

    // Too far from its zone, ST_Transform gives infinite coordinates, and with a line of them ST_Buffer crashes.
    fileprivate func buffered(by distance: Double) -> QueryFragment {
        func buffer(_ geometry: QueryFragment) -> QueryFragment {
            withoutElevation("ST_Buffer(\(geometry), \(distance))")
        }
        guard QueryValue.Shape.canHaveLines else { return buffer("\(self)") }
        return calculatingOnce("\(self)") { "CASE WHEN MbrMaxX(\($0)) < 1e999 THEN \(buffer($0)) END" }
    }
}

// The checks also return -1 if the geometry is missing.
extension QueryExpression where QueryValue: SpatialValue {
    /// If the geometry follows the rules of its shape. For example, the edges of an area cannot cross. With one that is
    /// not valid, some functions give `NULL` or a wrong area.
    public func isValid() -> SQLQueryExpression<Bool> {
        SQLQueryExpression("ST_IsValid(\(self)) = 1")
    }

    /// What is wrong and where, as `Self-intersection[2.17 41.387]`. It is `NULL` if the geometry is valid.
    public func invalidReason() -> SQLQueryExpression<String?> {
        // The reason of a valid geometry is "Valid Geometry".
        SQLQueryExpression(
            calculatingOnce("\(self)") { "CASE ST_IsValid(\($0)) WHEN 0 THEN ST_IsValidReason(\($0)) END" }
        )
    }

    /// If a line does not cross itself. It can end where it starts.
    public func isSimple() -> SQLQueryExpression<Bool> {
        SQLQueryExpression("ST_IsSimple(\(self)) = 1")
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Shape: Areal {
    /// The area, repaired. Where its edges cross, it is divided into several areas. It is `NULL` if nothing is left,
    /// for example if all its points are on one line.
    public func makeValid() -> SQLQueryExpression<Spatial<Surface, QueryValue.Reference, Nullable>> {
        // GEOSMakeValid can leave lines where an area has no width, and two areas with an edge in common, which are
        // not valid until they are one.
        let area = calculatingOnce("\(self)") { repaired("EnsureClosedRings(\($0))") }
        let areas: QueryFragment = "ST_CollectionExtract(\(area), \(raw: Polygon._wkbType))"
        return SQLQueryExpression(withoutElevation("ST_UnaryUnion(\(areas))"))
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Shape: Lineal {
    /// The line, repaired. It is `NULL` if all its points are the same place.
    public func makeValid() -> SQLQueryExpression<Spatial<QueryValue.Shape.PartsShape, QueryValue.Reference, Nullable>> {
        SQLQueryExpression(withoutMeasures(calculatingOnce("\(self)") { repaired($0) }))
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
    /// The point of the geometry that is closest to another point, in the units of the reference system. Where they are
    /// in meters, declare the system also with `MetricReference`.
    @_disfavoredOverload
    public func closestPoint<Other: QueryExpression>(
        to point: Other
    ) -> SQLQueryExpression<Spatial<Point, QueryValue.Reference, Nullable>>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Shape == Point, Other.QueryValue.Reference == QueryValue.Reference {
        SQLQueryExpression(closestPoint(toAny: point))
    }
}

extension QueryExpression where QueryValue: SpatialValue {
    /// The geometry, or another one if it is `NULL`.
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

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Reference: MetricReference, QueryValue.Shape == Point {
    /// The hexagon where the point is, in a grid of hexagons with this side. To make a heat map, group the rows by it.
    /// The grid is always the same, so the hexagons of two queries fit together.
    public func hexagon(side meters: Double) -> SQLQueryExpression<Spatial<Polygon, QueryValue.Reference, Nullable>> {
        // ST_HexagonalGrid does not take a point, and its grids for two areas can be half a hexagon apart. The centers
        // are the corners and the middles of rectangles, and a point is in the hexagon of the closest one.
        let width = 3 * meters
        let height = 3.0.squareRoot() * meters
        let corners = [(2, 0), (1, 1), (-1, 1), (-2, 0), (-1, -1), (1, -1), (2, 0)].map { x, y in
            Coordinate(latitude: y * height / 2, longitude: x * meters / 2)
        }
        let isMiddle: QueryFragment = """
            (("x" - "x1") * ("x" - "x1") + ("y" - "y1") * ("y" - "y1") \
            > ("x" - "x2") * ("x" - "x2") + ("y" - "y2") * ("y" - "y2"))
            """
        return cell(
            """
            SetSRID(ShiftCoords(\(Polygon._queryFragment(for: [corners], srid: 0)), \
            CASE \(isMiddle) WHEN 1 THEN "x2" ELSE "x1" END, CASE \(isMiddle) WHEN 1 THEN "y2" ELSE "y1" END), "srid")
            """,
            from: """
                (SELECT *, round("x" / \(width)) * \(width) AS "x1", round("y" / \(height)) * \(height) AS "y1", \
                (floor("x" / \(width)) + 0.5) * \(width) AS "x2", (floor("y" / \(height)) + 0.5) * \(height) AS "y2" FROM
                """
        )
    }

    /// The square where the point is, in a grid of squares with this side. The grid is always the same, so the squares
    /// of two queries fit together.
    public func square(side meters: Double) -> SQLQueryExpression<Spatial<Polygon, QueryValue.Reference, Nullable>> {
        cell(
            """
            BuildMbr("column" * \(meters), "row" * \(meters), ("column" + 1) * \(meters), ("row" + 1) * \(meters), "srid")
            """,
            from: #"(SELECT *, floor("x" / \#(meters)) AS "column", floor("y" / \#(meters)) AS "row" FROM"#
        )
    }

    // A point that cannot be projected has infinite coordinates, and is in no cell.
    private func cell(
        _ cell: QueryFragment, from source: QueryFragment
    ) -> SQLQueryExpression<Spatial<Polygon, QueryValue.Reference, Nullable>> {
        SQLQueryExpression(
            calculatingOnce("\(self)") { point in
                """
                (SELECT \(cell) FROM \(source) \
                (SELECT ST_X(\(point)) AS "x", ST_Y(\(point)) AS "y", ST_SRID(\(point)) AS "srid")) \
                WHERE abs("x") + abs("y") < 1e999)
                """
            }
        )
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Shape: Lineal {
    /// The lines of all the rows, or of all the ones in a group, in one geometry.
    public func collect() -> SQLQueryExpression<Spatial<QueryValue.Shape.PartsShape, QueryValue.Reference, Nullable>> {
        SQLQueryExpression("ST_Collect(\(self))")
    }
}

extension QueryExpression where QueryValue: SpatialValue {
    /// The smallest area without hollows that has the whole geometry inside, as a rubber band around it. After `collect()`,
    /// it goes around all the rows. It is `NULL` if all the points are on one line. `concaveHull(factor:)` is closer to the
    /// points.
    public func convexHull() -> SQLQueryExpression<Spatial<Surface, QueryValue.Reference, Nullable>> {
        // Around points on one line, ST_ConvexHull gives a line, and around only one, a point.
        SQLQueryExpression(
            withoutElevation("ST_CollectionExtract(ST_ConvexHull(\(self)), \(raw: Polygon._wkbType))")
        )
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Shape == MultiPoint {
    /// The area where the points are. The smaller the factor, the closer it is to them, and the points that are far
    /// from the others can have an area of their own.
    public func concaveHull(factor: Double = 3) -> SQLQueryExpression<Spatial<Surface, QueryValue.Reference, Nullable>> {
        SQLQueryExpression("ConcaveHull(\(self), \(factor))")
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Reference: MetricReference, QueryValue.Shape == MultiPoint {
    /// The Voronoi diagram of the points: a cell for each one, with what is closer to it than to the others. For example,
    /// it says which part of a city each fountain serves. After `collect()`, it has the points of all the rows.
    ///
    /// The cells end at the rectangle around the points, or farther with a margin. Each one of the `parts` of the geometry
    /// is a cell. Read them before you cut them, because `intersection(_:)` joins all of them into one area. It is `NULL` if
    /// there are not two points in different places.
    public func voronoiCells(margin meters: Double = 0) -> SQLQueryExpression<Spatial<Surface, QueryValue.Reference, Nullable>> {
        // VoronojDiagram crashes if all the points are in the same place, and takes the margin as a percentage of the
        // longest side.
        SQLQueryExpression(
            calculatingOnce("\(self)") { points in
                let side: QueryFragment = """
                    max(MbrMaxX(\(points)) - MbrMinX(\(points)), MbrMaxY(\(points)) - MbrMinY(\(points)))
                    """
                return """
                    CASE WHEN \(side) > 0 THEN VoronojDiagram(\(points), 0, \(Swift.max(meters, 0) * 100) / \(side)) END
                    """
            }
        )
    }

    /// The Delaunay triangulation of the points: triangles that join each one with the ones around it, as even as they can
    /// be. After `collect()`, it has the points of all the rows. Each one of the `parts` of the geometry is a triangle. It is
    /// `NULL` if all the points are on one line.
    public func delaunayTriangles() -> SQLQueryExpression<Spatial<Surface, QueryValue.Reference, Nullable>> {
        SQLQueryExpression("DelaunayTriangulation(\(self))")
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Shape: Areal {
    /// What two areas have in common. It is `NULL` if they are apart, or if they only touch.
    public func intersection<Other: QueryExpression>(
        _ other: Other
    ) -> SQLQueryExpression<Spatial<Surface, QueryValue.Reference, Nullable>>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Shape: Areal, Other.QueryValue.Reference == QueryValue.Reference {
        // Where two areas only touch, ST_Intersection gives lines and points.
        SQLQueryExpression(
            withoutElevation("ST_CollectionExtract(ST_Intersection(\(self), \(other)), \(raw: Polygon._wkbType))")
        )
    }

    /// The part of the area that another one does not cover. It is `NULL` if there is none.
    public func difference<Other: QueryExpression>(
        _ other: Other
    ) -> SQLQueryExpression<Spatial<Surface, QueryValue.Reference, Nullable>>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Shape: Areal, Other.QueryValue.Reference == QueryValue.Reference {
        SQLQueryExpression(withoutElevation("ST_Difference(\(self), \(other))"))
    }

    /// The two areas as one. What both of them have counts only once. It is `NULL` if one of them is missing.
    public func union<Other: QueryExpression>(
        _ other: Other
    ) -> SQLQueryExpression<Spatial<Surface, QueryValue.Reference, Nullable>>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Shape: Areal, Other.QueryValue.Reference == QueryValue.Reference {
        SQLQueryExpression(withoutElevation("ST_Union(\(self), \(other))"))
    }

    /// What only one of the two areas has, for example what changed between two versions of the same one. It is `NULL` if
    /// they are the same.
    public func symmetricDifference<Other: QueryExpression>(
        _ other: Other
    ) -> SQLQueryExpression<Spatial<Surface, QueryValue.Reference, Nullable>>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Shape: Areal, Other.QueryValue.Reference == QueryValue.Reference {
        SQLQueryExpression(withoutElevation("ST_SymDifference(\(self), \(other))"))
    }

    /// If another geometry is inside the area. What is only on the edge is not inside: `covers(_:)` also takes it.
    public func contains<Other: QueryExpression>(
        _ other: Other
    ) -> SQLQueryExpression<Bool>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Reference == QueryValue.Reference {
        SQLQueryExpression("ST_Contains(\(self), \(other)) = 1")
    }

    /// If no part of another geometry is outside of the area. It can be on the edge.
    public func covers<Other: QueryExpression>(
        _ other: Other
    ) -> SQLQueryExpression<Bool>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Reference == QueryValue.Reference {
        guard !Other.QueryValue.Shape.isPoint else { return intersects(other) }
        return SQLQueryExpression(calculatingOnce("\(self)", "\(other)") { covered("ST_Covers", $0, $1) })
    }

    /// The areas of all the rows, or of all the ones in a group, as one. What several of them have in common counts
    /// only once.
    public func union() -> SQLQueryExpression<Spatial<Surface, QueryValue.Reference, Nullable>> {
        SQLQueryExpression(withoutElevation("ST_Union(\(self))"))
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Shape == Polygon {
    /// The edge of the area as a line, without its holes.
    public func exteriorRing() -> SQLQueryExpression<Spatial<LineString, QueryValue.Reference, QueryValue.Nullability>> {
        SQLQueryExpression("ST_ExteriorRing(\(self))")
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Shape: Lineal {
    /// The part of the line that is inside an area. It is `NULL` if there is none.
    public func intersection<Other: QueryExpression>(
        _ other: Other
    ) -> SQLQueryExpression<Spatial<QueryValue.Shape.PartsShape, QueryValue.Reference, Nullable>>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Shape: Areal, Other.QueryValue.Reference == QueryValue.Reference {
        // Where a line only touches an area, ST_Intersection gives points.
        SQLQueryExpression(
            withoutMeasures("ST_CollectionExtract(ST_Intersection(\(self), \(other)), \(raw: LineString._wkbType))")
        )
    }

    /// The part of the line that is outside of an area. It is `NULL` if there is none.
    public func difference<Other: QueryExpression>(
        _ other: Other
    ) -> SQLQueryExpression<Spatial<QueryValue.Shape.PartsShape, QueryValue.Reference, Nullable>>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Shape: Areal, Other.QueryValue.Reference == QueryValue.Reference {
        SQLQueryExpression(withoutMeasures("ST_Difference(\(self), \(other))"))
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

    /// The lines of all the rows, or of all the ones in a group. What several of them have in common is there only
    /// once, and they are cut where they cross.
    public func union() -> SQLQueryExpression<Spatial<QueryValue.Shape.PartsShape, QueryValue.Reference, Nullable>> {
        SQLQueryExpression(withoutMeasures("ST_Union(\(self))"))
    }

    /// The lines, each one joined with the next where only those two meet, for example the streets of a route. Where three
    /// or more meet, they are not joined. A new line can go the other way.
    public func merged() -> SQLQueryExpression<Spatial<QueryValue.Shape.PartsShape, QueryValue.Reference, Nullable>> {
        SQLQueryExpression(withoutMeasures("ST_LineMerge(\(self))"))
    }

    /// All the points of the line.
    public func points() -> SQLQueryExpression<Spatial<MultiPoint, QueryValue.Reference, Nullable>> {
        SQLQueryExpression(withoutElevation("ST_DissolvePoints(\(self))"))
    }

    /// The line from its end to its start.
    public func reverse() -> SQLQueryExpression<Spatial<QueryValue.Shape, QueryValue.Reference, QueryValue.Nullability>> {
        SQLQueryExpression("ST_Reverse(\(self))")
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Shape: SingleLine {
    /// Where the line starts.
    public func startPoint() -> SQLQueryExpression<
        Spatial<QueryValue.Shape.PointShape, QueryValue.Reference, QueryValue.Nullability>
    > {
        SQLQueryExpression("ST_StartPoint(\(self))")
    }

    /// Where the line ends.
    public func endPoint() -> SQLQueryExpression<
        Spatial<QueryValue.Shape.PointShape, QueryValue.Reference, QueryValue.Nullability>
    > {
        SQLQueryExpression("ST_EndPoint(\(self))")
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Shape: SingleLine {
    /// One of the positions of the line, as it was recorded: the first one is 1, and the last one is `positionCount()`. A
    /// recursive query can go through all of them, for example to know the speed of each piece of a track. It is `NULL` if the
    /// line has no position with that number.
    public func position<Number: QueryExpression>(
        number: Number
    ) -> SQLQueryExpression<Spatial<QueryValue.Shape.PointShape, QueryValue.Reference, Nullable>>
    where Number.QueryValue: _OptionalPromotable, Number.QueryValue._Optionalized == Int? {
        SQLQueryExpression("ST_PointN(\(self), \(number))")
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Shape: Lineal {
    /// Where the first line starts.
    public func startPoint() -> SQLQueryExpression<
        Spatial<QueryValue.Shape.PointShape, QueryValue.Reference, Nullable>
    > {
        SQLQueryExpression("ST_StartPoint(ST_GeometryN(\(self), 1))")
    }

    /// Where the last line ends.
    public func endPoint() -> SQLQueryExpression<
        Spatial<QueryValue.Shape.PointShape, QueryValue.Reference, Nullable>
    > {
        SQLQueryExpression(
            calculatingOnce("\(self)") { "ST_EndPoint(ST_GeometryN(\($0), ST_NumGeometries(\($0))))" }
        )
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Shape: SingleLine, QueryValue.Shape.PointShape: Elevated {
    /// How many meters the line goes up. What it goes down does not count.
    public func ascent() -> SQLQueryExpression<QueryValue.Nullability.Number> {
        SQLQueryExpression("UphillHeight(\(self))")
    }

    /// How many meters the line goes down. What it goes up does not count.
    public func descent() -> SQLQueryExpression<QueryValue.Nullability.Number> {
        SQLQueryExpression("DownhillHeight(\(self))")
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Shape: Lineal, QueryValue.Shape.PointShape: Elevated {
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
        calculatingOnce("\(self)") { line in
            """
            (WITH RECURSIVE "parts"("part") AS (\
            SELECT 1 UNION ALL SELECT "part" + 1 FROM "parts" WHERE "part" < ST_NumGeometries(\(line))) \
            SELECT sum(\(height)(ST_GeometryN(\(line), "part"))) FROM "parts")
            """
        }
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Shape: Elevated {
    /// The elevation of the lowest position, in meters.
    public func minElevation() -> SQLQueryExpression<QueryValue.Nullability.Number> {
        SQLQueryExpression("ST_MinZ(\(self))")
    }

    /// The elevation of the highest position, in meters.
    public func maxElevation() -> SQLQueryExpression<QueryValue.Nullability.Number> {
        SQLQueryExpression("ST_MaxZ(\(self))")
    }
}

extension Geometry where Shape == Point {
    /// A point from two numbers, for example from the columns of a table without geometries.
    public static func make(
        latitude: some QueryExpression<Double>,
        longitude: some QueryExpression<Double>
    ) -> SQLQueryExpression<Geometry<Point>> {
        SQLQueryExpression("MakePoint(\(longitude), \(latitude), \(raw: SRID.wgs84.rawValue))")
    }
}

extension Geometry where Shape == MultiLineString {
    /// The lines of a GeoJSON text, without their elevation. The text is a geometry, a `Feature` or a `FeatureCollection`. It
    /// is `NULL` if there are no lines, or if the text is not right.
    public static func fromGeoJSON(_ text: String) -> SQLQueryExpression<Geometry<MultiLineString>?> {
        var geometry = geometry(fromGeoJSON: text)
        if GeoJSONText.canHaveFeatures(text) {
            // The other features can have points and areas.
            geometry = "ST_CollectionExtract(\(geometry), \(raw: LineString._wkbType))"
        }
        return SQLQueryExpression("CastToMultiLineString(CastToXY(\(geometry)))")
    }
}

extension Geometry where Shape == GeometryCollection {
    /// All the points, lines and areas of a GeoJSON text, which is a geometry, a `Feature` or a `FeatureCollection`. It is
    /// `NULL` if there are none, or if the text or one of its features is not right.
    ///
    /// It does not have the `properties` of the features. If only some of the features have elevation, the result has none.
    public static func fromGeoJSON(_ text: String) -> SQLQueryExpression<Geometry<GeometryCollection>?> {
        SQLQueryExpression("CastToGeometryCollection(\(geometry(fromGeoJSON: text)))")
    }
}

// GeomFromGeoJSON only reads a geometry.
private func geometry(fromGeoJSON text: String) -> QueryFragment {
    guard GeoJSONText.canHaveFeatures(text) else {
        return "SetSRID(GeomFromGeoJSON(\(bind: text)), \(raw: SRID.wgs84.rawValue))"
    }
    // A feature can have no geometry, which is a null. ST_Collect gives an elevation of 0 to what has none, if the first
    // geometry has one.
    return """
        (SELECT CASE WHEN count("text") = count("shape") THEN SetSRID(\
        CASE count(DISTINCT CoordDimension("shape")) WHEN 1 THEN ST_Collect("shape") ELSE ST_Collect(CastToXY("shape")) END, \
        \(raw: SRID.wgs84.rawValue)) END \
        FROM (SELECT "text", GeomFromGeoJSON("text") AS "shape" \
        FROM (SELECT json_extract("value", '$.geometry') AS "text" \
        FROM (SELECT \(bind: text) AS "file"), json_each(CASE WHEN json_valid("file") THEN \
        CASE json_extract("file", '$.type') WHEN 'Feature' THEN json_array(json("file")) \
        WHEN 'FeatureCollection' THEN json_extract("file", '$.features') ELSE json_array(json_object('geometry', json("file"))) \
        END END))))
        """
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

    /// The geometry in degrees, for example to read it after it was cut in meters.
    public func transformToWGS84() -> SQLQueryExpression<Spatial<QueryValue.Shape, WGS84, QueryValue.Nullability>> {
        transform(to: WGS84.self)
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Reference == WGS84 {
    // A type cannot combine the nullability of two geometries, so every distance is declared twice. The shapes are not in the
    // declarations: with one for each case, the compiler can need too much time for a query with several distances.

    /// The meters between the closest places of the two geometries, on the WGS 84 ellipsoid. They are 0 if the geometries have
    /// something in common, for example a point inside an area.
    ///
    /// If none of them is a point, the distance can be too long when the two run side by side from north to south. Up to 60° of
    /// latitude, it is 0.3% if they do it for 10 km, and 3% for 100 km. To be more exact, project both with `transform(to:)`.
    public func distance<Other: QueryExpression>(
        to other: Other
    ) -> SQLQueryExpression<QueryValue.Nullability.Number>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Reference == WGS84, Other.QueryValue.Nullability == NotNull {
        SQLQueryExpression(anyGeodesicDistance(to: other))
    }

    /// The meters between the closest places of the two geometries, on the WGS 84 ellipsoid. They are 0 if the geometries have
    /// something in common, for example a point inside an area.
    ///
    /// If none of them is a point, the distance can be too long when the two run side by side from north to south. Up to 60° of
    /// latitude, it is 0.3% if they do it for 10 km, and 3% for 100 km. To be more exact, project both with `transform(to:)`.
    @_disfavoredOverload
    public func distance<Other: QueryExpression>(
        to other: Other
    ) -> SQLQueryExpression<Double?>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Reference == WGS84 {
        SQLQueryExpression(anyGeodesicDistance(to: other))
    }

    private func anyGeodesicDistance<Other: QueryExpression>(to other: Other) -> QueryFragment
    where Other.QueryValue: SpatialValue, Other.QueryValue.Reference == WGS84 {
        switch (QueryValue.Shape.self == Point.self, Other.QueryValue.Shape.self == Point.self) {
        case (true, true): "ST_Distance(\(self), \(other), 1)"
        case (false, true): geodesicDistance(to: "\(other)")
        case (true, false): other.geodesicDistance(to: "\(self)")
        case (false, false): geodesicDistance(toAny: "\(other)")
        }
    }

    /// The point of the geometry that is closest to another point. If the other point is on a line or inside an area,
    /// it is the same place.
    public func closestPoint<Other: QueryExpression>(
        to point: Other
    ) -> SQLQueryExpression<Spatial<Point, WGS84, Nullable>>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Shape == Point, Other.QueryValue.Reference == WGS84 {
        SQLQueryExpression(
            calculatingOnce("\(self)", "\(point)") { geometry, point in
                func distance(to point: QueryFragment) -> QueryFragment {
                    "ST_Distance(\(geodesicClosestPoint(of: geometry, to: point)), \(point), 1)"
                }
                let acrossTheMeridian = acrossTheMeridian(point)
                return """
                    CASE CASE WHEN \(isOnlyAtOneSide(geometry, of: point)) THEN 0 \
                    ELSE \(distance(to: acrossTheMeridian)) < \(distance(to: point)) END \
                    WHEN 1 THEN \(geodesicClosestPoint(of: geometry, to: acrossTheMeridian)) \
                    ELSE \(geodesicClosestPoint(of: geometry, to: point)) END
                    """
            }
        )
    }

    private func geodesicDistance(to point: QueryFragment) -> QueryFragment {
        calculatingOnce("\(self)", point) { geometry, point in
            func distance(to point: QueryFragment) -> QueryFragment {
                "ST_Distance(\(geodesicClosestPoint(of: geometry, to: point)), \(point), 1)"
            }
            return """
                min(\(distance(to: point)), CASE WHEN \(isOnlyAtOneSide(geometry, of: point)) THEN 1e999 \
                ELSE \(distance(to: acrossTheMeridian(point))) END)
                """
        }
    }

    // In degrees, what is more than half the world away from the point is closer across the 180° meridian. There, the point
    // is one turn further, and SpatiaLite measures the same meters.
    private func isOnlyAtOneSide(_ geometry: QueryFragment, of point: QueryFragment) -> QueryFragment {
        "ST_X(\(point)) BETWEEN MbrMaxX(\(geometry)) - 180 AND MbrMinX(\(geometry)) + 180"
    }

    private func acrossTheMeridian(_ point: QueryFragment) -> QueryFragment {
        "ShiftCoords(\(point), CASE WHEN ST_X(\(point)) < 0 THEN 360 ELSE -360 END, 0)"
    }

    // SpatiaLite looks for the closest point in degrees, but a degree of longitude is shorter than a degree of latitude.
    // The scale is how much shorter, on the WGS 84 ellipsoid.
    private func scaleOfLongitudes(at latitude: QueryFragment) -> QueryFragment {
        let cosine: QueryFragment = "cos(radians(\(latitude)))"
        return "(\(cosine) * (1 + 0.00673949674 * pow(\(cosine), 2)))"
    }

    private func geodesicClosestPoint(of geometry: QueryFragment, to point: QueryFragment) -> QueryFragment {
        let scale = scaleOfLongitudes(at: "ST_Y(\(point))")
        let scaledGeometry: QueryFragment = "ScaleCoords(\(geometry), \(scale), 1)"
        let scaledPoint: QueryFragment = "ScaleCoords(\(point), \(scale), 1)"
        var closest: QueryFragment = "ST_ClosestPoint(\(scaledGeometry), \(scaledPoint))"
        if QueryValue.Shape.self is any SingleLine.Type {
            // ST_ClosestPoint makes a geometry for each point of the line, which is slow. It is only for a line without a
            // length, which has no fractions, or with the infinite coordinates of what cannot be projected.
            closest = """
                ifnull(ST_Line_Interpolate_Point(\(scaledGeometry), CASE WHEN ST_Length(\(geometry)) < 1e999 \
                THEN Line_Locate_Point(\(scaledGeometry), \(scaledPoint)) END), \(closest))
                """
        }
        return withoutElevation(
            """
            CASE ST_Intersects(\(geometry), \(point)) WHEN 1 THEN \(point) \
            WHEN 0 THEN ifnull(ScaleCoords(\(closest), 1 / \(scale), 1), \(point)) END
            """
        )
    }

    private func geodesicDistance(toAny other: QueryFragment) -> QueryFragment {
        calculatingOnce("\(self)", other) { geometry, other in
            func distance(to other: QueryFragment) -> QueryFragment {
                // The latitude in the middle of what is between the two, or of what both have.
                let latitude: QueryFragment = """
                    ((max(MbrMinY(\(geometry)), MbrMinY(\(other))) + min(MbrMaxY(\(geometry)), MbrMaxY(\(other)))) / 2)
                    """
                let scale = scaleOfLongitudes(at: latitude)
                // ST_ShortestLine gives a line between two other places if the geometries cross.
                return """
                    CASE ST_Intersects(\(geometry), \(other)) WHEN 1 THEN 0.0 WHEN 0 THEN ST_Length(ScaleCoords(\
                    ST_ShortestLine(ScaleCoords(\(geometry), \(scale), 1), ScaleCoords(\(other), \(scale), 1)), \
                    1 / \(scale), 1), 1) END
                    """
            }
            return """
                min(\(distance(to: other)), CASE WHEN MbrMaxX(\(geometry)) - MbrMinX(\(other)) <= 180 \
                AND MbrMaxX(\(other)) - MbrMinX(\(geometry)) <= 180 THEN 1e999 \
                ELSE min(\(distance(to: "ShiftCoords(\(other), 360, 0)")), \(distance(to: "ShiftCoords(\(other), -360, 0)"))) END)
                """
        }
    }

    @available(*, unavailable, message: "The other one has to be a point. Project both with 'transform(to:)' first.")
    public func closestPoint<Other: QueryExpression>(
        to other: Other
    ) -> SQLQueryExpression<Spatial<Point, WGS84, Nullable>>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Reference == WGS84 {
        fatalError()
    }

    /// The geometry in GeoJSON. The precision is the number of decimals: with 6, it is some 10 centimeters.
    public func geoJSON(precision: Int = 6) -> SQLQueryExpression<QueryValue.Nullability.Text> {
        SQLQueryExpression("AsGeoJSON(\(self), \(precision))")
    }

    /// The geometry as a text that is easy to read, as `POINT(2.17 41.387)`. It has 6 decimals.
    public func wkt() -> SQLQueryExpression<QueryValue.Nullability.Text> {
        SQLQueryExpression("AsText(\(self))")
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Nullability == NotNull {
    /// How many bytes the geometry takes in the database.
    public func byteCount() -> SQLQueryExpression<Int> {
        SQLQueryExpression("length(\(self))")
    }

    /// How many positions the geometry has, for example to know how many of them `simplify(tolerance:)` leaves out. The first
    /// one of each ring of an area is also the last one, and counts twice.
    public func positionCount() -> SQLQueryExpression<Int> {
        SQLQueryExpression("ST_NPoints(\(self))")
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Nullability == Nullable {
    /// How many bytes the geometry takes in the database. It is `NULL` if there is no geometry.
    public func byteCount() -> SQLQueryExpression<Int?> {
        SQLQueryExpression("length(\(self))")
    }

    /// How many positions the geometry has, for example to know how many of them `simplify(tolerance:)` leaves out. The first
    /// one of each ring of an area is also the last one, and counts twice. It is `NULL` if there is no geometry.
    public func positionCount() -> SQLQueryExpression<Int?> {
        SQLQueryExpression("ST_NPoints(\(self))")
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Reference: StoredReference, QueryValue.Nullability == NotNull {
    /// The result of a function as a geometry that the app can read.
    public func asGeometry() -> SQLQueryExpression<SpatialGeometry<QueryValue.Shape, QueryValue.Reference>> {
        SQLQueryExpression(queryFragment)
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Reference: StoredReference, QueryValue.Nullability == Nullable {
    /// The result of a function as a geometry that the app can read. It is `nil` if the result is `NULL`.
    public func asGeometry() -> SQLQueryExpression<SpatialGeometry<QueryValue.Shape, QueryValue.Reference>?> {
        SQLQueryExpression(queryFragment)
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Reference == WGS84, QueryValue.Shape: Lineal {
    /// The length in meters, on the WGS 84 ellipsoid. If there are several lines, what is between them does not count.
    public func length() -> SQLQueryExpression<QueryValue.Nullability.Number> {
        SQLQueryExpression("ST_Length(\(self), 1)")
    }

    /// The meters of the line that are inside an area or on its edge. They are `NULL` if there are none. Where the line goes
    /// several times through the same place, for example there and back, each time counts, as in `length()`.
    public func length<Area: QueryExpression>(
        within area: Area
    ) -> SQLQueryExpression<Double?>
    where Area.QueryValue: SpatialValue, Area.QueryValue.Shape: Areal, Area.QueryValue.Reference == WGS84 {
        // A line on the edge is not within the area, and then the intersection is the whole line.
        SQLQueryExpression(
            calculatingOnce("\(self)", "\(area)") { line, area in
                """
                CASE WHEN ST_Within(\(line), \(area)) = 1 THEN ST_Length(\(line), 1) \
                \(lengthOfARepeatedLine(line, within: area)) \
                ELSE ST_Length(ST_Intersection(\(line), \(area)), 1) END
                """
            }
        )
    }

    /// The line with fewer points: without the ones that are closer than this to the new line. A degree to the east is
    /// shorter than one to the north, so project the line to use meters.
    public func simplify(degrees: Double) -> SQLQueryExpression<Spatial<QueryValue.Shape.PartsShape, WGS84, Nullable>> {
        SQLQueryExpression(withoutMeasures("ST_SimplifyPreserveTopology(\(self), \(degrees))"))
    }
}

// ST_Intersection has only once what a line repeats. Such a line is cut in halves until no piece repeats itself, and then
// each piece is measured. It is cut at one of its points, because a new point on a line that follows the edge of the area
// could be out of the area by the last digit. If half of its points are the same place, it is cut in the middle.
//
// ST_Intersects comes first because it is fast for a line that is far from the area. A geometry that depends on the number
// of rows cannot go in the subquery, and what it repeats counts once.
private func lengthOfARepeatedLine(_ line: QueryFragment, within area: QueryFragment) -> QueryFragment {
    guard !line.needsTheRowsOfTheQuery, !area.needsTheRowsOfTheQuery else { return "" }
    let cut: QueryFragment = """
        ifnull(nullif(nullif(\
        ST_M(ST_PointN(ST_AddMeasure("piece", 0, 1), ST_NumPoints("piece") / 2 + 1)), 0), 1), 0.5)
        """
    return """
        WHEN ST_Intersects(\(line), \(area)) = 1 AND \(repeatsItself(line)) THEN \
        (WITH RECURSIVE "parts"("part", "n") AS (\
        SELECT ST_GeometryN(\(line), 1), 1 \
        UNION ALL SELECT ST_GeometryN(\(line), "n" + 1), "n" + 1 FROM "parts" WHERE "n" < ST_NumGeometries(\(line))), \
        "pieces"("piece", "cuts") AS (\
        SELECT "part", 0 FROM "parts" \
        UNION ALL SELECT CASE "half" WHEN 1 THEN ST_Line_Substring("piece", 0, \(cut)) \
        ELSE ST_Line_Substring("piece", \(cut), 1) END, "cuts" + 1 \
        FROM "pieces" CROSS JOIN (SELECT 1 AS "half" UNION ALL SELECT 2) \
        WHERE "cuts" < 40 AND \(repeatsItself("\"piece\""))) \
        SELECT sum(ST_Length(ST_Intersection("piece", \(area)), 1)) FROM "pieces" \
        WHERE "cuts" = 40 OR NOT \(repeatsItself("\"piece\"")))
        """
}

// Without what it repeats, the line is shorter. The last digits change where it crosses itself, and that is no repetition.
private func repeatsItself(_ line: QueryFragment) -> QueryFragment {
    "ST_Length(ST_UnaryUnion(\(line))) < ST_Length(\(line)) * (1 - 1e-9)"
}

extension QueryExpression where QueryValue: SpatialValue {
    /// The geometry in half the space, if it has many points. All of them are there, and they move less than a
    /// millimeter. SpatiaLite and the app read it as any other.
    public func compressed() -> SQLQueryExpression<QueryValue> {
        SQLQueryExpression("CompressGeometry(\(self))")
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Reference == WGS84 {
    /// The area up to a distance around the geometry. A degree to the east is shorter than one to the north, so project
    /// the geometry to use meters.
    public func buffer(degrees: Double) -> SQLQueryExpression<Spatial<Surface, WGS84, Nullable>> {
        SQLQueryExpression(buffered(by: degrees))
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Reference == WGS84, QueryValue.Shape: Areal {
    /// The area in square meters, without the holes, on the WGS 84 ellipsoid. It does not need a projection, and it is more
    /// exact than in a UTM zone, where it can be 0.3% wrong.
    public func area() -> SQLQueryExpression<Double?> {
        // A projection that keeps the areas in the whole world. Its text, unlike its EPSG code, also works in a database that
        // only has the systems of WGS 84. The result is in meters, although it says 4326.
        SQLQueryExpression(
            """
            ST_Area(ST_Transform(\(self), \(raw: SRID.wgs84.rawValue), NULL, 'EPSG:4326', \
            '+proj=cea +ellps=WGS84 +units=m'))
            """
        )
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Reference == WGS84, QueryValue.Shape: Areal {
    /// The area with fewer points: without the ones that are closer than this to the new edge. A degree to the east is
    /// shorter than one to the north, so project the area to use meters.
    public func simplify(degrees: Double) -> SQLQueryExpression<Spatial<Surface, WGS84, Nullable>> {
        SQLQueryExpression(withoutElevation("ST_SimplifyPreserveTopology(\(self), \(degrees))"))
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Reference: MetricReference {
    /// The area up to a distance around the geometry. A negative distance makes an area smaller.
    public func buffer(meters: Double) -> SQLQueryExpression<Spatial<Surface, QueryValue.Reference, Nullable>> {
        SQLQueryExpression(buffered(by: meters))
    }

    /// The meters between the closest places of the two geometries. They are 0 if the geometries have something in
    /// common.
    public func distance<Other: QueryExpression>(
        to other: Other
    ) -> SQLQueryExpression<QueryValue.Nullability.Number>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Reference == QueryValue.Reference, Other.QueryValue.Nullability == NotNull {
        SQLQueryExpression("ST_Distance(\(self), \(other))")
    }

    /// The meters between the closest places of the two geometries. They are 0 if the geometries have something in
    /// common.
    @_disfavoredOverload
    public func distance<Other: QueryExpression>(
        to other: Other
    ) -> SQLQueryExpression<Double?>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Reference == QueryValue.Reference {
        SQLQueryExpression("ST_Distance(\(self), \(other))")
    }

    /// The point of the geometry that is closest to another geometry. Where they cross, it is one that both have.
    public func closestPoint<Other: QueryExpression>(
        to other: Other
    ) -> SQLQueryExpression<Spatial<Point, QueryValue.Reference, Nullable>>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Reference == QueryValue.Reference {
        SQLQueryExpression(closestPoint(toAny: other))
    }

    /// How different two geometries are, in meters: how far from one of them the other goes. For example, it says how
    /// much a line changed when it was simplified.
    public func hausdorffDistance<Other: QueryExpression>(
        to other: Other
    ) -> SQLQueryExpression<Double?>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Reference == QueryValue.Reference {
        SQLQueryExpression(calculatingOnce("\(self)", "\(other)") { measured("ST_HausdorffDistance", $0, $1) })
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Reference: MetricReference, QueryValue.Shape: Lineal {
    /// The length in meters. If there are several lines, what is between them does not count.
    public func length() -> SQLQueryExpression<Double?> {
        SQLQueryExpression("ST_Length(\(self))")
    }

    /// The line with fewer points: without the ones that are closer than this to the new line.
    public func simplify(tolerance meters: Double) -> SQLQueryExpression<Spatial<QueryValue.Shape.PartsShape, QueryValue.Reference, Nullable>> {
        SQLQueryExpression(withoutMeasures("ST_SimplifyPreserveTopology(\(self), \(meters))"))
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Reference: MetricReference, QueryValue.Shape: Areal {
    /// The area in square meters, without the holes.
    public func area() -> SQLQueryExpression<Double?> {
        SQLQueryExpression("ST_Area(\(self))")
    }

    /// The area with fewer points: without the ones that are closer than this to the new edge.
    public func simplify(tolerance meters: Double) -> SQLQueryExpression<Spatial<Surface, QueryValue.Reference, Nullable>> {
        SQLQueryExpression(withoutElevation("ST_SimplifyPreserveTopology(\(self), \(meters))"))
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Reference: MetricReference, QueryValue.Shape: SingleLine {
    /// The points along the line that are at the same distance from each other. The start and the end are not among
    /// them, so there are none, and it is `NULL`, if the line is shorter than the distance.
    public func points(every meters: Double) -> SQLQueryExpression<Spatial<MultiPoint, QueryValue.Reference, Nullable>> {
        // The function never ends with a line that cannot be projected, and crashes with a line of one point. A value of
        // SQLite has 1 GB at most, which is 34 million points.
        SQLQueryExpression(
            calculatingOnce("\(self)") { line in
                """
                CASE WHEN ST_Length(\(line)) / \(meters) BETWEEN 1 AND 34000000 \
                THEN CastToXY(Line_Interpolate_Equidistant_Points(\(line), \(meters))) END
                """
            }
        )
    }

    /// The part of the line between two fractions of its length, which go from 0 at the start to 1 at the end.
    /// `fraction(closestTo:)` gives the one of a point. If there is nothing between them, the part is `NULL`.
    ///
    /// It keeps the elevation and the measures. If a line with measures has several points in the place of a cut, for example
    /// because somebody stopped there, all of them are in the part.
    public func portion<Start: QueryExpression, End: QueryExpression>(
        from start: Start = 0.0,
        to end: End = 1.0
    ) -> SQLQueryExpression<Spatial<QueryValue.Shape, QueryValue.Reference, Nullable>>
    where
        Start.QueryValue: _OptionalPromotable, Start.QueryValue._Optionalized == Double?,
        End.QueryValue: _OptionalPromotable, End.QueryValue._Optionalized == Double?
    {
        SQLQueryExpression("Line_Substring(\(lineWithLength), \(start), \(end))")
    }

    /// The point at a fraction of the length of the line: 0 is the start, 1 is the end, and 0.5 is half the way. It has the
    /// elevation and the measure of the line there. If somebody stopped at that point, the time is when they left, but with 0 it
    /// is always the one of the start.
    public func point<Fraction: QueryExpression>(
        at fraction: Fraction
    ) -> SQLQueryExpression<Spatial<QueryValue.Shape.PointShape, QueryValue.Reference, Nullable>>
    where Fraction.QueryValue: _OptionalPromotable, Fraction.QueryValue._Optionalized == Double? {
        SQLQueryExpression("ST_Line_Interpolate_Point(\(lineWithLength), \(fraction))")
    }

    /// The line at a distance from this one: to its left, or to its right if the distance is negative. For example, it
    /// draws the two directions of a street. It has no elevation. It is `NULL` if nothing is left, for example inside a
    /// curve that is smaller than the distance.
    public func offset(meters: Double) -> SQLQueryExpression<Spatial<Curves, QueryValue.Reference, Nullable>> {
        // ST_OffsetCurve gives an elevation of 0 to every point.
        SQLQueryExpression(withoutElevation("ST_OffsetCurve(\(lineWithLength), \(meters))"))
    }

    /// How different the ways of two lines are, in meters: how far from each other two people have to be, at least, if each
    /// one goes through a line without going back. For example, it says if somebody followed a route. Unlike
    /// `hausdorffDistance(to:)`, it also says that two lines are different if they go to the same places in another order.
    ///
    /// The result is too long by the precision at most. It is `NULL` if one of the lines has more than 1,023 points, with
    /// one more every time that the precision fits in its length. If so, use `simplify(tolerance:)` first, or a bigger
    /// number.
    public func frechetDistance<Other: QueryExpression>(
        to other: Other, precision meters: Double = 10
    ) -> SQLQueryExpression<Double?>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Shape: SingleLine, Other.QueryValue.Reference == QueryValue.Reference {
        // ST_FrechetDistance only looks at the points of the lines, so they need more of them. From 1,024, GEOS keeps the
        // distances in another way, which is extremely slow if the lines are not alike. The functions crash with a line of
        // one point, which has no length.
        func isShort(_ line: QueryFragment) -> QueryFragment {
            "ST_NumPoints(\(line)) + ST_Length(\(line)) / \(meters) < 1024"
        }
        return SQLQueryExpression(
            calculatingOnce("\(self)", "\(other)") { line, other in
                """
                CASE WHEN \(isShort(line)) AND \(isShort(other)) \
                THEN ST_FrechetDistance(GEOSDensify(\(line), \(meters)), GEOSDensify(\(other), \(meters))) END
                """
            }
        )
    }

    // These functions crash with a line of one point, which has no length.
    private var lineWithLength: QueryFragment {
        calculatingOnce("\(self)") { "CASE WHEN ST_Length(\($0)) < 1e999 THEN \($0) END" }
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Reference: MetricReference, QueryValue.Shape: Lineal {
    /// How far along the line the closest place to a point is: 0 is the start, and 1 is the end.
    public func fraction<Other: QueryExpression>(
        closestTo point: Other
    ) -> SQLQueryExpression<Double?>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Shape == Point, Other.QueryValue.Reference == QueryValue.Reference {
        SQLQueryExpression(calculatingOnce("\(self)", "\(point)") { measured("Line_Locate_Point", $0, $1) })
    }

    /// The length from the start of the line to the closest place to a point. It sorts what is near a route in the order in
    /// which somebody passes by.
    public func length<Other: QueryExpression>(
        upTo point: Other
    ) -> SQLQueryExpression<Double?>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Shape == Point, Other.QueryValue.Reference == QueryValue.Reference {
        SQLQueryExpression(
            calculatingOnce("\(self)", "\(point)") { line, point in
                "(ST_Length(\(line)) * \(measured("Line_Locate_Point", line, point)))"
            }
        )
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Shape: Areal {
    /// A point that is always inside the area, for example to write its name there on a map.
    public func pointOnSurface() -> SQLQueryExpression<Spatial<Point, QueryValue.Reference, Nullable>> {
        SQLQueryExpression(withoutElevation("ST_PointOnSurface(\(self))"))
    }
}
