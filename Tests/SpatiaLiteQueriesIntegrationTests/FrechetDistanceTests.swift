import GRDB
import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData
import Testing

@Table private struct Hike: Identifiable {
    let id: Int
    var path: Geometry<LineString>
}

@Suite struct FrechetDistanceTests {
    private let database: any DatabaseWriter
    private let utm = SRID.utm(around: Coordinate(latitude: 41.387, longitude: 2.17))

    init() throws {
        var configuration = Configuration()
        configuration.installSpatiaLite()
        database = try DatabaseQueue(configuration: configuration)
        try database.write { db in
            try db.initializeSpatialMetadata(.wgs84)
            try db.execute(sql: "CREATE TABLE hikes (id INTEGER PRIMARY KEY NOT NULL)")
            _ = try Hike.addGeometryColumn(\.path).fetchOne(db)
            try Hike.insert {
                Hike(id: 1, path: Geometry(route([(2.16, 41.387), (2.17, 41.39), (2.18, 41.396)])))
                Hike(id: 2, path: Geometry(route([(2.1601, 41.3871), (2.169, 41.3895), (2.1803, 41.3957)])))
                Hike(id: 3, path: Geometry(route([(2.18, 41.396), (2.17, 41.39), (2.16, 41.387)])))
            }
            .execute(db)
        }
    }

    @Test func givesTheSameDistanceAsThePlainSQL() throws {
        let path = Geometry<LineString>(route([(2.16, 41.387), (2.17, 41.39), (2.18, 41.396)]))
        try expectSameRows(
            Hike.order(by: \.id).select { $0.path.transform(to: utm).frechetDistance(to: path.transform(to: utm), precision: 20) },
            """
            SELECT FrechetDistance(GEOSDensify(ST_Transform(path, 32631), 20), GEOSDensify(ST_Transform(
                GeomFromText('LINESTRING(2.16 41.387, 2.17 41.39, 2.18 41.396)', 4326), 32631), 20))
            FROM hikes ORDER BY id
            """,
            in: database
        )
    }

    // The real distance is the one that somebody can calculate by hand.
    @Test(arguments: [
        ("LINESTRING(0 0, 100 0)", "LINESTRING(0 0, 100 0)", 0),
        ("LINESTRING(0 0, 100 0)", "LINESTRING(0 30, 100 30)", 30),
        // Without more points, SpatiaLite says 70.7.
        ("LINESTRING(0 0, 100 0)", "LINESTRING(0 0, 50 50, 100 0)", 50),
        ("LINESTRING(0 0, 100 0)", "LINESTRING(0 0, 51 50, 100 0)", 50),
        // The way back. The Hausdorff distance is 0.
        ("LINESTRING(0 0, 100 0)", "LINESTRING(100 0, 0 0)", 100),
        ("LINESTRING Z(0 0 5, 100 0 900)", "LINESTRING(0 30, 100 30)", 30),
    ] as [(String, String, Double)])
    func thePrecisionIsTheLongestError(one: String, other: String, expected: Double) throws {
        for precision in [0.5, 7, 40] {
            let distance = try #require(try self.distance(line(one), line(other), precision: precision))
            #expect(distance >= expected - 1e-9)
            #expect(distance <= expected + precision)
        }
    }

    // With 1,024 points, GEOS is extremely slow if the lines are not alike.
    @Test func aLineWithTooManyPointsHasNoDistance() throws {
        let there = line("LINESTRING(0 0, 1022 0)")
        let back = line("LINESTRING(1022 0, 0 0)")
        #expect(try distance(there, back, precision: 1.01) == 1022)
        #expect(try distance(there, back, precision: 1) == nil)
        #expect(try distance(there, back, precision: 0.001) == nil)
        #expect(try distance(line("LINESTRING(0 0, 9 0)"), back, precision: 1) == nil)
    }

    @Test func aLineWithoutALengthHasNoDistance() throws {
        let path = line("LINESTRING(0 0, 100 0)")
        // SpatiaLite crashes with a line of one point, which another program could have saved.
        let one = "GeomFromWKB(x'010200000001000000000000000000F03F000000000000F03F', 32631)"
        for sql in [one, "NULL", "GeomFromText('LINESTRING(5 5, 5 5)', 32631)"] {
            let other = SQLQueryExpression<Spatial<LineString, Projected, NotNull>>("\(raw: sql)")
            #expect(try distance(path, other, precision: 10) == nil)
            #expect(try distance(other, path, precision: 10) == nil)
        }
        for precision in [0, -5, .nan] {
            #expect(try distance(path, path, precision: precision) == nil)
        }
    }

    private func line(_ wkt: String) -> SQLQueryExpression<Spatial<LineString, Projected, NotNull>> {
        SQLQueryExpression("GeomFromText(\(bind: wkt), 32631)")
    }

    private func distance(
        _ one: some QueryExpression<Spatial<LineString, Projected, NotNull>>,
        _ other: some QueryExpression<Spatial<LineString, Projected, NotNull>>,
        precision: Double
    ) throws -> Double? {
        try database.read {
            try #sql("SELECT \(one.frechetDistance(to: other, precision: precision))", as: Double?.self).fetchOne($0) ?? nil
        }
    }
}

private func route(_ positions: [(longitude: Double, latitude: Double)]) -> [Coordinate] {
    positions.map { Coordinate(latitude: $0.latitude, longitude: $0.longitude) }
}
