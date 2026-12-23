#if os(tvOS)
    import SpatiaLiteQueries
    import SQLiteData
    import Testing

    @testable import CaseStudies

    struct BundledDatabaseTests {
        @Test func isReadOnly() throws {
            let database = try DatabaseQueue.fountains()
            let error = #expect(throws: DatabaseError.self) {
                try database.write { db in
                    try Fountain.delete().execute(db)
                }
            }
            #expect(error?.resultCode == .SQLITE_READONLY)
        }

        @Test func hasEveryFountainInTheIndex() throws {
            let database = try DatabaseQueue.fountains()
            try database.read { db in
                let count = try Fountain.fetchCount(db)
                let indexed = try Fountain.where { $0.location.isInSpatialIndex() }.fetchCount(db)
                #expect(count == 1_600)
                #expect(indexed == 1_600)
            }
        }

        @Test(arguments: [250.0, 500, 1_000])
        func findsTheSameAsWithoutTheIndex(meters: Double) throws {
            let center = Center.catalunya.coordinate
            let database = try DatabaseQueue.fountains()
            try database.read { db in
                let nearby = try Fountain.nearby(center, meters: meters).fetchAll(db)
                let everything = try Fountain
                    .where { $0.location.distance(to: Geometry<Point>(center)).lte(meters) }
                    .fetchAll(db)
                #expect(!nearby.isEmpty)
                #expect(nearby.map(\.id).sorted() == everything.map(\.id).sorted())
                #expect(nearby.map(\.distance) == nearby.map(\.distance).sorted())
            }
        }

        @Test func searchesAgainWithAnotherRadius() async throws {
            let model = BundledDatabaseModel()
            await model.queryChanged()
            let count = model.fountains.count
            model.meters = 1_000
            await model.queryChanged()
            #expect(count > 0)
            #expect(model.fountains.count > count)
        }

        @Test func generatesTheSQLInTheComment() {
            #expect(
                Fountain.nearby(Center.catalunya.coordinate, meters: 500).query.debugDescription == """
                    SELECT "fountains"."id" AS "id", "fountains"."location" AS "location", \
                    ST_Distance("fountains"."location", MakePoint(2.17, 41.387, 4326), 1) AS "distance"
                    FROM "fountains"
                    WHERE ((("fountains"."rowid" IN (\
                    SELECT "pkid" FROM (SELECT BuildCircleMbr(2.17, 41.387, 0.006027031974909526, 4326) AS "frame") \
                    CROSS JOIN "idx_fountains_location" \
                    WHERE "xmin" <= MbrMaxX("frame") + 1e-12 AND "xmax" >= MbrMinX("frame") - 1e-12 \
                    AND "ymin" <= MbrMaxY("frame") + 1e-12 AND "ymax" >= MbrMinY("frame") - 1e-12) \
                    AND "fountains"."rowid" IS NOT NULL)) AND (\
                    PtDistWithin("fountains"."location", MakePoint(2.17, 41.387, 4326), 500.0, 1)))
                    ORDER BY ST_Distance("fountains"."location", MakePoint(2.17, 41.387, 4326), 1)
                    """
            )
        }
    }
#endif
