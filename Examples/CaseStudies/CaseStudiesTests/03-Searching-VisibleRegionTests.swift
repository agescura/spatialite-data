import MapKit
import SpatiaLiteMapKit
import SpatiaLiteQueries
import SQLiteData
import Testing

@testable import CaseStudies

struct VisibleRegionTests {
    @Test(
        arguments: [
            (.catalunya, [1, 2, 3, 4, 5]),
            (.sagradaFamilia, [6, 7, 8]),
        ] as [(Center, Set<Int>)]
    )
    func placesInsideTheRegion(center: Center, ids: Set<Int>) throws {
        #expect(try inside(.region(center.region)) == ids)
    }

    @Test func theRegionOfTheExtentHasAllThePlaces() throws {
        let extent = try #require(try withDatabase { try Place.extent.fetchOne($0) ?? nil })
        let region = try #require(MKCoordinateRegion(containing: extent))
        #expect(try inside(.region(region)) == Set(1...8))
        // So the button for all the places hides the names, and the other buttons show them.
        #expect(!region.isClose)
        for center in Center.allCases {
            #expect(center.region.isClose, "\(center.rawValue)")
        }
    }

    @Test func nothingInsideTheRegion() throws {
        let sea = SearchFrame.box(
            southWest: Coordinate(latitude: 41.30, longitude: 2.30),
            northEast: Coordinate(latitude: 41.35, longitude: 2.40)
        )
        #expect(try inside(sea).isEmpty)
    }

    @Test func aCircleIsSearchedAsARectangle() throws {
        let center = Center.catalunya.coordinate
        #expect(try inside(.circle(center: center, meters: 500)) == [1, 2, 4, 5])
    }

    @Test func aGeometryIsSearchedAsARectangle() throws {
        let ciutatVella = Geometry<SpatiaLiteQueries.Polygon>([
            [
                Coordinate(latitude: 41.3725, longitude: 2.1890),
                Coordinate(latitude: 41.3910, longitude: 2.1805),
                Coordinate(latitude: 41.3855, longitude: 2.1640),
                Coordinate(latitude: 41.3725, longitude: 2.1890),
            ]
        ])
        #expect(try inside(.bounds(of: ciutatVella)) == [1, 2, 3, 4])
    }

    @Test func generatesTheSQLInTheComment() {
        let frame = SearchFrame.box(
            southWest: Coordinate(latitude: 41.38, longitude: 2.16),
            northEast: Coordinate(latitude: 41.39, longitude: 2.18)
        )
        #expect(
            Place.inside(frame).query.debugDescription == """
                SELECT "places"."id", "places"."name", "places"."location"
                FROM "places"
                WHERE (("places"."rowid" IN (\
                SELECT "pkid" FROM (SELECT BuildMbr(2.16, 41.38, 2.18, 41.39, 4326) AS "frame") \
                CROSS JOIN "idx_places_location" \
                WHERE "xmin" <= MbrMaxX("frame") + 1e-7 AND "xmax" >= MbrMinX("frame") - 1e-7 \
                AND "ymin" <= MbrMaxY("frame") + 1e-7 AND "ymax" >= MbrMinY("frame") - 1e-7\
                ) AND "places"."rowid" IS NOT NULL))
                ORDER BY "places"."name"
                """
        )
        #expect(
            Place.extent.query.debugDescription == """
                SELECT Extent("places"."location")
                FROM "places"
                """
        )
    }

    private func inside(_ frame: SearchFrame) throws -> Set<Int> {
        try withDatabase { db in
            Set(try Place.inside(frame).fetchAll(db).map(\.id))
        }
    }
}
