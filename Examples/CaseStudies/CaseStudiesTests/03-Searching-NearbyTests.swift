import Dependencies
import SQLiteData
import Testing

@testable import CaseStudies

struct NearbyTests {
    @Test(
        arguments: [
            (250.0, ["Plaça de Catalunya"]),
            (500, ["Plaça de Catalunya", "Palau de la Música"]),
            (
                1_000,
                [
                    "Plaça de Catalunya", "Palau de la Música", "La Boqueria", "Catedral",
                    "Casa Batlló",
                ]
            ),
        ] as [(Double, Set<String>)]
    )
    func placesInsideTheRadius(meters: Double, names: Set<String>) throws {
        let places = try nearby(.catalunya, meters: meters)
        #expect(Set(places.map(\.name)) == names)
    }

    @Test func closestFirst() throws {
        let distances = try nearby(.catalunya, meters: 1_000).map(\.distance)
        #expect(distances == distances.sorted())
        #expect(distances.first == 0)
    }

    @Test func generatesTheSQLInTheComment() {
        let query = Place.nearby(Center.catalunya.coordinate, meters: 500).query
        #expect(
            query.debugDescription == """
                SELECT "places"."id" AS "id", "places"."name" AS "name", \
                ST_Distance("places"."location", MakePoint(2.17, 41.387, 4326), 1) AS "distance"
                FROM "places"
                WHERE ((("places"."rowid" IN (\
                SELECT "rowid" FROM "SpatialIndex" \
                WHERE "f_table_name" = 'places' AND "f_geometry_column" = 'location' \
                AND "search_frame" = BuildCircleMbr(2.17, 41.387, 0.006027031974909526, 4326)\
                ) AND "places"."rowid" IS NOT NULL)) AND (\
                PtDistWithin("places"."location", MakePoint(2.17, 41.387, 4326), 500.0, 1)\
                ))
                ORDER BY ST_Distance("places"."location", MakePoint(2.17, 41.387, 4326), 1)
                """
        )
    }

    private func nearby(_ center: Center, meters: Double) throws -> [NearbyPlace] {
        try withDependencies {
            try $0.bootstrapDatabase()
        } operation: {
            @Dependency(\.defaultDatabase) var database
            return try database.read { db in
                try Place.nearby(center.coordinate, meters: meters).fetchAll(db)
            }
        }
    }
}
