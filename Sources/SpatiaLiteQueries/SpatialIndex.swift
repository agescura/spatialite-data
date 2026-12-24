import Foundation
import StructuredQueriesCore

/// A rectangle in degrees, to search in a column in WGS 84.
public typealias SearchFrame = SpatialSearchFrame<WGS84>

/// A rectangle to search in the spatial index of a column. It is in the reference system of the column.
public struct SpatialSearchFrame<Reference: SpatialReference>: Sendable {
    let rectangles: [QueryFragment]

    /// The rectangle around a geometry.
    public static func bounds<Frame: QueryExpression>(
        of geometry: Frame
    ) -> Self where Frame.QueryValue: SpatialValue, Frame.QueryValue.Reference == Reference {
        Self(rectangles: [geometry.queryFragment])
    }
}

// The index has the longitudes from -180 to 180, so a frame that crosses the 180° meridian is two rectangles.
extension SpatialSearchFrame where Reference == WGS84 {
    /// The rectangle around a circle.
    public static func circle(center: Coordinate, meters: Double) -> Self {
        let degrees = degreesCovering(meters: meters, around: center)
        let west = center.longitude - degrees
        let east = center.longitude + degrees
        // Beyond both sides there are all the longitudes, as around the poles.
        guard (west < -180) != (east > 180) else {
            return Self(
                rectangles: [
                    "BuildCircleMbr(\(center.longitude), \(center.latitude), \(degrees), \(raw: SRID.wgs84.rawValue))"
                ]
            )
        }
        return .box(
            southWest: Coordinate(latitude: center.latitude - degrees, longitude: west),
            northEast: Coordinate(latitude: center.latitude + degrees, longitude: east)
        )
    }

    /// The rectangle between two corners. It crosses the 180° meridian if the west is greater than the east, or if one of
    /// them is beyond 180°, as in the region of a map.
    public static func box(southWest: Coordinate, northEast: Coordinate) -> Self {
        func rectangle(west: Double, east: Double) -> QueryFragment {
            "BuildMbr(\(west), \(southWest.latitude), \(east), \(northEast.latitude), \(raw: SRID.wgs84.rawValue))"
        }
        let west = southWest.longitude
        let east = northEast.longitude
        guard west < -180 || east > 180 || west > east else {
            return Self(rectangles: [rectangle(west: west, east: east)])
        }
        if east - west >= 360 { return Self(rectangles: [rectangle(west: -180, east: 180)]) }
        guard wrapped(west) > wrapped(east) else {
            return Self(rectangles: [rectangle(west: wrapped(west), east: wrapped(east))])
        }
        return Self(
            rectangles: [rectangle(west: wrapped(west), east: 180), rectangle(west: -180, east: wrapped(east))]
        )
    }
}

private func wrapped(_ longitude: Double) -> Double {
    guard abs(longitude) > 180 else { return longitude }
    return longitude - 360 * ((longitude + 180) / 360).rounded(.down)
}

// The rowid is NULL if a left join finds no row, and then IN gives NULL. The second condition makes it false.
extension TableColumn where Value: SpatialValue {
    // The virtual table "SpatialIndex" of SpatiaLite leaves a statement open for each row of a join, so this reads the
    // R*Tree. SpatiaLite rounds the coordinates to 12 decimals to save them there, and the margin makes up for it.
    // The subquery has no FROM, so SQLite evaluates the frame only once.
    public func spatialIndexIntersects(_ frame: SpatialSearchFrame<Value.Reference>) -> SQLQueryExpression<Bool> {
        let frames = frame.rectangles.map { "SELECT \($0) AS \(quote: "frame")" as QueryFragment }
        return SQLQueryExpression(
            """
            (\(Root.self)."rowid" IN (\
            SELECT "pkid" FROM (\(frames.joined(separator: " UNION ALL "))) \
            CROSS JOIN \(quote: "idx_\(Root.tableName)_\(name)") \
            WHERE "xmin" <= MbrMaxX("frame") + 1e-12 AND "xmax" >= MbrMinX("frame") - 1e-12 \
            AND "ymin" <= MbrMaxY("frame") + 1e-12 AND "ymax" >= MbrMinY("frame") - 1e-12) \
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

    @available(
        *, deprecated,
        message: "It chooses the rows before the other filters of the query. Use 'nearest(_:to:within:by:)'."
    )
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

extension TableColumn where Value: SpatialValue, Value.Reference: StoredReference & MetricReference {
    /// If a part of the geometry is inside a circle. The radius is in the meters of the column.
    public func isWithin(meters: Double, of center: Coordinate) -> SQLQueryExpression<Bool> {
        let center = Geometry<Point>(center).transform(to: Value.Reference.self)
        return SQLQueryExpression(
            spatialIndexIntersects(.bounds(of: center.buffer(meters: meters)))
                && SQLQueryExpression<Bool>("ST_Distance(\(self), \(center)) <= \(meters)")
        )
    }
}

// Every function is declared twice because the points have a radius and a distance of their own, which are faster.
extension Table {
    /// The rows with the geometries closest to a coordinate, the closest first.
    public static func nearest<Value: SpatialValue>(
        _ limit: Int,
        to center: Coordinate,
        within meters: Double,
        by column: KeyPath<TableColumns, TableColumn<Self, Value>>
    ) -> SelectOf<Self> where Value.Reference == WGS84 {
        Self.where { $0[keyPath: column].isWithin(meters: meters, of: center) }
            .order { $0[keyPath: column].distance(to: Geometry<Point>(center)) }
            .limit(limit)
    }

    /// The rows with the points closest to a coordinate, the closest first.
    public static func nearest<Value: SpatialValue>(
        _ limit: Int,
        to center: Coordinate,
        within meters: Double,
        by column: KeyPath<TableColumns, TableColumn<Self, Value>>
    ) -> SelectOf<Self> where Value.Reference == WGS84, Value.Shape == Point {
        Self.where { $0[keyPath: column].isWithin(meters: meters, of: center) }
            .order { $0[keyPath: column].distance(to: Geometry<Point>(center)) }
            .limit(limit)
    }
}

extension Where {
    /// The rows that pass the filter with the geometries closest to a coordinate, the closest first.
    public func nearest<Value: SpatialValue>(
        _ limit: Int,
        to center: Coordinate,
        within meters: Double,
        by column: KeyPath<From.TableColumns, TableColumn<From, Value>>
    ) -> SelectOf<From> where Value.Reference == WGS84 {
        self
            .where { $0[keyPath: column].isWithin(meters: meters, of: center) }
            .order { $0[keyPath: column].distance(to: Geometry<Point>(center)) }
            .limit(limit)
    }

    /// The rows that pass the filter with the points closest to a coordinate, the closest first.
    public func nearest<Value: SpatialValue>(
        _ limit: Int,
        to center: Coordinate,
        within meters: Double,
        by column: KeyPath<From.TableColumns, TableColumn<From, Value>>
    ) -> SelectOf<From> where Value.Reference == WGS84, Value.Shape == Point {
        self
            .where { $0[keyPath: column].isWithin(meters: meters, of: center) }
            .order { $0[keyPath: column].distance(to: Geometry<Point>(center)) }
            .limit(limit)
    }
}

private func degreesCovering(meters: Double, around center: Coordinate) -> Double {
    // The smallest radius of curvature of WGS 84, so the frame is never smaller than the circle.
    let angle = meters / 6_335_439
    let latitude = abs(center.latitude) * .pi / 180
    guard latitude + angle < .pi / 2 else { return 360 }
    return asin(sin(angle) / cos(latitude)) * 180 / .pi
}
