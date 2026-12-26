import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData
import Testing

@Table private struct Ferry: Identifiable {
    let id: Int
    var path: Geometry<LineString>
}

@Table private struct Reef: Identifiable {
    let id: Int
    var areas: Geometry<MultiPolygon>
}

// The 180° meridian. The meters do not change if everything turns around the world together, so the right results are the
// ones of the same shapes around the meridian of Greenwich, where the longitudes do not jump.
struct MeridianTests {
    let database: any DatabaseWriter

    init() throws {
        var configuration = Configuration()
        configuration.installSpatiaLite()
        database = try DatabaseQueue(configuration: configuration)
        try database.write { db in
            try db.initializeSpatialMetadata()
            try db.execute(
                sql: """
                    CREATE TABLE ferries (id INTEGER PRIMARY KEY NOT NULL);
                    CREATE TABLE reefs (id INTEGER PRIMARY KEY NOT NULL);
                    """
            )
            _ = try Ferry.addGeometryColumn(\.path).fetchOne(db)
            _ = try Reef.addGeometryColumn(\.areas).fetchOne(db)
            try Ferry.insert {
                // At the west of the meridian, at the east, up to it, and far away.
                Ferry(id: 1, path: Geometry([place(-17.5, -1), place(-17, -0.1)]))
                Ferry(id: 2, path: Geometry([place(-17.2, 0.2), place(-16.9, 1.4), place(-16, 1.1)]))
                Ferry(id: 3, path: Geometry([place(-18, -0.5), place(-17.1, 0, isEast: false)]))
                Ferry(id: 4, path: Geometry([place(-20, 60), place(-10, 80)]))
                Ferry(id: 5, path: Geometry([place(-20, -80), place(-10, -60)]))
            }
            .execute(db)
            try Reef.insert {
                Reef(id: 1, areas: Geometry([reef(west: -0.5, east: -0.2)]))
                Reef(id: 2, areas: Geometry([reef(west: 0.3, east: 0.4)]))
                // One area at each side, as GeoJSON asks for what crosses the meridian.
                Reef(id: 3, areas: Geometry([reef(west: -0.4, east: 0, isEast: false), reef(west: 0, east: 0.1)]))
            }
            .execute(db)
        }
    }

    // The right result, without the function of the library.
    private func plainSQL(_ column: String, of table: String, latitude: Double, longitude: Double) -> String {
        """
        SELECT ST_Distance(closest, place, 1), ST_Y(closest), ST_X(closest) FROM (
            SELECT id, place, CASE ST_Intersects(shape, place) WHEN 1 THEN place ELSE ScaleCoords(
                ST_ClosestPoint(ScaleCoords(shape, scale, 1), ScaleCoords(place, scale, 1)), 1 / scale, 1
            ) END AS closest
            FROM (
                SELECT
                    id, MakePoint(\(longitude), \(latitude), 4326) AS place,
                    cos(radians(\(latitude))) * (1 + 0.00673949674 * pow(cos(radians(\(latitude))), 2)) AS scale,
                    (
                        WITH RECURSIVE parts(part) AS (
                            SELECT 1 UNION ALL SELECT part + 1 FROM parts WHERE part < ST_NumGeometries(\(column))
                        )
                        SELECT ST_Collect(ShiftCoords(
                            ST_GeometryN(\(column), part),
                            CASE WHEN MbrMinX(ST_GeometryN(\(column), part)) < 0 THEN 180 ELSE -180 END, 0
                        )) FROM parts
                    ) AS shape
                FROM \(table)
            )
        )
        ORDER BY id
        """
    }

    @Test(arguments: [-1.2, -0.3, -0.05, 0, 0.05, 0.35, 2, 70, -70])
    func measuresToALineAtTheOtherSide(longitude: Double) throws {
        let here = Geometry<Point>(place(-17, longitude))
        try expectSameRows(
            Ferry.order(by: \.id).select {
                let closest = $0.path.closestPoint(to: here)
                return ($0.path.distance(to: here), latitude(of: closest), longitudeFromTheMeridian(of: closest))
            },
            plainSQL("path", of: "ferries", latitude: -17, longitude: longitude),
            in: database
        )
    }

    @Test(arguments: [-1.2, -0.3, -0.05, 0, 0.05, 0.35, 2, 70, -70])
    func measuresToAnAreaAtTheOtherSide(longitude: Double) throws {
        let here = Geometry<Point>(place(-17.4, longitude))
        try expectSameRows(
            Reef.order(by: \.id).select {
                let closest = $0.areas.closestPoint(to: here)
                return ($0.areas.distance(to: here), latitude(of: closest), longitudeFromTheMeridian(of: closest))
            },
            plainSQL("areas", of: "reefs", latitude: -17.4, longitude: longitude),
            in: database
        )
    }

    @Test func theNearestCanBeAtTheOtherSide() throws {
        try database.write { _ = try Ferry.createSpatialIndex(\.path).fetchOne($0) }
        let ferries = try database.read {
            try Ferry.nearest(3, to: place(-17, 0.01), within: 100_000, by: \.path).select(\.id).fetchAll($0)
        }
        #expect(ferries == [3, 1, 2])
    }

    // The longitudes of an area that SpatiaLite brings back from meters jump from 180° to -180°.
    @Test(arguments: [-0.2, -0.01, 0, 0.01, 0.2])
    func measuresAnAreaOnTheMeridianWithoutAQuery(longitude: Double) throws {
        let (area, squareMeters) = try #require(
            try database.read { db in
                let lagoon = Geometry<Point>(place(-17, longitude))
                    .transform(to: SRID.utm(around: place(-17, longitude))).buffer(meters: 5_000)
                return try Select(lagoon.transformToWGS84().asGeometry(), lagoon.area()).fetchOne(db)
            }
        )
        #expect(abs(try #require(area).squareMeters / #require(squareMeters) - 1) < 0.01)
    }

    @Test func theAreaOfTheWholeWorldDoesNotCrossTheMeridian() {
        let tropics = [-180.0, 180, 180, -180, -180]
        let area = Geometry<Surface>([[zip([-23.0, -23, 23, 23, -23], tropics).map {
            Coordinate(latitude: $0, longitude: $1)
        }]])
        #expect(abs(area.squareMeters / 2.05e14 - 1) < 0.01)
    }
}

/// A place near the 180° meridian. The longitude is how far to the east of it.
private func place(_ latitude: Double, _ longitude: Double, isEast: Bool = true) -> Coordinate {
    let isAtTheEast = longitude > 0 || longitude == 0 && isEast
    return Coordinate(latitude: latitude, longitude: isAtTheEast ? longitude - 180 : longitude + 180)
}

private func reef(west: Double, east: Double, isEast: Bool = true) -> [[Coordinate]] {
    [[
        place(-17.3, west), place(-17.3, east, isEast: isEast), place(-17.1, east, isEast: isEast), place(-17.1, west),
        place(-17.3, west),
    ]]
}

private func latitude<Value: SpatialValue>(of point: some QueryExpression<Value>) -> SQLQueryExpression<Double?> {
    SQLQueryExpression("ST_Y(\(point))")
}

private func longitudeFromTheMeridian<Value: SpatialValue>(
    of point: some QueryExpression<Value>
) -> SQLQueryExpression<Double?> {
    SQLQueryExpression("(ST_X(\(point)) - CASE WHEN ST_X(\(point)) < 0 THEN -180 ELSE 180 END)")
}
