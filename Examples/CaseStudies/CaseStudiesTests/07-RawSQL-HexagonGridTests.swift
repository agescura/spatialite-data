import SpatiaLiteQueries
import SQLiteData
import Testing

@testable import CaseStudies

struct HexagonGridTests {
    @Test(arguments: [(150.0, 83, 18), (250, 38, 41), (500, 17, 125)])
    func countsThePhotosOfEachHexagon(side: Double, count: Int, maximum: Int) throws {
        try withDatabase { db in
            let hexagons = try Photo.hexagons(side: side).fetchAll(db)
            #expect(hexagons.count == count)
            #expect(hexagons.map(\.photosCount).max() == maximum)
            #expect(hexagons.map(\.photosCount).reduce(0, +) == 600)
        }
    }

    @Test func theHexagonsHaveTheRightSize() throws {
        try withDatabase { db in
            for hexagon in try Photo.hexagons(side: 250).fetchAll(db) {
                let ring = try #require(hexagon.boundary.coordinates.first)
                #expect(ring.count == 7)

                // The area of a hexagon is 3√3/2 × side².
                let projected = hexagon.boundary.transform(
                    to: SRID.utm(around: Center.catalunya.coordinate)
                )
                let area = try #sql("SELECT \(projected.area())", as: Double.self).fetchOne(db) ?? 0
                #expect(abs(area - 162_380) < 1)
            }
        }
    }

    @Test func theNumberIsInsideItsHexagon() throws {
        try withDatabase { db in
            for hexagon in try Photo.hexagons(side: 500).fetchAll(db) {
                let isInside = try #sql(
                    "SELECT ST_Contains(\(hexagon.boundary), \(hexagon.center))",
                    as: Bool.self
                )
                .fetchOne(db)
                #expect(isInside == true)
            }
        }
    }

    @Test func generatesTheSQLInTheComment() {
        #expect(
            Photo.hexagons(side: 250).query.debugDescription == """
                WITH "grid" AS (
                  SELECT ST_HexagonalGrid(ST_ConvexHull(CastToMultiPoint(ST_Collect(ST_Transform(\
                "photos"."location", 32631)))), 250.0) AS "cells"
                  FROM "photos"
                ),
                "numbers" AS (
                  SELECT 1 AS "id"
                  UNION ALL
                  SELECT "id" + 1 FROM "numbers", "grid" WHERE "id" < ST_NumGeometries("cells")
                ),
                "hexagons" AS MATERIALIZED (
                  SELECT "id", ST_Transform(ST_GeometryN("cells", "id"), 4326) AS "boundary"
                  FROM "numbers", "grid"
                )
                SELECT
                  "hexagons"."id",
                  "hexagons"."boundary",
                  ST_PointOnSurface("hexagons"."boundary"),
                  count(*)
                FROM "hexagons"
                JOIN "photos" ON ST_Contains("hexagons"."boundary", "photos"."location") = 1
                GROUP BY "hexagons"."id"
                """
        )
    }
}
