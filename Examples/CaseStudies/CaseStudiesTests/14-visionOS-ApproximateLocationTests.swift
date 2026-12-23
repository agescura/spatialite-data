#if os(visionOS)
    import Dependencies
    import SpatiaLiteQueries
    import SQLiteData
    import Testing

    @testable import CaseStudies

    struct ApproximateLocationTests {
        private func position(accuracy: Double) -> Position {
            Position(coordinate: Center.catalunya.coordinate, accuracy: accuracy)
        }

        @Test func knowsAlmostEverythingWithASmallError() throws {
            try withDatabase { db in
                let places = try Place.near(position(accuracy: 5), meters: 600).fetchAll(db)
                #expect(places.filter(\.isSure).map(\.name) == ["Plaça de Catalunya", "Palau de la Música"])
                #expect(places.filter { !$0.isSure }.map(\.name) == ["La Boqueria"])
            }
        }

        @Test func isNotSureWithABigError() throws {
            try withDatabase { db in
                let places = try Place.near(position(accuracy: 100), meters: 600).fetchAll(db)
                #expect(places.filter(\.isSure).map(\.name) == ["Plaça de Catalunya", "Palau de la Música"])
                #expect(
                    places.filter { !$0.isSure }
                        .map(\.name) == ["La Boqueria", "Catedral", "Casa Batlló"]
                )
            }
        }

        @Test func isSureOfNothingWhenTheErrorIsBiggerThanTheRadius() throws {
            try withDatabase { db in
                let places = try Place.near(position(accuracy: 300), meters: 250).fetchAll(db)
                #expect(!places.isEmpty)
                #expect(places.allSatisfy { !$0.isSure })
            }
        }

        @Test func searchesAroundTheDevice() async throws {
            try await withDependencies {
                $0[LocationClient.self] = .simulated([position(accuracy: 80)])
                $0.continuousClock = ImmediateClock()
            } operation: {
                try await withDatabaseWriter { _ in
                    let model = ApproximateLocationModel()
                    model.source = .device
                    await model.sourceChanged()
                    await model.queryChanged()
                    #expect(model.position?.accuracy == 80)
                    #expect(model.places.first?.name == "Plaça de Catalunya")
                    #expect(!model.isDenied)
                }
            }
        }

        @Test func saysThatTheLocationIsDenied() async throws {
            try await withDependencies {
                $0[LocationClient.self] = LocationClient { _ in
                    AsyncThrowingStream { $0.finish(throwing: LocationError.denied) }
                }
            } operation: {
                try await withDatabaseWriter { _ in
                    let model = ApproximateLocationModel()
                    model.source = .device
                    await model.sourceChanged()
                    #expect(model.isDenied)
                    #expect(model.position == nil)
                }
            }
        }

        @Test func generatesTheSQLInTheComment() {
            #expect(
                Place.near(position(accuracy: 100), meters: 500).query.debugDescription == """
                    SELECT "places"."id" AS "id", "places"."name" AS "name", \
                    "places"."location" AS "location", \
                    ST_Distance("places"."location", MakePoint(2.17, 41.387, 4326), 1) AS "distance", \
                    (ST_Distance("places"."location", MakePoint(2.17, 41.387, 4326), 1)) <= (400.0) \
                    AS "isSure"
                    FROM "places"
                    WHERE ((("places"."rowid" IN (\
                    SELECT "pkid" FROM (SELECT BuildCircleMbr(2.17, 41.387, 0.007232438372456724, 4326) AS "frame") \
                    CROSS JOIN "idx_places_location" \
                    WHERE "xmin" <= MbrMaxX("frame") + 1e-12 AND "xmax" >= MbrMinX("frame") - 1e-12 \
                    AND "ymin" <= MbrMaxY("frame") + 1e-12 AND "ymax" >= MbrMinY("frame") - 1e-12) \
                    AND "places"."rowid" IS NOT NULL)) AND (\
                    PtDistWithin("places"."location", MakePoint(2.17, 41.387, 4326), 600.0, 1)))
                    ORDER BY ST_Distance("places"."location", MakePoint(2.17, 41.387, 4326), 1)
                    """
            )
        }
    }
#endif
