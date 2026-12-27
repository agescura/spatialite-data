import Foundation
import StructuredQueriesCore

/// A rectangle in degrees, to search in a column in WGS 84.
public typealias SearchFrame = SpatialSearchFrame<WGS84>

/// A rectangle to search in the spatial index of a column. It is in the reference system of the column.
public struct SpatialSearchFrame<Reference: SpatialReference>: Equatable, Sendable {
    let rectangles: [QueryFragment]
    // The values know if they cross the 180° meridian. For a column, the frame is also what is one turn to each side.
    var isInEveryTurn = false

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
        let degrees = degreesCovering(meters: meters, latitude: center.latitude)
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

extension SpatialSearchFrame where Reference == WGS84 {
    /// What is closer to a geometry than a distance, for example to a route.
    public static func around<Shape>(_ geometry: Geometry<Shape>, meters: Double) -> Self {
        let positions = Shape._positions(geometry.coordinates)
        let last = positions.count - 1
        // The database throws the error of an empty geometry.
        guard last >= 0 else { return .bounds(of: geometry) }
        // The rectangle of a long line has many rows that are far from it, so the line is divided in 16 parts. An area is
        // not, because the parts would leave out what is inside.
        let step = Shape.self is any Lineal.Type ? max((last + 15) / 16, 1) : max(last, 1)
        let parts = stride(from: 0, to: max(last, 1), by: step).map { positions[$0...min($0 + step, last)] }
        return Self(rectangles: parts.flatMap { rectangles(around: $0, meters: meters) })
    }

    private static func rectangles(around positions: ArraySlice<Coordinate>, meters: Double) -> [QueryFragment] {
        let latitudes = positions.map(\.latitude)
        // From 179° to -179° there are 2 degrees, and not 358, so the second one is 181°.
        let longitudes = positions.reduce(into: [Double]()) { longitudes, position in
            let turns = longitudes.last.map { ((position.longitude - $0) / 360).rounded() } ?? 0
            longitudes.append(position.longitude - turns * 360)
        }
        guard
            let south = latitudes.min(), let north = latitudes.max(),
            let west = longitudes.min(), let east = longitudes.max()
        else { return [] }
        let degrees = degreesCovering(meters: meters, latitude: max(abs(south), abs(north)))
        return box(
            southWest: Coordinate(latitude: south - degrees, longitude: west - degrees),
            northEast: Coordinate(latitude: north + degrees, longitude: east + degrees)
        ).rectangles
    }

    /// What is closer to the geometry of another table than a distance.
    public static func around<Other: QueryExpression>(
        _ geometry: Other,
        meters: Double
    ) -> Self where Other.QueryValue: SpatialValue, Other.QueryValue.Reference == WGS84 {
        // The same as degreesCovering(meters:latitude:). Near a pole, asin gives NULL. And what is wider than half the
        // world crosses the 180° meridian.
        let sine = sin(min(meters / smallestRadius, .pi / 2))
        let rectangle = calculatingOnce("\(geometry)") { geometry in
            let latitude: QueryFragment = "radians(max(abs(MbrMinY(\(geometry))), abs(MbrMaxY(\(geometry)))))"
            return """
                ST_Expand(\(geometry), ifnull(CASE WHEN MbrMaxX(\(geometry)) - MbrMinX(\(geometry)) < 180 \
                THEN degrees(asin(\(sine) / cos(\(latitude)))) END, 360))
                """
        }
        return Self(rectangles: [rectangle], isInEveryTurn: true)
    }
}

extension SpatialSearchFrame where Reference: MetricReference {
    /// What is closer to a geometry than a distance.
    public static func around<Other: QueryExpression>(
        _ geometry: Other,
        meters: Double
    ) -> Self where Other.QueryValue: SpatialValue, Other.QueryValue.Reference == Reference {
        Self(rectangles: ["ST_Expand(\(geometry), \(meters))"])
    }
}

private func wrapped(_ longitude: Double) -> Double {
    guard abs(longitude) > 180 else { return longitude }
    return longitude - 360 * ((longitude + 180) / 360).rounded(.down)
}

// The rowid is NULL if a left join finds no row, and then IN gives NULL. The second condition makes it false.
extension TableColumn where Value: SpatialValue {
    // The virtual table "SpatialIndex" of SpatiaLite leaves a statement open for each row of a join, so this reads the
    // R*Tree. SpatiaLite rounds the coordinates to 12 decimals, or to 16 digits, to save them there, and the margin makes up
    // for it.
    // The subquery of the frame has no FROM, so SQLite evaluates it only once.
    /// If the rectangle around the geometry touches the frame. It is fast because it only looks in the index, but the
    /// geometry can still be outside of the frame. In a join of two tables, put it before `contains(_:)` or any other
    /// relation.
    public func spatialIndexIntersects(_ frame: SpatialSearchFrame<Value.Reference>) -> SQLQueryExpression<Bool> {
        var frames = frame.rectangles
            .map { "SELECT \($0) AS \(quote: "frame")" as QueryFragment }
            .joined(separator: " UNION ALL ")
        if frame.isInEveryTurn {
            frames = """
                SELECT ShiftCoords("frame", "turn", 0) AS "frame" FROM (\(frames)) \
                CROSS JOIN (SELECT 0 AS "turn" UNION ALL SELECT 360 UNION ALL SELECT -360)
                """
        }
        return SQLQueryExpression(
            """
            (\(Root.self)."rowid" IN (\
            SELECT "pkid" FROM (\(frames)) \
            CROSS JOIN \(quote: "idx_\(Root.tableName)_\(name)") \
            WHERE "xmin" <= MbrMaxX("frame") + 1e-7 AND "xmax" >= MbrMinX("frame") - 1e-7 \
            AND "ymin" <= MbrMaxY("frame") + 1e-7 AND "ymax" >= MbrMinY("frame") - 1e-7) \
            AND \(Root.self)."rowid" IS NOT NULL)
            """
        )
    }

