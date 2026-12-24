import Foundation
import GRDB
import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData
import Testing

@Table private struct Spot: Identifiable {
    let id: Int
    var location: Geometry<Point>?
}

@Table private struct Walk: Identifiable {
    let id: Int
    var path: Geometry<LineString>?
}

@Table private struct Garden: Identifiable {
    let id: Int
    var boundary: Geometry<Polygon>
}

private enum Other: AliasName {}

@Suite struct RouteSearchTests {
    private let database: any DatabaseWriter

    init() throws {
        var configuration = Configuration()
        configuration.installSpatiaLite()
        database = try DatabaseQueue(configuration: configuration)
        try database.write { db in
            try db.initializeSpatialMetadata(.wgs84)
            for table in ["spots", "walks", "gardens"] {
                try db.execute(sql: "CREATE TABLE \(table) (id INTEGER PRIMARY KEY NOT NULL)")
            }
            _ = try Spot.addGeometryColumn(\.location).fetchOne(db)
            _ = try Spot.createSpatialIndex(\.location).fetchOne(db)
            _ = try Walk.addGeometryColumn(\.path).fetchOne(db)
            _ = try Walk.createSpatialIndex(\.path).fetchOne(db)
            _ = try Garden.addGeometryColumn(\.boundary).fetchOne(db)
            _ = try Garden.createSpatialIndex(\.boundary).fetchOne(db)
            // A row without a geometry is not near anything.
            try Spot.insert { Spot(id: 1, location: nil) }.execute(db)
            try Walk.insert { Walk(id: 1, path: nil) }.execute(db)
        }
    }

    // The plain SQL measures every row of the table, and the typed query only the ones that it finds in the index.
    @Test(arguments: [0, 41.387, -78, 89.9, 89.999_5], [0.5, 100, 2_000])
    func findsWhatIsNearARoute(latitude: Double, meters: Double) throws {
        let start = Coordinate(latitude: latitude, longitude: 2.1)
        try insertRows(around: start)
        let route = Geometry<LineString>(winding(from: start, count: 700))
        let distance = "ST_Distance(ST_Transform(%, \(zone(start))), ST_Transform(\(plain(route)), \(zone(start))))"

        try expectSameRows(
            Spot.where { $0.location.isWithin(meters: meters, of: route) }.order(by: \.id).select(\.id),
            "SELECT id FROM spots WHERE \(distance.replacing("%", with: "location")) <= \(meters) ORDER BY id",
            in: database
        )
        try expectSameRows(
            Walk.where { $0.path.isWithin(meters: meters, of: route) }.order(by: \.id).select(\.id),
            "SELECT id FROM walks WHERE \(distance.replacing("%", with: "path")) <= \(meters) ORDER BY id",
            in: database
        )
    }

    @Test func whatIsInsideAnAreaIsNearIt() throws {
        let center = Coordinate(latitude: 41.387, longitude: 2.1)
        try insertRows(around: center)
        let park = Geometry<Polygon>([[
            Coordinate(latitude: 41.387, longitude: 2.1), Coordinate(latitude: 41.387, longitude: 2.13),
            Coordinate(latitude: 41.4, longitude: 2.13), Coordinate(latitude: 41.4, longitude: 2.1),
        ]])
        let plainPark = "GeomFromText('POLYGON((2.1 41.387, 2.13 41.387, 2.13 41.4, 2.1 41.4, 2.1 41.387))', 4326)"

        try expectSameRows(
            Spot.where { $0.location.isWithin(meters: 100, of: park) }.order(by: \.id).select(\.id),
            """
            SELECT id FROM spots
            WHERE ST_Distance(ST_Transform(location, 32631), ST_Transform(\(plainPark), 32631)) <= 100 ORDER BY id
            """,
            in: database
        )
    }

    // The coordinates of the route jump from 180° to -180°.
    @Test(arguments: [0, -16.8, 78])
    func aRouteCanCrossThe180Meridian(latitude: Double) throws {
        let west = Coordinate(latitude: latitude, longitude: 179.98)
        let east = Coordinate(latitude: latitude + 0.01, longitude: -179.98)
        try insertRows(around: Coordinate(latitude: latitude, longitude: 179.95))
        let route = Geometry<LineString>([west, east])

        for (route, plainRoute) in [
            (route, plain(route)),
            (Geometry([east, west]), plain(route)),
            (Geometry([west, Coordinate(latitude: latitude, longitude: 179.999)]), "MakeLine(MakePoint(179.98, \(latitude), 4326), MakePoint(179.999, \(latitude), 4326))"),
        ] {
            try expectSameRows(
                Spot.where { $0.location.isWithin(meters: 500, of: route) }.order(by: \.id).select(\.id),
                """
                SELECT id FROM spots
                WHERE ST_Distance(ST_Transform(location, \(zone(west))), ST_Transform(\(plainRoute), \(zone(west)))) <= 500
                ORDER BY id
                """,
                in: database
            )
        }
    }

