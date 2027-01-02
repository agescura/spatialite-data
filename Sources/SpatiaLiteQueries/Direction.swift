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

    /// The one that is closest to a direction in degrees, for example the heading of a compass: 350 is the north, and so is
    /// -10. It is `nil` if the number is not finite.
    public init?(bearing: Double) {
        guard bearing.isFinite else { return nil }
        let turn = bearing.truncatingRemainder(dividingBy: 360)
        self.init(rawValue: Int(((turn < 0 ? turn + 360 : turn) / 45).rounded()) % 8)
    }

    /// Its degrees: the north is 0, and the east is 90.
    public var bearing: Double { Double(rawValue) * 45 }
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
