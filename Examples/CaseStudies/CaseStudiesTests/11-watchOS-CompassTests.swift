#if os(watchOS)
    import Dependencies
    import SpatiaLiteQueries
    import SQLiteData
    import Testing

    @testable import CaseStudies

    struct WristCompassTests {
        private let catalunya = Coordinate(latitude: 41.3870, longitude: 2.1700)
        // 111 m to the south of La Boqueria.
        private let rambla = Coordinate(latitude: 41.3807, longitude: 2.1716)

        @Test func leavesOutTheVisitedPlaces() throws {
            let names = try withDatabase { db in
                try [[], [1], [1, 4], Array(1...8)].map { visited in
                    try Place.next(from: catalunya, visited: visited).fetchOne(db)?.name
                }
            }
            #expect(names == ["Plaça de Catalunya", "Palau de la Música", "La Boqueria", nil])
        }

        @Test func aPlaceIsVisitedWhenYouAreThere() async throws {
            try await withModel(positions: [rambla, catalunya]) { model in
                await model.task()
                #expect(model.visited == [1])
                #expect(model.next?.name == "Palau de la Música")
                #expect(model.position == catalunya)
            }
        }

        @Test func aPlaceIsNotVisitedFromFarAway() async throws {
            try await withModel(positions: [rambla]) { model in
                await model.task()
                #expect(model.visited.isEmpty)
                #expect(model.next?.name == "La Boqueria")
            }
        }

        @Test func theArrowTurnsAgainstTheHeading() async throws {
            try await withModel(positions: [rambla], headings: [90]) { model in
                await model.task()
                let arrow = try #require(model.arrow)
                #expect(abs(arrow + 90) < 0.01)
            }
        }

        @Test func generatesTheSQLInTheComment() {
            #expect(
                Place.next(from: catalunya, visited: [1]).query.debugDescription == """
                    SELECT "places"."id" AS "id", "places"."name" AS "name", \
                    "places"."location" AS "location", \
                    ST_Distance("places"."location", MakePoint(2.17, 41.387, 4326), 1) AS "distance"
                    FROM "places"
                    WHERE (NOT (("places"."id") IN ((1)))) AND ((("places"."rowid" IN (\
                    SELECT "pkid" FROM (SELECT BuildCircleMbr(2.17, 41.387, 0.06027032455902142, 4326) AS "frame") \
                    CROSS JOIN "idx_places_location" \
                    WHERE "xmin" <= MbrMaxX("frame") + 1e-12 AND "xmax" >= MbrMinX("frame") - 1e-12 \
                    AND "ymin" <= MbrMaxY("frame") + 1e-12 AND "ymax" >= MbrMinY("frame") - 1e-12\
                    ) AND "places"."rowid" IS NOT NULL)) AND (\
                    PtDistWithin("places"."location", MakePoint(2.17, 41.387, 4326), 5000.0, 1)\
                    ))
                    ORDER BY ST_Distance("places"."location", MakePoint(2.17, 41.387, 4326), 1)
                    LIMIT 1
                    """
            )
        }

        private func withModel(
            positions: [Coordinate],
            headings: [Double] = [],
            _ operation: (WristCompassModel) async throws -> Void
        ) async throws {
            try await withDatabaseWriter { _ in
                try await withDependencies {
                    $0[LocationClient.self] = LocationClient { _ in
                        AsyncThrowingStream { continuation in
                            for position in positions {
                                continuation.yield(Position(coordinate: position))
                            }
                            continuation.finish()
                        }
                    }
                    $0[HeadingClient.self] = HeadingClient {
                        AsyncStream { continuation in
                            for heading in headings {
                                continuation.yield(heading)
                            }
                            continuation.finish()
                        }
                    }
                } operation: {
                    try await operation(WristCompassModel())
                }
            }
        }
    }
#endif
