#if os(macOS)
    import SpatiaLiteQueries
    import SQLiteData
    import Testing

    @testable import CaseStudies

    struct ReferenceSystemsTests {
        @Test func searchesByNameAndNumber() throws {
            try withDatabase { db in
                let all = try ReferenceSystem.searching("").fetchCount(db)
                let byName = try ReferenceSystem.searching("etrs89 utm 31n").fetchAll(db)
                let byNumber = try ReferenceSystem.searching("3857").fetchAll(db)
                #expect(all > 6_000)
                #expect(byName.map(\.id) == [3043, 5554, 5649, 5651, 5971, 6171, 25831])
                #expect(byNumber.map(\.name) == ["WGS 84 / Pseudo-Mercator"])
            }
        }

        @Test func measuresInTheOfficialMap() throws {
            try withDatabase { db in
                let result = try Place.measured(from: 1, to: 5, in: 25831).fetchOne(db)
                let measure = try #require(result)
                #expect(abs(try #require(measure.x) - 430_605.306) < 0.001)
                #expect(abs(try #require(measure.y) - 4_582_051.505) < 0.001)
                #expect(measure.official.coordinates.longitude == measure.x)
                #expect(measure.official.coordinates.latitude == measure.y)
                #expect(abs(try #require(measure.distance) - measure.distanceOnTheGround) < 1)
            }
        }

        @Test func theMapsOfTheWebAddAThird() throws {
            try withDatabase { db in
                let result = try Place.measured(from: 1, to: 5, in: 3857).fetchOne(db)
                let measure = try #require(result)
                #expect(abs(try #require(measure.distance) / measure.distanceOnTheGround - 1.335) < 0.005)
            }
        }

        @Test func knowsTheUnits() throws {
            try withDatabase { db in
                let units = try [4326, 25831, 2263, 999_999].map { id in
                    try ReferenceSystem.where { $0.id.eq(id) }.fetchOne(db)?.unit
                }
                #expect(units == ["°", "m", "us-ft", nil])
            }
        }

        @Test func generatesTheSQLInTheComment() {
            #expect(
                ReferenceSystem.searching("UTM 31N").query.debugDescription == """
                    SELECT "spatial_ref_sys"."srid", "spatial_ref_sys"."ref_sys_name", \
                    "spatial_ref_sys"."proj4text"
                    FROM "spatial_ref_sys"
                    WHERE ((("spatial_ref_sys"."ref_sys_name" LIKE '%UTM%')) \
                    OR ((CAST("spatial_ref_sys"."srid" AS TEXT)) = ('UTM'))) \
                    AND ((("spatial_ref_sys"."ref_sys_name" LIKE '%31N%')) \
                    OR ((CAST("spatial_ref_sys"."srid" AS TEXT)) = ('31N')))
                    ORDER BY "spatial_ref_sys"."srid"
                    """
            )
            #expect(
                Place.measured(from: 1, to: 5, in: 3857).query.debugDescription == """
                    SELECT ST_X(ST_Transform("places"."location", 3857)) AS "x", \
                    ST_Y(ST_Transform("places"."location", 3857)) AS "y", \
                    ST_Distance(ST_Transform("places"."location", 3857), \
                    ST_Transform("otherPlaces"."location", 3857)) AS "distance", \
                    ST_Distance("places"."location", "otherPlaces"."location", 1) \
                    AS "distanceOnTheGround", \
                    ST_Transform("places"."location", 25831) AS "official"
                    FROM "places"
                    JOIN "places" AS "otherPlaces" ON ("otherPlaces"."id") = (5)
                    WHERE (("places"."id") = (1))
                    """
            )
        }
    }
#endif
