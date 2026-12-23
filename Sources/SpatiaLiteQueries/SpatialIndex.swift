import Foundation
import StructuredQueriesCore

public struct SearchFrame: Sendable {
    let queryFragment: QueryFragment

    public static func circle(center: Coordinate, meters: Double) -> Self {
        let degrees = degreesCovering(meters: meters, around: center)
        return Self(queryFragment: "BuildCircleMbr(\(center.longitude), \(center.latitude), \(degrees), \(raw: SRID.wgs84.rawValue))")
    }

    public static func box(southWest: Coordinate, northEast: Coordinate) -> Self {
        Self(queryFragment: "BuildMbr(\(southWest.longitude), \(southWest.latitude), \(northEast.longitude), \(northEast.latitude), \(raw: SRID.wgs84.rawValue))")
    }

    public static func bounds<Frame: QueryExpression>(
        of geometry: Frame
    ) -> Self where Frame.QueryValue: SpatialValue, Frame.QueryValue.Reference == WGS84 {
        Self(queryFragment: geometry.queryFragment)
    }
}

// The rowid is NULL if a left join finds no row, and then IN gives NULL. The second condition makes it false.
extension TableColumn where Value: SpatialValue {
    public func spatialIndexIntersects(_ frame: SearchFrame) -> SQLQueryExpression<Bool> {
        SQLQueryExpression(
            """
            (\(Root.self)."rowid" IN (\
            SELECT "rowid" FROM "SpatialIndex" \
            WHERE "f_table_name" = \(bind: Root.tableName) \
            AND "f_geometry_column" = \(bind: name) \
            AND "search_frame" = \(frame.queryFragment)) \
            AND \(Root.self)."rowid" IS NOT NULL)
            """
        )
    }

    public func isInSpatialIndex() -> SQLQueryExpression<Bool> {
        SQLQueryExpression(
            """
            (\(Root.self)."rowid" IN (SELECT "pkid" FROM \(quote: "idx_\(Root.tableName)_\(name)")) \
            AND \(Root.self)."rowid" IS NOT NULL)
            """
        )
    }
}

extension TableColumn where Value: SpatialValue, Value.Reference == WGS84 {
    public func isWithin(meters: Double, of center: Coordinate) -> SQLQueryExpression<Bool> {
        let srid = SRID.utm(around: center)
        return SQLQueryExpression(
            spatialIndexIntersects(.circle(center: center, meters: meters))
                && transform(to: srid)
                    .intersects(Geometry<Point>(center).transform(to: srid).buffer(meters: meters))
        )
    }
}

extension TableColumn where Value: SpatialValue, Value.Reference == WGS84, Value.Shape == Point {
    public func isWithin(meters: Double, of center: Coordinate) -> SQLQueryExpression<Bool> {
        SQLQueryExpression(
            spatialIndexIntersects(.circle(center: center, meters: meters))
                && SQLQueryExpression<Bool>("PtDistWithin(\(self), \(Geometry<Point>(center)), \(meters), 1)")
        )
    }

    public func isNearest(_ limit: Int, to center: Coordinate, within meters: Double) -> SQLQueryExpression<Bool> {
        let degrees = degreesCovering(meters: meters, around: center)
        return SQLQueryExpression(
            SQLQueryExpression<Bool>(
                """
                (\(Root.self)."rowid" IN (\
                SELECT "fid" FROM "KNN2" \
                WHERE "f_table_name" = \(bind: Root.tableName) \
                AND "f_geometry_column" = \(bind: name) \
                AND "ref_geometry" = \(Geometry<Point>(center)) \
                AND "radius" = \(degrees) \
                AND "max_items" = \(limit)) \
                AND \(Root.self)."rowid" IS NOT NULL)
                """
            )
                && SQLQueryExpression<Bool>("PtDistWithin(\(self), \(Geometry<Point>(center)), \(meters), 1)")
        )
    }
}

private func degreesCovering(meters: Double, around center: Coordinate) -> Double {
    // The smallest radius of curvature of WGS 84, so the frame is never smaller than the circle.
    let angle = meters / 6_335_439
    let latitude = abs(center.latitude) * .pi / 180
    guard latitude + angle < .pi / 2 else { return 360 }
    return asin(sin(angle) / cos(latitude)) * 180 / .pi
}
