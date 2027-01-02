import Foundation
import GRDB
import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData
import Testing

@Table private struct Fountain: Identifiable {
    let id: Int
    var location: Geometry<Point>
}

@Suite struct DirectionTests {
    private let database: any DatabaseWriter
    private let center = Geometry<Point>(Coordinate(latitude: 41.387, longitude: 2.17))
    private let plainCenter = "MakePoint(2.17, 41.387, 4326)"

    // There is a fountain every 10 degrees, at 1 km or so.
    init() throws {
        var configuration = Configuration()
        configuration.installSpatiaLite()
        database = try DatabaseQueue(configuration: configuration)
        let center = center.coordinates
        try database.write { db in
            try db.initializeSpatialMetadata(.wgs84)
            try db.execute(sql: "CREATE TABLE fountains (id INTEGER PRIMARY KEY NOT NULL)")
            _ = try Fountain.addGeometryColumn(\.location).fetchOne(db)
            try Fountain.insert {
                for degrees in stride(from: 0, to: 360, by: 10) {
                    let angle = Double(degrees) * .pi / 180
                    let latitude = center.latitude + 0.01 * cos(angle)
                    let longitude = center.longitude + 0.01 * sin(angle) / cos(center.latitude * .pi / 180)
                    Fountain(id: degrees, location: Geometry(Coordinate(latitude: latitude, longitude: longitude)))
                }
            }
            .execute(db)
        }
    }

    // How far to the east and to the north a fountain is gives the same angle, because the Earth is flat at 1 km.
    @Test func theBearingIsTheAngleFromTheNorth() throws {
        let rows = try database.read { db in
            try Row.fetchAll(db, sql: """
                SELECT id, degrees(atan2(
                    ST_Distance(\(plainCenter), MakePoint(ST_X(location), 41.387, 4326), 1) * sign(ST_X(location) - 2.17),
                    ST_Distance(\(plainCenter), MakePoint(2.17, ST_Y(location), 4326), 1) * sign(ST_Y(location) - 41.387)
                )) FROM fountains ORDER BY id
                """)
        }
        let bearings = try database.read { db in
            try Fountain.order(by: \.id).select { center.bearing(to: $0.location) }.fetchAll(db)
        }
        let returns = try database.read { db in
            try Fountain.order(by: \.id).select { $0.location.bearing(to: center) }.fetchAll(db)
        }

        #expect(rows.count == 36)
        for (row, (there, back)) in zip(rows, zip(bearings, returns)) {
            let degrees: Int = row[0]
            let plain: Double = row[1]
            let bearing = try #require(there)
            #expect(abs((bearing - plain).remainder(dividingBy: 360)) < 0.2, "\(degrees)°")
            #expect(abs((bearing - Double(degrees)).remainder(dividingBy: 360)) < 0.01, "\(degrees)°")
            #expect(abs((try #require(back) - bearing).remainder(dividingBy: 360)) > 179.98, "\(degrees)°")
            #expect((0...360).contains(bearing))
        }
    }

    @Test(arguments: [
        // A great circle from Baghdad to Osaka, which are at the same latitude, starts at 60 degrees and ends at 120.
        ((35.0, 45.0), (35.0, 135.0), 60.16),
        ((35.0, 135.0), (35.0, 45.0), 299.84),
        // Across the 180° meridian.
        ((0.0, 179.9), (0.0, -179.9), 90.0),
        ((0.0, -179.9), (0.0, 179.9), 270.0),
        ((41.387, 2.17), (90.0, 0.0), 0.0),
        ((41.387, 2.17), (-90.0, 0.0), 180.0),
    ])
    func theBearingFollowsTheShortestWay(
        from start: (latitude: Double, longitude: Double),
        to end: (latitude: Double, longitude: Double),
        degrees: Double
    ) throws {
        let start = Geometry<Point>(Coordinate(latitude: start.latitude, longitude: start.longitude))
        let end = Geometry<Point>(Coordinate(latitude: end.latitude, longitude: end.longitude))
        let bearing = try database.read { db in
            try #sql("SELECT \(start.bearing(to: end))", as: Double?.self).fetchOne(db) ?? nil
        }
        #expect(abs((try #require(bearing) - degrees).remainder(dividingBy: 360)) < 0.01)
    }

