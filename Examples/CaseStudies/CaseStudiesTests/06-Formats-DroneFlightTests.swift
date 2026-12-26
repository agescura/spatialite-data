import SpatiaLiteQueries
import SQLiteData
import Testing

@testable import CaseStudies

struct DroneFlightTests {
    @Test(arguments: [
        (45.0, ["School", "Market", "Hotel", "Radio station"]),
        (50, ["Market", "Hotel", "Radio station"]),
        (60, ["Hotel", "Radio station"]),
        (90, ["Radio station"]),
        // The antenna of the hospital is higher, but it is far away.
        (100, []),
    ])
    func findsWhatIsAsHighAsTheDrone(elevation: Double, names: [String]) throws {
        let buildings = try obstacles().filter { $0.isInTheWay(at: elevation) }
        #expect(buildings.map(\.name) == names)
    }

    @Test func readsEachRoofAndEachAntenna() throws {
        let hotel = try #require(try obstacles().first { $0.name == "Hotel" })
        #expect(hotel.roofs.parts.map(\.highest) == [52, 78])
        #expect(hotel.antennas?.parts.map(\.coordinates.elevation) == [84, 82])
        let market = try #require(try obstacles().first { $0.name == "Market" })
        #expect(market.roofs.coordinates.map { $0.joined().map(\.elevation) } == [[46, 46, 58, 58, 46], [58, 58, 46, 46, 58]])
        #expect(market.antennas == nil)
    }

    @Test func isWhatThePlainSQLSays() throws {
        try withDatabase { db in
            let buildings = try Building.obstacles(along: Building.flight).fetchAll(db)
            let plain = try #sql(
                """
                SELECT ST_Distance(ST_Transform(CastToXY(roofs), 32631), ST_Transform(\(Building.flight), 32631)),
                    ST_NumGeometries(roofs), ST_NumGeometries(antennas), AsText(roofs) LIKE 'MULTIPOLYGON Z%',
                    (SELECT max(ST_MaxZ(shape)) FROM (SELECT roofs AS shape UNION ALL SELECT antennas))
                FROM buildings ORDER BY id
                """,
                as: (Double, Int, Int?, Bool, Double).self
            )
            .fetchAll(db)
            #expect(buildings.count == 5 && plain.count == 5)
            for (building, (meters, roofs, antennas, hasElevation, highest)) in zip(buildings, plain) {
                // UTM is a flat map, where Barcelona is 0.04% smaller.
                #expect(abs(building.meters / meters - 1) < 0.001)
                #expect(building.roofs.parts.count == roofs)
                #expect(building.antennas?.parts.count == antennas)
                #expect(hasElevation)
                #expect(building.highest == highest)
            }
        }
    }

    @Test func generatesTheSQLInTheComment() {
        let query = Building.obstacles(along: Building.flight).query.debugDescription
        let distance = Building.columns.roofs.distance(to: Building.flight).queryFragment.debugDescription
        #expect(distance.contains("ST_ShortestLine("))
        #expect(
            query.replacing(distance, with: "distance") == """
                SELECT "buildings"."id" AS "id", "buildings"."name" AS "name", \
                "buildings"."roofs" AS "roofs", "buildings"."antennas" AS "antennas", distance AS "meters", \
                max(ST_MaxZ("buildings"."roofs"), ifnull(ST_MaxZ("buildings"."antennas"), 0)) AS "highest"
                FROM "buildings"
                ORDER BY "buildings"."id"
                """
        )
    }

    private func obstacles() throws -> [Obstacle] {
        try withDatabase { try Building.obstacles(along: Building.flight).fetchAll($0) }
    }
}