    @Test(arguments: [0, 41.387, -78, 89.9, 89.999_5], [2.1, 179.95])
    func findsWhatIsNearEachRowOfAnotherTable(latitude: Double, longitude: Double) throws {
        let center = Coordinate(latitude: latitude, longitude: longitude)
        try insertRows(around: center)
        try database.write { db in
            let overTheMeridian = [179.99, -179.99].map { Coordinate(latitude: latitude, longitude: $0) }
            try Walk.insert { Walk(id: 2, path: Geometry(overTheMeridian)) }.execute(db)
        }
        let utm = SRID.utm(around: center)

        try expectSameRows(
            Walk
                .join(Spot.all) { walks, spots in spots.location.isWithin(meters: 150, of: walks.path, in: utm) }
                .order { walks, spots in (walks.id, spots.id) }
                .select { walks, spots in (walks.id, spots.id) },
            """
            SELECT walks.id, spots.id FROM walks JOIN spots
            ON ST_Distance(ST_Transform(location, \(zone(center))), ST_Transform(path, \(zone(center)))) <= 150
            ORDER BY walks.id, spots.id
            """,
            in: database
        )
    }

    // Quito cannot be projected to the zone of Barcelona, and then the distance is infinite, or 0.
    @Test func aFlightThatCannotBeProjectedIsNotNearTheRoute() throws {
        let paris = Coordinate(latitude: 48.86, longitude: 2.35)
        let dakar = Coordinate(latitude: 14.67, longitude: -17.07)
        let quito = Coordinate(latitude: -0.13, longitude: -78.36)
        let barcelona = Coordinate(latitude: 41.387, longitude: 2.17)
        let route = Geometry<LineString>([barcelona, Coordinate(latitude: 41.4, longitude: 2.19)])
        try database.write { db in
            try Walk.insert {
                Walk(id: 2, path: Geometry([paris, dakar, quito]))
                Walk(id: 3, path: Geometry([paris, barcelona]))
                Walk(id: 4, path: route)
            }
            .execute(db)
        }

        let (nearTheRoute, nearEachOther) = try database.read { db in
            let isNear = Walk.where { $0.path.isWithin(meters: 5_000, of: route) }.order(by: \.id).select(\.id)
            let pairs = Walk
                .where { $0.id.eq(4) }
                .join(Walk.as(Other.self).all) { walks, others in
                    others.path.isWithin(meters: 5_000, of: walks.path, in: SRID.utm(around: barcelona))
                }
                .order { _, others in others.id }
                .select { _, others in others.id }
            return try (isNear.fetchAll(db), pairs.fetchAll(db))
        }

        #expect(nearTheRoute == [3, 4])
        #expect(nearEachOther == [3, 4])
    }

    @Test func anEmptyRouteThrows() throws {
        let error = #expect(throws: (any Error).self) {
            try database.read { db in
                try Spot.where { $0.location.isWithin(meters: 100, of: Geometry<LineString>([])) }.fetchAll(db)
            }
        }
        #expect("\(try #require(error))".contains("empty"))
    }

    /// Points in a spiral, and short lines, at both sides of a route that starts in the center.
    private func insertRows(around center: Coordinate) throws {
        let shorter = max(cos(center.latitude * .pi / 180), 0.000_1)
        func moved(_ angle: Double, _ degrees: Double) -> Coordinate {
            let longitude = center.longitude + cos(angle) * degrees / shorter
            return Coordinate(
                latitude: min(max(center.latitude + sin(angle) * degrees, -90), 90),
                longitude: longitude - 360 * ((longitude + 180) / 360).rounded(.down)
            )
        }
        try database.write { db in
            try Spot.insert {
                for index in 0..<300 {
                    Spot(id: 100 + index, location: Geometry(moved(Double(index) * 2.4, Double(index) * 0.000_2)))
                }
            }
            .execute(db)
            try Walk.insert {
                for index in 0..<30 {
                    let start = moved(Double(index) * 2.4, Double(index) * 0.001_8)
                    let end = Coordinate(latitude: start.latitude - 0.000_5, longitude: start.longitude)
                    Walk(id: 100 + index, path: Geometry([start, end]))
                }
            }
            .execute(db)
        }
    }

    private func winding(from start: Coordinate, count: Int) -> [Coordinate] {
        let shorter = max(cos(start.latitude * .pi / 180), 0.000_1)
        return (0..<count).map { index in
            let turn = sin(Double(index) / 40) * 0.004
            return Coordinate(
                latitude: min(max(start.latitude + Double(index) * 0.000_03 + turn, -90), 90),
                longitude: start.longitude + (Double(index) * 0.000_06 - turn) / shorter
            )
        }
    }

    private func zone(_ coordinate: Coordinate) -> Int {
        SRID.utm(around: coordinate).rawValue
    }

    private func plain(_ route: Geometry<LineString>) -> String {
        let points = route.coordinates.map { "\($0.longitude) \($0.latitude)" }.joined(separator: ", ")
        return "GeomFromText('LINESTRING(\(points))', 4326)"
    }
}
