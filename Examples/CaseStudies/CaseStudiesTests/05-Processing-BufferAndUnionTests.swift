import SpatiaLiteQueries
import SQLiteData
import Testing

@testable import CaseStudies

struct BufferAndUnionTests {
    @Test(
        arguments: [
            (Set([1]), 100.0, 1, 457_905.0),
            (Set([1, 3]), 100, 2, 949_661.9),
            (Set([1, 2, 3]), 100, 3, 1_547_285.1),
            (Set([1, 3]), 250, 1, 2_511_608.7),
            (Set([1, 2, 3]), 250, 2, 4_123_422.6),
        ]
    )
    func mergesTheRoutes(ids: Set<Route.ID>, meters: Double, pieces: Int, squareMeters: Double) throws {
        try withDatabase { db in
            let area = try #require(try Route.walkedArea(ids: ids, meters: meters).fetchOne(db))
            #expect(area.covered?.coordinates.count == pieces)
            #expect(abs(try #require(area.squareMeters) - squareMeters) < 1)
        }
    }

    @Test func countsWhatTwoRoutesShareOnlyOnce() throws {
        try withDatabase { db in
            func squareMeters(_ ids: Set<Route.ID>, meters: Double) throws -> Double {
                try #require(try Route.walkedArea(ids: ids, meters: meters).fetchOne(db)?.squareMeters)
            }
            let apart = try squareMeters([1], meters: 100) + squareMeters([3], meters: 100)
            #expect(abs(try squareMeters([1, 3], meters: 100) - apart) < 1)
            let overlapping = try squareMeters([1], meters: 250) + squareMeters([3], meters: 250)
            #expect(try squareMeters([1, 3], meters: 250) < overlapping - 80_000)
        }
    }

    @Test func thereIsNoAreaWithoutRoutes() throws {
        try withDatabase { db in
            let area = try Route.walkedArea(ids: [], meters: 100).fetchOne(db)
            #expect(area == WalkedArea())
        }
    }

    @Test func thereIsNothingInsideAStraightLine() throws {
        try withDatabase { db in
            let line = try #require(try Route.walkedArea(ids: [1], meters: 100).fetchOne(db))
            #expect(line.covered != nil)
            #expect(line.outline == nil)
            let lines = try #require(try Route.walkedArea(ids: [1, 2, 3], meters: 100).fetchOne(db))
            #expect(lines.outline?.coordinates.count == 1)
        }
    }

    @Test func generatesTheSQLInTheComment() {
        let buffer = """
            (SELECT CASE WHEN MbrMaxX("g1") < 1e999 THEN ST_Buffer("g1", 100.0) END \
            FROM (SELECT ST_Transform("routes"."path", 32631) AS "g1"))
            """
        #expect(
            Route.walkedArea(ids: [3, 1], meters: 100).query.debugDescription == """
                SELECT \
                ST_Transform(ST_Union(\(buffer)), 4326) AS "covered", \
                ST_Area(ST_Union(\(buffer))) AS "squareMeters", \
                ConcaveHull(ST_DissolvePoints(ST_Collect("routes"."path")), 10.0) AS "outline"
                FROM "routes"
                WHERE (("routes"."id") IN ((1), (3)))
                """
        )
    }
}
