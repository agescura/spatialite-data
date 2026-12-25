import Foundation
import GRDB
import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData
import Testing

@Table private struct Stop: Identifiable {
    let id: Int
    var location: Geometry<Point>
    var path: Geometry<LineString>
}

private enum ETRS89UTM31N: StoredReference, MetricReference {
    static let srid: SRID = 25831
}

// What a query needs to know about a reference system is the same in every row. The native library remembers it.
@Suite struct RememberedSystemsTests {
    private let database: any DatabaseWriter
    private let here = Geometry<Point>(Coordinate(latitude: 41.387, longitude: 2.17))

    init() throws {
        database = try Self.database()
    }

    private static func database() throws -> any DatabaseWriter {
        var configuration = Configuration()
        configuration.installSpatiaLite()
        let database = try DatabaseQueue(configuration: configuration)
        try database.write { db in
            try db.initializeSpatialMetadata(.wgs84, and: [25831])
            try db.execute(sql: "CREATE TABLE stops (id INTEGER PRIMARY KEY NOT NULL)")
            _ = try Stop.addGeometryColumn(\.location).fetchOne(db)
            _ = try Stop.addGeometryColumn(\.path).fetchOne(db)
            let stops = (1...200).map { id in
                let place = Coordinate(latitude: 41.38 + Double(id) * 0.0001, longitude: 2.16 + Double(id % 7) * 0.001)
                let next = Coordinate(latitude: place.latitude + 0.001, longitude: place.longitude + 0.002)
                return Stop(id: id, location: Geometry(place), path: Geometry([place, next]))
            }
            try Stop.insert { stops }.execute(db)
        }
        return database
    }

    @Test func aQueryLooksForASystemOnlyOnce() throws {
        #expect(try searches(Stop.select { $0.location.distance(to: here) }) == 1)
        #expect(try searches(Stop.select { $0.path.length() }) == 1)
        // The one of the column and the one of the result.
        #expect(try searches(Stop.select { $0.path.transform(to: ETRS89UTM31N.self).length() }) == 2)
        try expectSameRows(
            Stop.order(by: \.id).select {
                ($0.location.distance(to: here), $0.path.length(), $0.path.transform(to: ETRS89UTM31N.self).length())
            },
            """
            SELECT
                ST_Distance(location, MakePoint(2.17, 41.387, 4326), 1), ST_Length(path, 1),
                ST_Length(ST_Transform(path, 25831))
            FROM stops ORDER BY id
            """,
            in: database
        )
    }

    // The query is the same statement again, and not a new one.
    @Test func theNextQuerySeesAChangeInTheSystems() throws {
        func measure(_ db: Database) throws -> (east: Double, meters: Double) {
            let row = try Row.fetchOne(
                db.cachedStatement(
                    sql: """
                        SELECT
                            ST_X(ST_Transform(location, 990001)),
                            ST_Length(SetSRID(path, 990002), 1)
                        FROM stops WHERE id = 1
                        """
                )
            )
            return try (#require(row?[0] as Double?), #require(row?[1] as Double?))
        }
        try database.write { db in
            try db.execute(
                sql: """
                    INSERT INTO spatial_ref_sys (srid, auth_name, auth_srid, ref_sys_name, proj4text, srtext) VALUES
                        (990001, 'esri', 102031, 'Europe Equidistant Conic', '+proj=eqdc', ''),
                        (990002, 'mine', 1, 'WGS 84', '+proj=longlat +ellps=WGS84', '')
                    """
            )
            let first = try measure(db)
            try db.execute(
                sql: """
                    UPDATE spatial_ref_sys SET auth_srid = 102013 WHERE srid = 990001;
                    UPDATE spatial_ref_sys SET proj4text = '+proj=longlat +ellps=bessel' WHERE srid = 990002
                    """
            )
            let second = try measure(db)
            #expect(abs(first.east - second.east) > 1)
            #expect(abs(first.meters - second.meters) > 0.001)
        }
    }

    // Each row goes to one system and comes back. If only one of the transformations is remembered, PROJ has to look for both
    // again in every row, which takes 60 times longer.
    @Test func goingToASystemAndBackIsNotSlow() throws {
        let sql = """
            WITH projected AS MATERIALIZED (SELECT id, ST_Transform(location, 25831) AS location FROM stops)
            SELECT AsText(ST_Transform(location, 4326)) FROM projected ORDER BY id
            """
        let query = Stop.order(by: \.id).select {
            $0.location.transform(to: ETRS89UTM31N.self).transformToWGS84().wkt()
        }
        let thereAndBack = try processorTime(in: database) { _ = try query.fetchAll($0) }
        // Another connection, which does not know the transformations yet.
        let inTwoSteps = try processorTime(in: try Self.database()) { _ = try String.fetchAll($0, sql: sql) }
        #expect(thereAndBack < inTwoSteps * 10)
        try expectSameRows(query, sql, in: database)
    }

    /// How many times SpatiaLite reads the table of the systems while it does a query.
    private func searches<Value: QueryRepresentable>(
        _ query: some StructuredQueriesCore.Statement<Value>
    ) throws -> Int {
        try database.read { db in
            var count = 0
            // SQLite writes "--" before a statement that runs inside another one.
            db.trace { event in
                let statement = event.description
                if statement.hasPrefix("--"), statement.contains("spatial_ref_sys") { count += 1 }
            }
            defer { db.trace(options: []) }
            let rows = try query.fetchAll(db).count
            #expect(rows == 200)
            return count
        }
    }

    // Without the time of the other tests, which run at the same time.
    private func processorTime(in database: any DatabaseWriter, _ work: (Database) throws -> Void) throws -> UInt64 {
        try database.read { db in
            let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            try work(db)
            return clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start
        }
    }
}
