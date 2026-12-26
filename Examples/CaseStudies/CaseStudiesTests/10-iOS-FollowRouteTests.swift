#if os(iOS)
    import Dependencies
    import SpatiaLiteQueries
    import SQLiteData
    import Testing

    @testable import CaseStudies

    // The route 1 goes to the east along the parallel 41.375 for 2,133 m, from 2.1490 to 2.1745.
    struct FollowRouteTests {
        private let quarter = Coordinate(latitude: 41.3750, longitude: 2.155375)

        @Test func aPositionOnTheRoute() throws {
            let progress = try progress(of: quarter)
            #expect(!progress.isOffRoute)
            #expect(progress.distance < 1)
            #expect(abs((progress.fraction ?? 0) - 0.25) < 0.001)
            #expect(abs(progress.length - 2_133.2) < 0.1)
            #expect(abs(progress.remaining - 1_600) < 3)
            let left = try #require(progress.left).coordinates
            #expect(abs(try #require(left.first).longitude - quarter.longitude) < 0.000_01)
            #expect(abs(try #require(left.last).longitude - progress.end.coordinates.longitude) < 0.000_01)
            #expect(progress.start.coordinates == Coordinate(latitude: 41.3750, longitude: 2.1490))
            #expect(progress.end.coordinates == Coordinate(latitude: 41.3750, longitude: 2.1745))
        }

        @Test func aPositionOffTheRoute() throws {
            // 0.0009 degrees to the north are 100 m.
            let progress = try progress(of: Coordinate(latitude: 41.3759, longitude: 2.155375))
            #expect(progress.isOffRoute)
            #expect(abs(progress.distance - 100) < 1)
            #expect(abs((progress.fraction ?? 0) - 0.25) < 0.001)
            let closest = try #require(progress.closest).coordinates
            #expect(abs(closest.latitude - 41.3750) < 0.000_01)
            #expect(abs(closest.longitude - 2.155375) < 0.000_01)
        }

        @Test func theRouteBackwards() throws {
            let progress = try progress(of: quarter, isReversed: true)
            #expect(abs((progress.fraction ?? 0) - 0.75) < 0.001)
            #expect(progress.start.coordinates == Coordinate(latitude: 41.3750, longitude: 2.1745))
            #expect(progress.end.coordinates == Coordinate(latitude: 41.3750, longitude: 2.1490))
        }

        @Test func pastTheEndTheRouteIsDone() throws {
            let progress = try progress(of: Coordinate(latitude: 41.3750, longitude: 2.1760))
            #expect(progress.fraction == 1)
            #expect(progress.remaining == 0)
            #expect(progress.left == nil)
            #expect(progress.isOffRoute)
        }

        @Test(arguments: [1, 2, 3])
        func theSimulatedWalkLeavesTheRouteAndComesBack(id: Route.ID) throws {
            try withDatabase { db in
                let path = try #require(try Route.find(id).select(\.path).fetchOne(db))
                let isOffRoute = try path.coordinates.divided(into: 20).withDetour.map { position in
                    try Route.progress(of: position, along: id, isReversed: false)
                        .fetchOne(db)?.isOffRoute ?? true
                }
                #expect(isOffRoute.first == false)
                #expect(isOffRoute[isOffRoute.count / 2])
                #expect(isOffRoute.last == false)
            }
        }

        @Test func followsThePositions() async throws {
            try await withDatabaseWriter { _ in
                await withDependencies {
                    $0[LocationClient.self] = LocationClient { _ in
                        AsyncThrowingStream { continuation in
                            continuation.yield(Position(coordinate: quarter))
                            continuation.finish()
                        }
                    }
                } operation: {
                    let model = FollowRouteModel()
                    model.followed.routeID = 1
                    await model.task()
                    #expect(model.position == quarter)
                    #expect(abs((model.progress?.fraction ?? 0) - 0.25) < 0.001)
                }
            }
        }

        @Test func generatesTheSQLInTheComment() {
            let point = "MakePoint(2.155375, 41.375, 4326)"
            func closest(to point: String) -> String {
                let cosine = "cos(radians(ST_Y(\(point))))"
                let scale = "(\(cosine) * (1 + 0.00673949674 * pow(\(cosine), 2)))"
                let scaledRoute = #"ScaleCoords("routes"."path", \#(scale), 1)"#
                let scaledPoint = "ScaleCoords(\(point), \(scale), 1)"
                return """
                    CASE ST_Intersects("routes"."path", \(point)) WHEN 1 THEN \(point) \
                    WHEN 0 THEN ifnull(ScaleCoords(ifnull(ST_Line_Interpolate_Point(\(scaledRoute), \
                    CASE WHEN ST_Length("routes"."path") < 1e999 THEN Line_Locate_Point(\(scaledRoute), \(scaledPoint)) END), \
                    ST_ClosestPoint(\(scaledRoute), \(scaledPoint))), 1 / \(scale), 1), \(point)) END
                    """
            }
            // The route can be closer through the 180° meridian.
            let across = "ShiftCoords(\(point), CASE WHEN ST_X(\(point)) < 0 THEN 360 ELSE -360 END, 0)"
            let isAtOneSide = """
                ST_X(\(point)) BETWEEN MbrMaxX("routes"."path") - 180 AND MbrMinX("routes"."path") + 180
                """
            let direct = "ST_Distance(\(closest(to: point)), \(point), 1)"
            let around = "ST_Distance(\(closest(to: across)), \(across), 1)"
            let place = """
                CASE CASE WHEN \(isAtOneSide) THEN 0 ELSE \(around) < \(direct) END \
                WHEN 1 THEN \(closest(to: across)) ELSE \(closest(to: point)) END
                """
            let distance = "min(\(direct), CASE WHEN \(isAtOneSide) THEN 1e999 ELSE \(around) END)"
            let line = #"ST_Transform("routes"."path", 32631)"#
            let position = "ST_Transform(\(point), 32631)"
            let fraction = """
                (SELECT CASE WHEN ST_Intersects("g1", \(position)) BETWEEN 0 AND 1 \
                THEN Line_Locate_Point("g1", \(position)) END FROM (SELECT \(line) AS "g1"))
                """
            #expect(
                Route.progress(of: quarter, along: 1, isReversed: false).query.debugDescription == """
                    SELECT "routes"."path" AS "path", \
                    ST_Transform(Line_Substring((SELECT CASE WHEN ST_Length("g1") < 1e999 THEN "g1" END \
                    FROM (SELECT \(line) AS "g1")), \(fraction), 1.0), 4326) AS "left", \
                    ST_StartPoint("routes"."path") AS "start", ST_EndPoint("routes"."path") AS "end", \
                    \(place) AS "closest", \(distance) AS "distance", \
                    \(fraction) AS "fraction", \
                    ST_Length("routes"."path", 1) AS "length"
                    FROM "routes"
                    WHERE (("routes"."id") IN ((1)))
                    """
            )
        }

        private func progress(of position: Coordinate, isReversed: Bool = false) throws -> RouteProgress {
            let progress = try withDatabase { db in
                try Route.progress(of: position, along: 1, isReversed: isReversed).fetchOne(db)
            }
            return try #require(progress)
        }
    }
#endif
