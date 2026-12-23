#if os(watchOS)
    import Dependencies
    import Observation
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

        @Test func aLateAltimeterAddsNoClimb() async throws {
            try await withModel(
                positions: positions,
                elevations: [500],
                positionsBeforeElevations: 1
            ) { model, database in
                await record(with: model)
                #expect(model.points.map(\.elevation) == [500, 500, 500, 500])
                let hikes = try await hikes(in: database)
                #expect(hikes.map(\.ascent) == [0])
            }
        }

        @Test func aLateAltimeterKeepsTheClimbBeforeIt() async throws {
            try await withModel(
                positions: positions,
                elevations: [500],
                positionsBeforeElevations: 2
            ) { model, database in
                await record(with: model)
                #expect(model.points.map(\.elevation) == [450, 500, 500, 500])
                let hikes = try await hikes(in: database)
                #expect(hikes.map(\.ascent) == [50])
            }
        }

        // An altimeter without permission gives no elevations and does not finish. This one gives them
        // when the recording is cancelled, and by then they cannot move a hike that is already saved.
        @Test func doesNotWaitForTheAltimeter() async throws {
            try await withModel(
                positions: positions,
                elevations: [500],
                positionsBeforeElevations: .max
            ) { model, database in
                model.recordButtonTapped()
                let recording = Task { await model.recordingChanged() }
                for await isRecording in Observations({ model.isRecording }) where !isRecording {
                    break
                }
                // The view does the same when the recording stops.
                recording.cancel()
                await recording.value
                #expect(model.points.map(\.elevation) == [100, 150, 120, 130])
                let hikes = try await hikes(in: database)
                #expect(hikes.map(\.ascent) == [60])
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

        /// The elevations arrive all together, when the model has used `positionsBeforeElevations`
        /// positions, or when the recording is cancelled. The other positions arrive when it has used
        /// the elevations. A model that asks for the next value has already used the previous one.
        private func withModel(
            positions: [Position],
            elevations: [Double] = [],
            positionsBeforeElevations: Int = 0,
            error: (any Error)? = nil,
            _ operation: (RecordHikeModel, any DatabaseWriter) async throws -> Void
        ) async throws {
            let (elevationsCanStart, startElevations) = AsyncStream.makeStream(of: Never.self)
            let (elevationsAreUsed, finishElevations) = AsyncStream.makeStream(of: Never.self)
            try await withDatabaseWriter { database in
                try await withDependencies {
                    $0[AltimeterClient.self] = AltimeterClient {
                        let iterator = LockIsolated(elevations.makeIterator())
                        return AsyncStream {
                            for await _ in elevationsCanStart {}
                            let elevation = iterator.withValue { $0.next() }
                            if elevation == nil { finishElevations.finish() }
                            return elevation
                        }
                    }
                    $0[LocationClient.self] = LocationClient { _ in
                        let next = LockIsolated(0)
                        return AsyncThrowingStream {
                            let index = next.withValue { index in
                                defer { index += 1 }
                                return index
                            }
                            if index == positionsBeforeElevations {
                                startElevations.finish()
                                for await _ in elevationsAreUsed {}
                            }
                            guard index < positions.count else {
                                if let error { throw error }
                                return nil
                            }
                            return positions[index]
                        }
                    }
                } operation: {
                    try await operation(RecordHikeModel(), database)
                }
            }
        }
    }
#endif
