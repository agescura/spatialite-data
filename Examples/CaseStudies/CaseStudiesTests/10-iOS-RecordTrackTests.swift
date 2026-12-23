#if os(iOS)
    import Dependencies
    import SpatiaLiteQueries
    import SQLiteData
    import Testing

    @testable import CaseStudies

    struct RecordTrackTests {
        private let positions = [
            Position(coordinate: Coordinate(latitude: 41.3870, longitude: 2.1700)),
            Position(coordinate: Coordinate(latitude: 41.3806, longitude: 2.1735)),
            Position(coordinate: Coordinate(latitude: 41.3758, longitude: 2.1777)),
        ]

        @Test func savesEveryPosition() async throws {
            try await withModel(positions: positions) { model, database in
                await record(with: model)
                let track = try #require(try await recordedTrack(in: database))
                #expect(track.path.coordinates == [positions.map(\.coordinate)])
                #expect(abs(track.length - 1_406) < 5)
                #expect(!model.isRecording)
            }
        }

        @Test func startsANewPartAfterAPause() async throws {
            try await withModel(positions: positions) { model, database in
                await record(with: model)
                await record(with: model)
                let track = try #require(try await recordedTrack(in: database))
                #expect(track.path.coordinates.count == 2)
                #expect(abs(track.length - 2 * 1_406) < 10)
            }
        }

        @Test func ignoresThePositionsThatAreNotAccurate() async throws {
            var positions = positions
            positions[1].accuracy = 100
            try await withModel(positions: positions) { model, database in
                await record(with: model)
                let track = try #require(try await recordedTrack(in: database))
                #expect(track.path.coordinates == [[positions[0].coordinate, positions[2].coordinate]])
            }
        }

        @Test func onePositionIsNotATrack() async throws {
            try await withModel(positions: Array(positions.prefix(1))) { model, database in
                await record(with: model)
                let track = try await recordedTrack(in: database)
                #expect(track == nil)
            }
        }

        @Test func saysThatTheLocationIsDenied() async throws {
            try await withModel(positions: positions, error: LocationError.denied) { model, database in
                await record(with: model)
                #expect(model.isDenied)
                #expect(!model.isRecording)
                let track = try await recordedTrack(in: database)
                #expect(track != nil)
            }
        }

        @Test func deletesTheTrack() async throws {
            try await withModel(positions: positions) { model, database in
                await record(with: model)
                model.deleteButtonTapped()
                let track = try await recordedTrack(in: database)
                #expect(track == nil)
            }
        }

        @Test func generatesTheSQLInTheComment() {
            #expect(
                Track.recorded.query.debugDescription == """
                    SELECT "tracks"."path" AS "path", ST_Length("tracks"."path", 1) AS "length"
                    FROM "tracks"
                    """
            )
        }

        private func record(with model: RecordTrackModel) async {
            model.recordButtonTapped()
            await model.recordingChanged()
        }

        private func recordedTrack(in database: any DatabaseWriter) async throws -> RecordedTrack? {
            try await database.read { db in
                try Track.recorded.fetchOne(db)
            }
        }

        private func withModel(
            positions: [Position],
            error: (any Error)? = nil,
            _ operation: (RecordTrackModel, any DatabaseWriter) async throws -> Void
        ) async throws {
            try await withDatabaseWriter { database in
                try await withDependencies {
                    $0[LocationClient.self] = LocationClient { _ in
                        AsyncThrowingStream { continuation in
                            for position in positions {
                                continuation.yield(position)
                            }
                            continuation.finish(throwing: error)
                        }
                    }
                } operation: {
                    try await operation(RecordTrackModel(), database)
                }
            }
        }
    }
#endif
