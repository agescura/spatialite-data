#if os(visionOS)
    import RealityKit
    import SpatiaLiteQueries
    import SQLiteData
    import SwiftUI
    import Testing

    @testable import CaseStudies

    struct Districts3DTests {
        @Test func calculatesTheValues() throws {
            try withDatabase { db in
                let places = try District.blocks(.places).fetchAll(db)
                let densities = try District.blocks(.density).fetchAll(db)
                let areas = try District.blocks(.area).fetchAll(db)
                #expect(places.map(\.name) == ["Ciutat Vella", "Eixample", "Gràcia"])
                #expect(places.map(\.value) == [3, 2, 0])
                #expect(areas.map(\.value).elementsEqual([3.55, 6.99, 3.57]) { abs($0 - $1) < 0.01 })
                #expect(
                    densities.map(\.value).elementsEqual([0.84, 0.29, 0]) { abs($0 - $1) < 0.01 }
                )
            }
        }

        @Test func keepsTheHeightsInProportion() throws {
            try withDatabase { db in
                let blocks = try District.blocks(.places).fetchAll(db)
                let model = CityModel(blocks)
                let heights = blocks.map { model.height($0) }
                #expect(heights.elementsEqual([0.12, 0.08, 0.002]) { abs($0 - $1) < 0.000_1 })
            }
        }

        @Test func fitsTheCityInTheVolume() throws {
            try withDatabase { db in
                let blocks = try District.blocks(.places).fetchAll(db)
                let model = CityModel(blocks)
                let bounds = blocks.map { model.outline($0).boundingRect }
                    .reduce(CGRect.null) { $0.union($1) }
                #expect(abs(max(bounds.width, bounds.height) - 0.5) < 0.000_1)
                #expect(abs(bounds.midX) < 0.000_1)
                #expect(abs(bounds.midY) < 0.000_1)
            }
        }

        @Test func standsOnTheFloorWithTheNorthAtTheBack() throws {
            let outline = Path(CGRect(x: 0.1, y: 0.2, width: 0.1, height: 0.05))
            let entity = try ModelEntity.block(outline, color: .red)
            entity.transform = .block(height: 0.3)
            let bounds = entity.visualBounds(relativeTo: nil)
            #expect(length(bounds.min - [0.1, 0, -0.25]) < 0.001)
            #expect(length(bounds.max - [0.2, 0.3, -0.2]) < 0.001)
        }

        @Test func generatesTheSQLInTheComment() {
            #expect(
                District.blocks(.density).query.debugDescription == """
                    SELECT "districts"."id" AS "id", "districts"."name" AS "name", \
                    ST_Transform("districts"."boundary", 25831) AS "boundary", \
                    (SELECT count(*)
                    FROM "places"
                    WHERE ((("places"."rowid" IN (\
                    SELECT "pkid" FROM (SELECT "districts"."boundary" AS "frame") \
                    CROSS JOIN "idx_places_location" \
                    WHERE "xmin" <= MbrMaxX("frame") + 1e-12 AND "xmax" >= MbrMinX("frame") - 1e-12 \
                    AND "ymin" <= MbrMaxY("frame") + 1e-12 AND "ymax" >= MbrMinY("frame") - 1e-12\
                    ) AND "places"."rowid" IS NOT NULL)) AND (ST_Contains("districts"."boundary", "places"."location") = 1))) \
                    / (ST_Area(ST_Transform("districts"."boundary", 32631)) / 1000000) AS "value"
                    FROM "districts"
                    ORDER BY "districts"."id"
                    """
            )
        }
    }
#endif
