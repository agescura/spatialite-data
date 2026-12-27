import CoreLocation
import GRDB
import SpatiaLiteCoreLocation
import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData
import Testing

@Table private struct Walk: Identifiable {
    let id: Int
    var path: Geometry<MultiLineStringZM>
}

@Suite struct LocationTests {
    private let database: any DatabaseWriter

    init() throws {
        var configuration = Configuration()
        configuration.installSpatiaLite()
        database = try DatabaseQueue(configuration: configuration)
        try database.write { db in
            try db.initializeSpatialMetadata(.wgs84)
            try db.execute(sql: "CREATE TABLE walks (id INTEGER PRIMARY KEY NOT NULL)")
            _ = try Walk.addGeometryColumn(\.path).fetchOne(db)
        }
    }

    private func location(_ longitude: Double, altitude: Double, accuracy: Double = 3, seconds: Double) -> CLLocation {
        CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: 41.387, longitude: longitude),
            altitude: altitude,
            horizontalAccuracy: 5,
            verticalAccuracy: accuracy,
            timestamp: Date(timeIntervalSince1970: seconds)
        )
    }

    // The database throws if a part has only one point, and this walk has one with a point and another without any.
    @Test func theDatabaseSavesTheLocationsOfAWalkWithPauses() throws {
        let walk = Geometry<MultiLineStringZM>(
            locations: [
                [
                    location(2.16, altitude: 10, seconds: 1_000),
                    location(2.165, altitude: 0, accuracy: -1, seconds: 1_030),
                    location(2.17, altitude: 30, seconds: 1_060),
                ],
                [location(2.18, altitude: 90, seconds: 1_100)],
                [],
                [location(2.18, altitude: 20, seconds: 1_200), location(2.19, altitude: 25, seconds: 1_300)],
            ]
        )
        try database.write { db in
            try Walk.insert { Walk(id: 1, path: walk) }.execute(db)
        }

        try expectSameRows(
            Walk.select { ($0.path.ascent(), $0.path.descent(), $0.path.length()) },
            """
            SELECT 25.0 AS "ascent", 0.0 AS "descent",
              ST_Length(ST_GeometryN("path", 1), 1) + ST_Length(ST_GeometryN("path", 2), 1) AS "length"
            FROM "walks"
            """,
            in: database
        )
        let saved = try #require(try database.read { try Walk.find(1).fetchOne($0) })
        #expect(saved.path == walk)
        #expect(saved.path.parts.map(\.locations.count) == [2, 2])
        #expect(
            try database.read { db in
                try String.fetchOne(db, sql: #"SELECT AsText(ST_GeometryN("path", 2)) FROM "walks""#)
            } == "LINESTRING ZM(2.18 41.387 20 1200, 2.19 41.387 25 1300)"
        )
    }

    @Test func aLocationSearches() throws {
        let here = CLLocation(latitude: 41.387, longitude: 2.17)
        try database.write { db in
            try Walk.insert {
                Walk(
                    id: 1,
                    path: Geometry(
                        locations: [[location(2.17, altitude: 1, seconds: 1), location(2.171, altitude: 1, seconds: 2)]]
                    )
                )
                Walk(
                    id: 2,
                    path: Geometry(
                        locations: [[location(2.27, altitude: 1, seconds: 1), location(2.271, altitude: 1, seconds: 2)]]
                    )
                )
            }
            .execute(db)
        }
        let near = Walk.where { $0.path.distance(to: Geometry<Point>(here)) < 100 }.select(\.id)
        #expect(try database.read { try near.fetchAll($0) } == [1])
    }
}