    /// If the index has the geometry of the row. A row without a geometry is not in it.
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
    /// If a part of the geometry is inside a circle. It is measured in the UTM zone of the center.
    public func isWithin(meters: Double, of center: Coordinate) -> SQLQueryExpression<Bool> {
        let srid = SRID.utm(around: center)
        return SQLQueryExpression(
            spatialIndexIntersects(.circle(center: center, meters: meters))
                && transform(to: srid)
                    .intersects(Geometry<Point>(center).transform(to: srid).buffer(meters: meters))
        )
    }
}

extension TableColumn where Value: SpatialValue, Value.Reference == WGS84 {
    /// If a part of the geometry is closer to another one than a distance, for example to a route.
    ///
    /// It is measured in the UTM zone of the middle of the other geometry, so 500 km away from there the distance can be 1%
    /// too long, and 2% at 1,000 km. A geometry that cannot be projected to that zone, as a line to the other side of the
    /// world, is not near.
    public func isWithin<Shape>(meters: Double, of geometry: Geometry<Shape>) -> SQLQueryExpression<Bool> {
        let positions = Shape._positions(geometry.coordinates)
        let middle = positions.isEmpty ? Coordinate(latitude: 0, longitude: 0) : positions[positions.count / 2]
        let srid = SRID.utm(around: middle)
        return isWithin(meters: meters, of: geometry, in: srid, frame: .around(geometry, meters: meters))
    }

    /// If a part of the geometry is closer to the one of another table than a distance. It is measured in a UTM zone.
    public func isWithin<Other: QueryExpression>(
        meters: Double,
        of other: Other,
        in srid: ProjectedSRID
    ) -> SQLQueryExpression<Bool> where Other.QueryValue: SpatialValue, Other.QueryValue.Reference == WGS84 {
        isWithin(meters: meters, of: other, in: srid, frame: .around(other, meters: meters))
    }

    private func isWithin<Other: QueryExpression>(
        meters: Double,
        of other: Other,
        in srid: ProjectedSRID,
        frame: SearchFrame
    ) -> SQLQueryExpression<Bool> where Other.QueryValue: SpatialValue, Other.QueryValue.Reference == WGS84 {
        // What cannot be projected has infinite coordinates, and the distance to a line of them can be 0.
        let isNear = calculatingOnce("\(transform(to: srid))", "\(other.transform(to: srid))") { geometry, other in
            """
            CASE WHEN MbrMaxX(\(geometry)) + MbrMaxX(\(other)) < 1e999 \
            THEN ST_Distance(\(geometry), \(other)) <= \(meters) ELSE 0 END
            """
        }
        return SQLQueryExpression(spatialIndexIntersects(frame) && SQLQueryExpression<Bool>(isNear))
    }
}

extension TableColumn where Value: SpatialValue, Value.Reference == WGS84, Value.Shape == Point {
    /// If the point is inside a circle.
    public func isWithin(meters: Double, of center: Coordinate) -> SQLQueryExpression<Bool> {
        SQLQueryExpression(
            spatialIndexIntersects(.circle(center: center, meters: meters))
                && SQLQueryExpression<Bool>("PtDistWithin(\(self), \(Geometry<Point>(center)), \(meters), 1)")
        )
    }

    /// If the point is one of the closest of the whole table, without the other filters of the query.
    @available(
        *, deprecated,
        message: "It chooses the rows before the other filters of the query. Use 'nearest(_:to:within:by:)'."
    )
    public func isNearest(_ limit: Int, to center: Coordinate, within meters: Double) -> SQLQueryExpression<Bool> {
        let degrees = degreesCovering(meters: meters, latitude: center.latitude)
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
        isWithin(meters: meters, of: Geometry<Point>(center).transform(to: Value.Reference.self))
    }

    /// If a part of the geometry is closer to another one than a distance, for example to a path.
    public func isWithin<Other: QueryExpression>(
        meters: Double,
        of other: Other
    ) -> SQLQueryExpression<Bool> where Other.QueryValue: SpatialValue, Other.QueryValue.Reference == Value.Reference {
        SQLQueryExpression(
            spatialIndexIntersects(.around(other, meters: meters))
                && SQLQueryExpression<Bool>("ST_Distance(\(self), \(other)) <= \(meters)")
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

// The smallest radius of curvature of WGS 84, so the frame is never smaller than the circle.
private let smallestRadius = 6_335_439.0

private func degreesCovering(meters: Double, latitude: Double) -> Double {
    let angle = meters / smallestRadius
    let latitude = abs(latitude) * .pi / 180
    guard latitude + angle < .pi / 2 else { return 360 }
    return asin(sin(angle) / cos(latitude)) * 180 / .pi
}
