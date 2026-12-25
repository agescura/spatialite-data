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

    // Without the time of the other tests, which run at the same time.
    private func processorTime(in database: any DatabaseWriter, _ work: (Database) throws -> Void) throws -> UInt64 {
        try database.read { db in
            let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            try work(db)
            return clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start
        }
    }
}
