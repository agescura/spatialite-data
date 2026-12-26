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
            #expect(abs(try #require(district.stored) - projected) < 1)
            #expect(abs(district.squareMeters - inSwift) < 1)
        }
    }

    // 6933 is the EPSG code of a projection that keeps the areas.
    @Test func measuresOnTheEllipsoidAsThePlainSQL() throws {
        try withDatabase { db in
            let areas = try District.areas.fetchAll(db)
            let plain = try #sql(
                "SELECT ST_Area(ST_Transform(boundary, 6933)) FROM districts ORDER BY id", as: Double.self
            )
            .fetchAll(db)
            #expect(areas.count == 3 && plain.count == 3)
            for (district, area) in zip(areas, plain) {
                let ellipsoid = try #require(district.ellipsoid)
                #expect(abs(ellipsoid - area) < 0.01)
                // UTM is a flat map, so it is a little wrong.
                #expect(0.000_1..<0.003 ~= abs(try #require(district.projected) / ellipsoid - 1))
            }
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
                ST_Area(ST_Transform("districts"."boundary", 4326, NULL, 'EPSG:4326', \
                '+proj=cea +ellps=WGS84 +units=m')) AS "ellipsoid", \
                ST_Area(ST_Transform("districts"."boundary", 32631)) AS "projected", \
                ST_Area("projectedDistricts"."boundary") AS "stored", \
                ST_Area("districts"."boundary") AS "degrees"
                FROM "districts"
                JOIN "projectedDistricts" ON ("districts"."id") = ("projectedDistricts"."id")
                ORDER BY "districts"."id"
                """
        )
    }
}
