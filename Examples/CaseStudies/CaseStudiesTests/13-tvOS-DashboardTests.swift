#if os(tvOS)
    import SpatiaLiteQueries
    import SQLiteData
    import Testing

    @testable import CaseStudies

    struct DashboardTests {
        @Test func addsUpTheTotals() throws {
            try withDatabase { db in
                let ciutatVella = try DistrictTotals(districtID: 1).fetch(db)
                let gracia = try DistrictTotals(districtID: 3).fetch(db)
                #expect(ciutatVella.places.map(\.name) == ["La Boqueria", "Catedral", "Palau de la Música"])
                #expect(abs(ciutatVella.routesLength - 2_553) < 1)
                #expect(abs(ciutatVella.area / 10_000 - 355) < 1)
                #expect(gracia.places.isEmpty)
                #expect(gracia.routesLength == 0)
                #expect(abs(gracia.area / 10_000 - 357) < 1)
            }
        }

        @Test func generatesTheSQLInTheComment() {
            #expect(
                Place.contained(in: 1).query.debugDescription == """
                    SELECT "places"."id", "places"."name", "places"."location"
                    FROM "places"
                    JOIN "districts" ON ST_Contains("districts"."boundary", "places"."location") = 1
                    WHERE (("districts"."id") = (1))
                    ORDER BY "places"."id"
                    """
            )
            #expect(
                Route.totalLength(in: 1).query.debugDescription == """
                    SELECT total(\
                    CASE WHEN ST_CoveredBy("routes"."path", "districts"."boundary") = 1 \
                    THEN ST_Length("routes"."path", 1) \
                    ELSE ST_Length(ST_Intersection("routes"."path", "districts"."boundary"), 1) END)
                    FROM "routes"
                    JOIN "districts" ON ST_Intersects("districts"."boundary", "routes"."path") = 1
                    WHERE (("districts"."id") = (1))
                    """
            )
            #expect(
                District.area(of: 1).query.debugDescription == """
                    SELECT ifnull(ST_Area(ST_Transform("districts"."boundary", 32631)), 0.0)
                    FROM "districts"
                    WHERE (("districts"."id") = (1))
                    """
            )
        }
    }
#endif
