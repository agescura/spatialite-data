#if os(watchOS)
    import Dependencies
    import SpatiaLiteQueries
    import SQLiteData
    import Testing

    @testable import CaseStudies

    struct RecordHikeTests {
        // A straight road to the east with a hill in the middle, and then a turn to the north.
        private let positions = [
            Position(coordinate: Coordinate(latitude: 41.4000, longitude: 2.1500), altitude: 100),
            Position(coordinate: Coordinate(latitude: 41.4000, longitude: 2.1510), altitude: 150),
            Position(coordinate: Coordinate(latitude: 41.4000, longitude: 2.1520), altitude: 120),
            Position(coordinate: Coordinate(latitude: 41.4010, longitude: 2.1520), altitude: 130),
        ]

        @Test func simplifiesTheHikeButKeepsItsClimb() async throws {
            try await withModel(positions: positions) { model, database in
                await record(with: model)
                let hikes = try await hikes(in: database)
                let hike = try #require(hikes.first)
                #expect(!model.isRecording)
                #expect(hike.recordedPointsCount == 4)
                // The top of the hill is gone from the line, but not from the climb.
                #expect(
                    hike.path.coordinates == [
                        ElevatedCoordinate(positions[0].coordinate, elevation: 100),
                        ElevatedCoordinate(positions[2].coordinate, elevation: 120),
                        ElevatedCoordinate(positions[3].coordinate, elevation: 130),
                    ]
                )
                #expect(hike.ascent == 60)
            }
        }

        @Test func showsTheSavedHikes() async throws {
            try await withModel(positions: positions) { model, database in
                await record(with: model)
                await record(with: model)
                let hikes = try await database.read { db in
                    try RecordedHike.saved.fetchAll(db)
                }
                #expect(hikes.map(\.id) == [2, 1])
                #expect(hikes[0].savedPointsCount == 3)
                // 167 m to the east and 111 m to the north.
                #expect(abs(hikes[0].length - 278) < 1)
            }
        }

        @Test func prefersTheAltimeter() async throws {
            try await withModel(positions: positions, elevations: [500]) { model, _ in
                await record(with: model)
                #expect(model.points.map(\.elevation) == [500, 500, 500, 500])
                #expect(model.points.ascent == 0)
            }
        }

        @Test func onePositionIsNotAHike() async throws {
            try await withModel(positions: Array(positions.prefix(1))) { model, database in
                await record(with: model)
                let hikes = try await hikes(in: database)
                #expect(hikes.isEmpty)
            }
        }

        @Test func saysThatTheLocationIsDenied() async throws {
            try await withModel(positions: [], error: LocationError.denied) { model, _ in
                await record(with: model)
                #expect(model.isDenied)
                #expect(!model.isRecording)
            }
        }

        @Test func generatesTheSQLInTheComment() {
            let points = positions.map { ElevatedCoordinate($0.coordinate, elevation: $0.altitude) }
            let path = Geometry<LineStringZ>(points).queryFragment.debugDescription
            #expect(
                RecordedHike.save(points).query.debugDescription == """
                    INSERT INTO "recordedHikes"
                    ("ascent", "recordedPointsCount", "path")
                    VALUES
                    (60.0, 4, ST_SimplifyPreserveTopology(\(path), 4.5e-05))
                    """
            )
            #expect(
                RecordedHike.saved.query.debugDescription == """
                    SELECT "recordedHikes"."id" AS "id", "recordedHikes"."ascent" AS "ascent", \
                    ST_Length("recordedHikes"."path", 1) AS "length", \
                    "recordedHikes"."recordedPointsCount" AS "recordedPointsCount", \
                    ST_NPoints("recordedHikes"."path") AS "savedPointsCount"
                    FROM "recordedHikes"
                    ORDER BY "recordedHikes"."id" DESC
                    """
            )
        }

        private func record(with model: RecordHikeModel) async {
            model.recordButtonTapped()
            await model.recordingChanged()
        }

        private func hikes(in database: any DatabaseWriter) async throws -> [RecordedHike] {
            try await database.read { db in
                try RecordedHike.fetchAll(db)
            }
        }

        private func withModel(
            positions: [Position],
            elevations: [Double] = [],
            error: (any Error)? = nil,
            _ operation: (RecordHikeModel, any DatabaseWriter) async throws -> Void
        ) async throws {
            try await withDatabaseWriter { database in
                try await withDependencies {
                    $0[AltimeterClient.self] = AltimeterClient {
                        AsyncStream { continuation in
                            for elevation in elevations {
                                continuation.yield(elevation)
                            }
                            continuation.finish()
                        }
                    }
                    $0[LocationClient.self] = LocationClient { _ in
                        AsyncThrowingStream { continuation in
                            for position in positions {
                                continuation.yield(position)
                            }
                            continuation.finish(throwing: error)
                        }
                    }
                } operation: {
                    try await operation(RecordHikeModel(), database)
                }
            }
        }
    }
#endif
