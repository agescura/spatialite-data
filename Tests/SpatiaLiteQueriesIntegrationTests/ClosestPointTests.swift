import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData
import Testing

@Table private struct Trail: Identifiable {
    let id: Int
    var path: Geometry<LineString>
}

struct ClosestPointTests {
    let database: any DatabaseWriter

    init() throws {
        var configuration = Configuration()
        configuration.installSpatiaLite()
        database = try DatabaseQueue(configuration: configuration)
        try database.writeWithoutTransaction { db in
            try db.execute(sql: "SELECT InitSpatialMetaData(1)")
        }
    }

    let place = Geometry<Point>(Coordinate(latitude: 41.387, longitude: 2.17))

    @Test func measuresToTheClosestPointOfALine() throws {
        let street = Geometry<LineString>([
            Coordinate(latitude: 41.38, longitude: 2.165),
            Coordinate(latitude: 41.4, longitude: 2.19),
        ])

        let (closest, distance, distanceFromThePlace) = try #require(
            try database.read { db in
                try Select(
                    street.closestPoint(to: place).asGeometry(),
                    street.distance(to: place),
                    place.distance(to: street)
                )
                .fetchOne(db)
            }
        )

        let coordinate = try #require(closest).coordinates
        #expect(abs(coordinate.latitude - 41.38559) < 0.000001)
        #expect(abs(coordinate.longitude - 2.171988) < 0.000001)
        #expect(abs(distance - 228.381) < 0.001)
        #expect(distanceFromThePlace == distance)
    }

    @Test(arguments: [0, 41.387, -33.45, 60, 78])
    func noPointOfTheLineIsCloser(latitude: Double) throws {
        let place = Geometry<Point>(Coordinate(latitude: latitude, longitude: 2.17))
        let start = Coordinate(latitude: latitude - 0.007, longitude: 2.165)
        let end = Coordinate(latitude: latitude + 0.013, longitude: 2.19)
        let samples = 2_000

        let (distance, closestSample) = try database.read { db in
            let distances = try (0...samples).compactMap { index in
                let fraction = Double(index) / Double(samples)
                let sample = Coordinate(
                    latitude: start.latitude + (end.latitude - start.latitude) * fraction,
                    longitude: start.longitude + (end.longitude - start.longitude) * fraction
                )
                return try #sql("SELECT \(Geometry<Point>(sample).distance(to: place))", as: Double.self).fetchOne(db)
            }
            let line = Geometry<LineString>([start, end])
            return (
                try #require(try #sql("SELECT \(line.distance(to: place))", as: Double.self).fetchOne(db)),
                try #require(distances.min())
            )
        }

        #expect(abs(distance / closestSample - 1) < 0.0001)
    }

    // The typed query does not use ST_ClosestPoint with a line, because it is slow.
    @Test func theClosestPointOfALineIsTheOneOfSpatiaLite() throws {
        // One of the trails has no length, and others stop in the same place or cross themselves.
        let trails = (1...60).map { id in
            Trail(
                id: id,
                path: Geometry((0...(1 + id % 9)).map { step in
                    let step = id == 60 ? 0 : step - step % (1 + id % 2)
                    return Coordinate(
                        latitude: 41.3 + Double((id * 37 + step * 53) % 101) / 500,
                        longitude: 2.1 + Double((id * 71 + step * 29) % 97) / 500
                    )
                })
            )
        }
        try database.write { db in
            try db.execute(sql: "CREATE TABLE trails (id INTEGER PRIMARY KEY NOT NULL)")
            _ = try Trail.addGeometryColumn(\.path).fetchOne(db)
            try Trail.insert { trails }.execute(db)
        }
        try expectSameRows(
            Trail.order(by: \.id).select {
                let closest = $0.path.closestPoint(to: place)
                return ($0.path.distance(to: place), closest.distance(to: place), closest.wkt())
            },
            """
            SELECT ST_Distance(closest, place, 1), ST_Distance(closest, place, 1), AsText(closest) FROM (
                SELECT id, place, ScaleCoords(
                    ST_ClosestPoint(ScaleCoords(path, scale, 1), ScaleCoords(place, scale, 1)), 1 / scale, 1
                ) AS closest
                FROM trails, (
                    SELECT
                        MakePoint(2.17, 41.387, 4326) AS place,
                        cos(radians(41.387)) * (1 + 0.00673949674 * pow(cos(radians(41.387)), 2)) AS scale
                )
            )
            ORDER BY id
            """,
            in: database
        )
        let distances = try database.read { try Trail.select { $0.path.distance(to: place) }.fetchAll($0) }
        #expect(distances.allSatisfy { $0 > 0 })
    }

    // What cannot be projected has infinite coordinates. The closest point is in the part that does not.
    @Test(arguments: ["2 41, 1e999 42", "2 41, -1e999 42", "2 41, 3 1e999", "2 41, 3 -1e999"])
    func noInfiniteCoordinateIsTheClosest(points: String) throws {
        let line = #sql("GeomFromText('LINESTRING(\(raw: points))', 4326)", as: Geometry<LineString>.self)
        let closest = try database.read { try Select(line.closestPoint(to: place).wkt()).fetchOne($0) ?? nil }
        #expect(closest == "POINT(2 41)")
    }

    @Test func choosesTheClosestOfManyPointsInMeters() throws {
        let east = Coordinate(latitude: 41.387, longitude: 2.18)
        let north = Coordinate(latitude: 41.3955, longitude: 2.17)

        let (closest, distance) = try #require(
            try database.read { db in
                let places = Geometry<MultiPoint>([north, east])
                return try Select(places.closestPoint(to: place).asGeometry(), places.distance(to: place)).fetchOne(db)
            }
        )

        let longitude = try #require(closest).coordinates.longitude
        #expect(abs(longitude - east.longitude) < 0.000001)
        #expect(abs(distance - 836.411) < 0.001)
    }

    @Test func aPointOnAShapeIsItsOwnClosestPoint() throws {
        let street = Geometry<LineString>([
            Coordinate(latitude: 41.387, longitude: 2.16),
            Coordinate(latitude: 41.387, longitude: 2.18),
        ])
        let block = Geometry<Polygon>([[
            Coordinate(latitude: 41.38, longitude: 2.16),
            Coordinate(latitude: 41.38, longitude: 2.18),
            Coordinate(latitude: 41.39, longitude: 2.18),
            Coordinate(latitude: 41.39, longitude: 2.16),
            Coordinate(latitude: 41.38, longitude: 2.16),
        ]])

        let (onTheStreet, toTheStreet, insideTheBlock, toTheBlock) = try #require(
            try database.read { db in
                try Select(
                    street.closestPoint(to: place).asGeometry(),
                    street.distance(to: place),
                    block.closestPoint(to: place).asGeometry(),
                    block.distance(to: place)
                )
                .fetchOne(db)
            }
        )

        #expect(onTheStreet == place)
        #expect(toTheStreet == 0)
        #expect(insideTheBlock == place)
        #expect(toTheBlock == 0)
    }

    @Test func thereIsNoDistanceToAMissingLine() throws {
        let street: Geometry<LineString>? = nil

        let distance = try database.read { db in
            try #sql("SELECT \(street.distance(to: place))", as: Double?.self).fetchOne(db) ?? nil
        }

        #expect(distance == nil)
    }
}
