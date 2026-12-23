import Dependencies
import SpatiaLiteQueries
import SQLiteData
import Testing

@testable import CaseStudies

struct AreaAndProjectionTests {
    @Test(
        arguments: [
            ("Ciutat Vella", 3_552_627.0, 3_550_151.5),
            ("Eixample", 6_992_902.7, 6_988_110.2),
            ("Gràcia", 3_570_574.5, 3_568_097.2),
        ]
    )
    func measuresInSquareMeters(name: String, projected: Double, inSwift: Double) throws {
        try withDatabase { db in
            let district = try #require(try District.areas.fetchAll(db).first { $0.name == name })
            #expect(abs(try #require(district.projected) - projected) < 1)
            #expect(abs(district.stored - projected) < 1)
            #expect(abs(district.squareMeters - inSwift) < 1)
        }
    }

    @Test func storesTheBoundaryInMeters() throws {
        try withDatabase { db in
            let district = try #require(try ProjectedDistrict.find(1).fetchOne(db))
            let corner = try #require(district.boundary.coordinates.first?.first)
            #expect(abs(corner.longitude - 430_102.0) < 1)
            #expect(abs(corner.latitude - 4_581_889.8) < 1)
        }
    }

    @Test func readingInAnotherSystemThrows() throws {
        try withDatabase { db in
            #expect(throws: GeometryDecodingError.unexpectedSRID(25831)) {
                try ProjectedDistrict
                    .select { #sql("\($0.boundary)", as: Geometry<SpatiaLiteQueries.Polygon>.self) }
                    .fetchAll(db)
            }
        }
    }

    @Test func generatesTheSQLInTheComments() {
        #expect(
            ProjectedDistrict.copyDistricts.query.debugDescription == """
                INSERT INTO "projectedDistricts"
                ("id", "boundary")
                SELECT "districts"."id", ST_Transform("districts"."boundary", 25831)
                FROM "districts"
                """
        )
        #expect(
            District.areas.query.debugDescription == """
                SELECT "districts"."id" AS "id", "districts"."name" AS "name", \
                "districts"."boundary" AS "boundary", \
                ST_Area(ST_Transform("districts"."boundary", 32631)) AS "projected", \
                ST_Area("projectedDistricts"."boundary") AS "stored", \
                ST_Area("districts"."boundary") AS "degrees"
                FROM "districts"
                JOIN "projectedDistricts" ON ("districts"."id") = ("projectedDistricts"."id")
                ORDER BY "districts"."id"
                """
        )
    }

    private func withDatabase(_ operation: (Database) throws -> Void) throws {
        try withDependencies {
            try $0.bootstrapDatabase()
        } operation: {
            @Dependency(\.defaultDatabase) var database
            try database.read(operation)
        }
    }
}
