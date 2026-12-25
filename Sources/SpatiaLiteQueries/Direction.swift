import StructuredQueriesCore

/// One of the eight main directions, in the order of a clock: the north is the first one, and the northwest the last.
public enum CompassPoint: Int, CaseIterable, Sendable, QueryBindable {
    case north
    case northeast
    case east
    case southeast
    case south
    case southwest
    case west
    case northwest
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Reference == WGS84, QueryValue.Shape == Point {
    /// The direction to another point, in degrees from the north: the east is 90. It is `NULL` if both are the same place.
    public func bearing<Other: QueryExpression>(
        to point: Other
    ) -> SQLQueryExpression<Double?>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Shape == Point, Other.QueryValue.Reference == WGS84 {
        // SpatiaLite has ST_Azimuth only with RTTOPO, which is not in this library.
        SQLQueryExpression(
            calculatingOnce("\(self)", "\(point)") { start, end in
                """
                (SELECT degrees(atan2("x", "y")) + 360 * ("x" < 0) FROM (SELECT \
                sin("turn") * cos("end") AS "x", \
                cos("start") * sin("end") - sin("start") * cos("end") * cos("turn") AS "y" \
                FROM (SELECT radians(ST_Y(\(start))) AS "start", radians(ST_Y(\(end))) AS "end", \
                radians(ST_X(\(end)) - ST_X(\(start))) AS "turn")) WHERE "x" <> 0 OR "y" <> 0)
                """
            }
        )
    }

    /// The direction to another point, to group the rows in sections. It is `NULL` if both are the same place.
    public func compassPoint<Other: QueryExpression>(
        to point: Other
    ) -> SQLQueryExpression<CompassPoint?>
    where Other.QueryValue: SpatialValue, Other.QueryValue.Shape == Point, Other.QueryValue.Reference == WGS84 {
        SQLQueryExpression("(CAST(round(\(bearing(to: point)) / 45) AS INTEGER) % 8)")
    }
}
