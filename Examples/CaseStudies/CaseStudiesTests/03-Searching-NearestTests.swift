import Dependencies
import SpatiaLiteQueries
import SQLiteData
import Testing

@testable import CaseStudies

struct NearestTests {
    @Test(
        arguments: [
            (.catalunya, 1, [1]),
            (.catalunya, 3, [1, 4, 2]),
            (.catalunya, 5, [1, 4, 2, 3, 5]),
            (.sagradaFamilia, 3, [6, 7, 8]),
            (.sagradaFamilia, 5, [6, 7, 8, 5, 4]),
        ] as [(Center, Int, [Int])]
    )
    func closestFirst(center: Center, limit: Int, ids: [Int]) throws {
        let places = try nearest(limit, to: center.coordinate)
        #expect(places.map(\.id) == ids)
    }

    @Test func choosesByMetersAndNotByDegrees() throws {
        let places = try nearest(4, to: Center.catalunya.coordinate)
        #expect(places.last?.name == "Catedral")
    }

    @Test func nothingInsideTheRadius() throws {
        let places = try nearest(3, to: Coordinate(latitude: 40.4169, longitude: -3.7035))
        #expect(places.isEmpty)
    }

    @Test func generatesTheSQLInTheComment() {
        let query = Place.nearest(3, to: Center.catalunya.coordinate).query
        #expect(
            query.debugDescription == """
                SELECT "places"."id" AS "id", "places"."name" AS "name", \
                ST_Distance("places"."location", MakePoint(2.17, 41.387, 4326), 1) AS "distance"
                FROM "places"
                WHERE ((("places"."rowid" IN (\
                SELECT "fid" FROM "KNN2" \
                WHERE "f_table_name" = 'places' AND "f_geometry_column" = 'location' \
                AND "ref_geometry" = MakePoint(2.17, 41.387, 4326) \
                AND "radius" = 0.06027032455902142 AND "max_items" = 3\
                ) AND "places"."rowid" IS NOT NULL)) AND (\
                PtDistWithin("places"."location", MakePoint(2.17, 41.387, 4326), 5000.0, 1)\
                ))
                ORDER BY ST_Distance("places"."location", MakePoint(2.17, 41.387, 4326), 1)
                """
        )
    }

    private func nearest(_ limit: Int, to center: Coordinate) throws -> [NearestPlace] {
        try withDependencies {
            try $0.bootstrapDatabase()
        } operation: {
            @Dependency(\.defaultDatabase) var database
            return try database.read { db in
                try Place.nearest(limit, to: center).fetchAll(db)
            }
        }
    }
}
