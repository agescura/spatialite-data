import Dependencies
import SpatiaLiteQueries
import SQLiteData
import Testing

@testable import CaseStudies

struct ClippingTests {
    @Test func cutsARouteInTwo() throws {
        try withDatabase { db in
            let clipped = try #require(try Route.clipped(id: 1, by: 1).fetchOne(db))
            #expect(abs(try #require(clipped.metersInside) - 233.0) < 0.1)
            #expect(abs(try #require(clipped.metersOutside) - 1900.2) < 0.1)
            let inside = try #require(clipped.inside?.coordinates.first)
            let outside = try #require(clipped.outside?.coordinates.first)
            #expect(outside.last == inside.first)
        }
    }

    @Test func aRouteInsideTheDistrictHasNothingOutside() throws {
        try withDatabase { db in
            let route = try #require(try Route.find(3).fetchOne(db))
            let clipped = try #require(try Route.clipped(id: 3, by: 1).fetchOne(db))
            #expect(clipped.inside?.coordinates == [route.path.coordinates])
            #expect(clipped.metersInside == clipped.total)
            #expect(clipped.outside == nil)
            #expect(clipped.metersOutside == nil)
        }
    }

    @Test func touchingTheDistrictIsNotBeingInside() throws {
        try withDatabase { db in
            let touching = try #require(try Route.clipped(id: 3, by: 2).fetchOne(db))
            #expect(touching.inside == nil)
            #expect(touching.metersInside == 0)
            #expect(touching.metersOutside == touching.total)
            let apart = try #require(try Route.clipped(id: 3, by: 3).fetchOne(db))
            #expect(apart.inside == nil)
            #expect(apart.metersInside == nil)
            #expect(apart.metersOutside == apart.total)
        }
    }

    @Test(arguments: [1, 2, 3], [1, 2, 3])
    func insideAndOutsideMakeTheWholeRoute(routeID: Route.ID, districtID: District.ID) throws {
        try withDatabase { db in
            let clipped = try #require(try Route.clipped(id: routeID, by: districtID).fetchOne(db))
            let sum = (clipped.metersInside ?? 0) + (clipped.metersOutside ?? 0)
            #expect(abs(sum - clipped.total) < 0.01)
        }
    }

    @Test func generatesTheSQLInTheComment() {
        #expect(
            Route.clipped(id: 1, by: 1).query.debugDescription == """
                SELECT "districts"."boundary" AS "boundary", \
                ST_CollectionExtract(ST_Intersection("routes"."path", "districts"."boundary"), 2) AS "inside", \
                ST_Difference("routes"."path", "districts"."boundary") AS "outside", \
                ST_Length("routes"."path", 1) AS "total", \
                CASE WHEN ST_CoveredBy("routes"."path", "districts"."boundary") = 1 \
                THEN ST_Length("routes"."path", 1) \
                ELSE ST_Length(ST_Intersection("routes"."path", "districts"."boundary"), 1) \
                END AS "metersInside", \
                ST_Length(ST_Difference("routes"."path", "districts"."boundary"), 1) AS "metersOutside"
                FROM "routes"
                JOIN "districts" ON ("districts"."id") = (1)
                WHERE (("routes"."id") = (1))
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
