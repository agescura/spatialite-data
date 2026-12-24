#if os(iOS)
    import Dependencies
    import SpatiaLiteQueries
    import SQLiteData
    import Testing

    @testable import CaseStudies

    struct CompassTests {
        // 111 m to the south of La Boqueria.
        private let rambla = Coordinate(latitude: 41.3807, longitude: 2.1716)

        @Test func findsTheClosestPlace() throws {
            let destination = try withDatabase { db in
                try Place.destination(from: rambla).fetchOne(db)
            }
            let place = try #require(destination)
            #expect(place.name == "La Boqueria")
            #expect(abs(place.distance - 111) < 1)
            #expect(abs(try #require(place.bearing)) < 0.01)
        }

        @Test func findsNothingFarAway() throws {
            let destination = try withDatabase { db in
                try Place.destination(from: Coordinate(latitude: 41.98, longitude: 2.82)).fetchOne(db)
            }
            #expect(destination == nil)
        }

        @Test func theArrowTurnsAgainstTheHeading() async throws {
            try await withModel(positions: [rambla], headings: [0, 90]) { model in
                await model.task()
                let bearing = try #require(model.bearing)
                let arrow = try #require(model.arrow)
                #expect(abs(bearing) < 0.01)
                #expect(abs(arrow + 90) < 0.01)
            }
        }

        @Test func withoutACompassTheArrowIsTheBearing() async throws {
            try await withModel(positions: [rambla], headings: []) { model in
                await model.task()
                #expect(model.measuredHeading == nil)
                #expect(model.arrow == model.bearing)
            }
        }

        @Test func theClosestPlaceChangesWithThePosition() async throws {
            let catedral = Coordinate(latitude: 41.3841, longitude: 2.1761)
            try await withModel(positions: [rambla, catedral], headings: []) { model in
                await model.task()
                #expect(model.destination?.name == "Catedral")
                #expect(model.position == catedral)
            }
        }

        @Test func saysThatTheLocationIsDenied() async throws {
            try await withModel(positions: [], headings: [], error: LocationError.denied) { model in
                await model.task()
                #expect(model.isDenied)
                #expect(model.arrow == nil)
            }
        }

        @Test func generatesTheSQLInTheComment() {
            let catalunya = Coordinate(latitude: 41.3870, longitude: 2.1700)
            #expect(
                Place.destination(from: catalunya).query.debugDescription == """
                    SELECT "places"."name" AS "name", \
                    ST_Distance("places"."location", MakePoint(2.17, 41.387, 4326), 1) AS "distance", \
                    (SELECT degrees(atan2("x", "y")) + 360 * ("x" < 0) FROM (SELECT \
                    sin("turn") * cos("end") AS "x", \
                    cos("start") * sin("end") - sin("start") * cos("end") * cos("turn") AS "y" \
                    FROM (SELECT radians(ST_Y(MakePoint(2.17, 41.387, 4326))) AS "start", \
                    radians(ST_Y("places"."location")) AS "end", \
                    radians(ST_X("places"."location") - ST_X(MakePoint(2.17, 41.387, 4326))) AS "turn")) \
                    WHERE "x" <> 0 OR "y" <> 0) AS "bearing"
                    FROM "places"
                    WHERE ((("places"."rowid" IN (\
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
            headings: [Double],
            error: (any Error)? = nil,
            _ operation: (CompassModel) async throws -> Void
        ) async throws {
            try await withDatabaseWriter { _ in
                try await withDependencies {
                    $0[LocationClient.self] = LocationClient { _ in
                        AsyncThrowingStream { continuation in
                            for position in positions {
                                continuation.yield(Position(coordinate: position))
                            }
                            continuation.finish(throwing: error)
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
                    try await operation(CompassModel())
                }
            }
        }
    }
#endif
