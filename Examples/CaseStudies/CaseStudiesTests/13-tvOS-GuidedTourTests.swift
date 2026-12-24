#if os(tvOS)
    import Clocks
    import Dependencies
    import SpatiaLiteQueries
    import SQLiteData
    import Testing

    @testable import CaseStudies

    struct GuidedTourTests {
        @Test func dividesTheLineEveryFiftyMeters() throws {
            try withDatabase { db in
                let result = try Route.stops(id: 3, every: 50).fetchOne(db)
                let stops = try #require(result??.coordinates)
                let distances = try zip(stops, stops.dropFirst()).map { start, end in
                    try #require(
                        try #sql(
                            """
                            SELECT ST_Distance(\(Geometry<Point>(start)), \(Geometry<Point>(end)), 1)
                            """,
                            as: Double.self
                        )
                        .fetchOne(db)
                    )
                }
                #expect(stops.count == 46)
                // Shorter where the line turns, and at the end.
                #expect(distances.filter { abs($0 - 50) < 0.1 }.count == 43)
                #expect(distances.allSatisfy { $0 < 50.1 })
            }
        }

        @Test func goesAroundADistrict() throws {
            try withDatabase { db in
                let result = try District.stops(id: 1, every: 50).fetchOne(db)
                let stops = try #require(result??.coordinates)
                #expect(stops.count == 147)
            }
        }

        @Test func movesEverySecondAndStops() async throws {
            let clock = TestClock()
            try await withDependencies {
                $0.continuousClock = clock
            } operation: {
                try await withDatabaseWriter { _ in
                    let model = GuidedTourModel()
                    await model.tourChanged()
                    let playing = Task { await model.playingChanged() }
                    await clock.advance(by: .seconds(3))
                    #expect(model.step == 3)

                    model.playPauseButtonTapped()
                    await clock.advance(by: .seconds(5))
                    #expect(model.step <= 4)
                    #expect(!model.isPlaying)
                    await playing.value

                    model.playPauseButtonTapped()
                    let playingAgain = Task { await model.playingChanged() }
                    await clock.advance(by: .seconds(100))
                    await playingAgain.value
                    #expect(model.step == model.stops.count - 1)
                    #expect(!model.isPlaying)

                    model.playPauseButtonTapped()
                    #expect(model.step == 0)
                    #expect(model.isPlaying)
                }
            }
        }

        @Test func generatesTheSQLInTheComment() {
            func points(of line: String) -> String {
                """
                ST_Transform((SELECT CASE WHEN ST_Length("g1") / 50.0 BETWEEN 1 AND 34000000 \
                THEN CastToXY(Line_Interpolate_Equidistant_Points("g1", 50.0)) END FROM (SELECT \(line) AS "g1")), 4326)
                """
            }
            #expect(
                Route.stops(id: 3, every: 50).query.debugDescription == """
                    SELECT \(points(of: #"ST_Transform("routes"."path", 32631)"#))
                    FROM "routes"
                    WHERE (("routes"."id") = (3))
                    """
            )
            #expect(
                District.stops(id: 1, every: 50).query.debugDescription == """
                    SELECT \(points(of: #"ST_Transform(ST_ExteriorRing("districts"."boundary"), 32631)"#))
                    FROM "districts"
                    WHERE (("districts"."id") = (1))
                    """
            )
        }
    }
#endif
