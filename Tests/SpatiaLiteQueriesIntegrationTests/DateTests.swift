import Foundation
import GRDB
import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData
import Testing

@Table private struct Ride: Identifiable {
    let id: Int
    var path: Geometry<LineStringM>
}

@Table private struct Hike: Identifiable {
    let id: Int
    var path: Geometry<LineStringZM>
}

@Suite struct DateTests {
    private let database: any DatabaseWriter
    private let utm = SRID.utm(around: Coordinate(latitude: 41.387, longitude: 2.17))
    private let noon = Date(timeIntervalSince1970: 1_766_664_000)
    private let ride: Geometry<LineStringM>
    private let hike: Geometry<LineStringZM>

    init() throws {
        let noon = noon
        let places = [(41.387, 2.16, 0.0), (41.39, 2.17, 60), (41.396, 2.18, 180.5), (41.4, 2.19, 200)]
        let ride = Geometry<LineStringM>(
            places.map { MeasuredCoordinate(Coordinate(latitude: $0.0, longitude: $0.1), date: noon + $0.2) }
        )
        let hike = Geometry<LineStringZM>(
            places.map {
                ElevatedMeasuredCoordinate(Coordinate(latitude: $0.0, longitude: $0.1), elevation: $0.2 + 5, date: noon + $0.2)
            }
        )
        self.ride = ride
        self.hike = hike
        var configuration = Configuration()
        configuration.installSpatiaLite()
        database = try DatabaseQueue(configuration: configuration)
        try database.write { db in
            try db.initializeSpatialMetadata(.wgs84)
            for table in ["rides", "hikes"] {
                try db.execute(sql: "CREATE TABLE \(table) (id INTEGER PRIMARY KEY NOT NULL)")
            }
            _ = try Ride.addGeometryColumn(\.path).fetchOne(db)
            _ = try Hike.addGeometryColumn(\.path).fetchOne(db)
            try Ride.insert { Ride(id: 1, path: ride) }.execute(db)
            try Hike.insert { Hike(id: 1, path: hike) }.execute(db)
        }
    }

    // SQLite knows the seconds since 1970 as unixepoch.
    @Test func theDatabaseHasTheSecondsSince1970() throws {
        let saved = try database.read { db in
            try (
                Ride.find(1).fetchOne(db),
                Hike.find(1).fetchOne(db),
                String.fetchOne(db, sql: "SELECT datetime(ST_M(ST_PointN(path, 2)), 'unixepoch') FROM rides")
            )
        }
        #expect(saved.0?.path.coordinates.map(\.date) == [0, 60, 180.5, 200].map { noon + $0 })
        #expect(saved.1?.path.coordinates.map(\.date) == [0, 60, 180.5, 200].map { noon + $0 })
        #expect(saved.1?.path.coordinates.map(\.elevation) == [5, 65, 185.5, 205])
        #expect(saved.2 == "2025-12-25 12:01:00")
    }

    @Test func aPositionCanHaveAnotherDate() {
        var measured = ride.coordinates[0]
        var elevated = hike.coordinates[0]
        measured.date += 30
        elevated.date += 30
        #expect(measured == MeasuredCoordinate(ride.coordinates[0].coordinate, measure: 1_766_664_030))
        #expect(elevated == ElevatedMeasuredCoordinate(ride.coordinates[0].coordinate, elevation: 5, measure: 1_766_664_030))
    }

    @Test func aDateIsTheSameAsItsMeasure() throws {
        try expectSameRows(
            Ride.select {
                (
                    $0.path.point(at: noon + 150).wkt(),
                    $0.path.portion(from: noon + 60, to: noon + 190).wkt(),
                    $0.path.transform(to: utm).point(at: noon + 30).transformToWGS84().wkt()
                )
            },
            """
            SELECT
                AsText(ST_TrajectoryInterpolatePoint(path, 1766664150)),
                AsText(ST_LocateBetween(path, 1766664060, 1766664190)),
                AsText(ST_Transform(ST_TrajectoryInterpolatePoint(ST_Transform(path, 32631), 1766664030), 4326))
            FROM rides
            """,
            in: database
        )
        try expectSameRows(
            Hike.select {
                (
                    $0.path.point(at: noon + 150).wkt(),
                    $0.path.portion(from: noon + 60, to: noon + 190).wkt(),
                    $0.path.portion(from: noon + 60, to: noon + 190).ascent()
                )
            },
            """
            SELECT
                AsText(ST_TrajectoryInterpolatePoint(path, 1766664150)),
                AsText(ST_LocateBetween(path, 1766664060, 1766664190)),
                120.5
            FROM hikes
            """,
            in: database
        )
    }

    @Test func nobodyIsThereBeforeTheStart() throws {
        let (before, after, none) = try #require(
            try database.read { db in
                try Hike.select {
                    (
                        $0.path.point(at: noon - 1).asGeometry(),
                        $0.path.point(at: noon + 201).asGeometry(),
                        $0.path.portion(from: noon + 70, to: noon + 100).asGeometry()
                    )
                }
                .fetchOne(db)
            }
        )
        #expect(before == nil)
        #expect(after == nil)
        #expect(none == nil)
    }
}
