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
                    JOIN "districts" ON (("places"."rowid" IN (\
                    SELECT "pkid" FROM (SELECT "districts"."boundary" AS "frame") \
                    CROSS JOIN "idx_places_location" \
                    WHERE "xmin" <= MbrMaxX("frame") + 1e-7 AND "xmax" >= MbrMinX("frame") - 1e-7 \
                    AND "ymin" <= MbrMaxY("frame") + 1e-7 AND "ymax" >= MbrMinY("frame") - 1e-7\
                    ) AND "places"."rowid" IS NOT NULL)) AND (ST_Contains("districts"."boundary", "places"."location") = 1)
                    WHERE (("districts"."id") = (1))
                    ORDER BY "places"."id"
                    """
            )
            #expect(
                Route.totalLength(in: 1).query.debugDescription == """
                    SELECT total(\
                    CASE WHEN ST_Within("routes"."path", "districts"."boundary") = 1 \
                    THEN ST_Length("routes"."path", 1) \
                    WHEN ST_Intersects("routes"."path", "districts"."boundary") = 1 \
                    AND ST_Length(ST_UnaryUnion("routes"."path")) < ST_Length("routes"."path") * (1 - 1e-9) \
                    THEN (WITH RECURSIVE "parts"("part", "n") AS (\
                    SELECT ST_GeometryN("routes"."path", 1), 1 \
                    UNION ALL SELECT ST_GeometryN("routes"."path", "n" + 1), "n" + 1 FROM "parts" \
                    WHERE "n" < ST_NumGeometries("routes"."path")), \
                    "pieces"("piece", "cuts") AS (\
                    SELECT "part", 0 FROM "parts" \
                    UNION ALL SELECT CASE "half" \
                    WHEN 1 THEN ST_Line_Substring("piece", 0, ifnull(nullif(nullif(ST_M(ST_PointN(\
                    ST_AddMeasure("piece", 0, 1), ST_NumPoints("piece") / 2 + 1)), 0), 1), 0.5)) \
                    ELSE ST_Line_Substring("piece", ifnull(nullif(nullif(ST_M(ST_PointN(\
                    ST_AddMeasure("piece", 0, 1), ST_NumPoints("piece") / 2 + 1)), 0), 1), 0.5), 1) END, "cuts" + 1 \
                    FROM "pieces" CROSS JOIN (SELECT 1 AS "half" UNION ALL SELECT 2) \
                    WHERE "cuts" < 40 AND ST_Length(ST_UnaryUnion("piece")) < ST_Length("piece") * (1 - 1e-9)) \
                    SELECT sum(ST_Length(ST_Intersection("piece", "districts"."boundary"), 1)) FROM "pieces" \
                    WHERE "cuts" = 40 OR NOT ST_Length(ST_UnaryUnion("piece")) < ST_Length("piece") * (1 - 1e-9)) \
                    ELSE ST_Length(ST_Intersection("routes"."path", "districts"."boundary"), 1) END)
                    FROM "routes"
                    JOIN "districts" ON (("routes"."rowid" IN (\
                    SELECT "pkid" FROM (SELECT "districts"."boundary" AS "frame") \
                    CROSS JOIN "idx_routes_path" \
                    WHERE "xmin" <= MbrMaxX("frame") + 1e-7 AND "xmax" >= MbrMinX("frame") - 1e-7 \
                    AND "ymin" <= MbrMaxY("frame") + 1e-7 AND "ymax" >= MbrMinY("frame") - 1e-7\
                    ) AND "routes"."rowid" IS NOT NULL)) AND (ST_Intersects("districts"."boundary", "routes"."path") = 1)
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