    // Without a query, the direction is the same. The fountains go all the way around, and the others are far away.
    @Test func aCoordinateHasTheBearingOfTheQuery() throws {
        let rows = try database.read { db in
            try Fountain.order(by: \.id).select { ($0.location, center.bearing(to: $0.location)) }.fetchAll(db)
        }
        #expect(rows.count == 36)
        for (location, bearing) in rows {
            let here = try #require(center.coordinates.bearing(to: location.coordinates))
            #expect(abs(here - (try #require(bearing))) < 1e-9)
        }
        for (start, end) in [((35.0, 45.0), (35.0, 135.0)), ((0, -179.9), (0, 179.9)), ((41.387, 2.17), (-90, 0))] {
            let start = Coordinate(latitude: start.0, longitude: start.1)
            let end = Coordinate(latitude: end.0, longitude: end.1)
            let bearing = try database.read { db in
                try #sql("SELECT \(start.point.bearing(to: end.point))", as: Double?.self).fetchOne(db) ?? nil
            }
            #expect(abs(try #require(start.bearing(to: end)) - (try #require(bearing))) < 1e-9)
        }
        #expect(center.coordinates.bearing(to: center.coordinates) == nil)
    }

    @Test func thereIsNoDirectionToTheSamePlace() throws {
        let missing = SQLQueryExpression<Geometry<Point>?>("NULL")
        let (bearing, compassPoint, missingBearing, missingCompassPoint) = try #require(
            try database.read { db in
                try Select(
                    center.bearing(to: center),
                    center.compassPoint(to: center),
                    missing.bearing(to: center),
                    center.compassPoint(to: missing)
                )
                .fetchOne(db)
            }
        )
        #expect(bearing == nil)
        #expect(compassPoint == nil)
        #expect(missingBearing == nil)
        #expect(missingCompassPoint == nil)
    }

    @Test func groupsTheRowsByTheirDirection() throws {
        let sections = try database.read { db in
            try Fountain
                .order(by: \.id)
                .fetchAll(db, sectionBy: { center.compassPoint(to: $0.location) })
        }
        #expect(sections.map(\.name) == CompassPoint.allCases)
        #expect(
            sections.map { $0.map(\.id) } == [
                [0, 10, 20, 340, 350],
                [30, 40, 50, 60],
                [70, 80, 90, 100, 110],
                [120, 130, 140, 150],
                [160, 170, 180, 190, 200],
                [210, 220, 230, 240],
                [250, 260, 270, 280, 290],
                [300, 310, 320, 330],
            ]
        )
    }

    @Test func findsWhatIsInOneDirection() throws {
        let ids = try database.read { db in
            try Fountain
                .where { center.compassPoint(to: $0.location).eq(CompassPoint.southeast) }
                .order(by: \.id)
                .select(\.id)
                .fetchAll(db)
        }
        #expect(ids == [120, 130, 140, 150])
    }

    @Test(arguments: [
        (0.0, CompassPoint.north), (22.4, .north), (22.6, .northeast), (90, .east), (337.4, .northwest), (337.6, .north),
        (350, .north), (-10, .north), (-90, .west), (720 + 180, .south),
    ])
    func aCompassPointComesFromAnyBearing(bearing: Double, expected: CompassPoint) {
        #expect(CompassPoint(bearing: bearing) == expected)
    }

    @Test func aCompassPointHasItsBearing() {
        #expect(CompassPoint.allCases.map(\.bearing) == [0, 45, 90, 135, 180, 225, 270, 315])
        #expect(CompassPoint.allCases.map { CompassPoint(bearing: $0.bearing) } == CompassPoint.allCases)
        #expect(CompassPoint(bearing: .nan) == nil)
        #expect(CompassPoint(bearing: .infinity) == nil)
    }
}
