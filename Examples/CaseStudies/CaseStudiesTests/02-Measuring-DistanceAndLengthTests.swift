import Dependencies
import SQLiteData
import Testing

@testable import CaseStudies

struct DistanceAndLengthTests {
    @Test(
        arguments: [
            ("Avinguda del Paral·lel", 2_133.2, 2_133.2),
            ("Avinguda Meridiana", 2_832.1, 2_832.1),
            ("La Rambla and the port", 2_320.2, 1_408.6),
        ]
    )
    func measuresInMeters(name: String, length: Double, distance: Double) throws {
        let route = try #require(try measurements().first { $0.name == name })
        #expect(abs(route.length - length) < 1)
        #expect(abs(route.distance - distance) < 1)
    }

    @Test func theSameDegreesAreNotTheSameMeters() throws {
        let routes = try measurements()
        let parallel = try #require(routes.first { $0.name == "Avinguda del Paral·lel" })
        let meridian = try #require(routes.first { $0.name == "Avinguda Meridiana" })
        #expect(abs(parallel.degrees - meridian.degrees) < 1e-9)
        #expect(meridian.length - parallel.length > 690)
    }

    @Test func generatesTheSQLInTheComment() {
        #expect(
            Route.measurements.query.debugDescription == """
                SELECT "routes"."id" AS "id", "routes"."name" AS "name", \
                ST_Length("routes"."path", 1) AS "length", \
                ST_Length("routes"."path") AS "degrees", \
                ST_Distance(ST_StartPoint("routes"."path"), ST_EndPoint("routes"."path"), 1) \
                AS "distance"
                FROM "routes"
                ORDER BY "routes"."id"
                """
        )
    }

    private func measurements() throws -> [RouteMeasurement] {
        try withDependencies {
            try $0.bootstrapDatabase()
        } operation: {
            @Dependency(\.defaultDatabase) var database
            return try database.read { db in
                try Route.measurements.fetchAll(db)
            }
        }
    }
}
