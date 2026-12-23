import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData
import Testing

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
