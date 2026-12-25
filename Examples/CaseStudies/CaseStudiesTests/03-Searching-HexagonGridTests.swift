import Foundation
import SpatiaLiteQueries
import SQLiteData
import Testing

@testable import CaseStudies

struct HexagonGridTests {
    @Test(arguments: [(150.0, 79, 19), (250, 39, 43), (500, 13, 107)])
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
                let boundary = try #require(hexagon.boundary)
                let ring = try #require(boundary.coordinates.first)
                #expect(ring.count == 7)

                // The area of a hexagon is 3√3/2 × side².
                let projected = boundary.transform(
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
                    "SELECT ST_Contains(\(#require(hexagon.boundary)), \(#require(hexagon.center)))",
                    as: Bool.self
                )
                .fetchOne(db)
                #expect(isInside == true)
            }
        }
    }

    @Test func generatesTheSQLInTheComment() {
        let zone = SRID.utm(around: Center.catalunya.coordinate)
        let hexagon = Photo.columns.location.transform(to: zone).hexagon(side: 250)
        #expect(
            Photo.hexagons(side: 250).query.debugDescription
                .replacingOccurrences(of: hexagon.queryFragment.debugDescription, with: "hexagon") == """
                    SELECT coalesce(min("photos"."id"), 0) AS "id", ST_Transform(hexagon, 4326) AS "boundary", \
                    ST_Centroid(ST_Transform(hexagon, 4326)) AS "center", count("photos"."id") AS "photosCount"
                    FROM "photos"
                    GROUP BY hexagon
                    """
        )
    }
}
