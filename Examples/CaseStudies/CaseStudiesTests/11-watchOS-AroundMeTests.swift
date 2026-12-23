#if os(watchOS)
    import Dependencies
    import SpatiaLiteQueries
    import SQLiteData
    import Testing

    @testable import CaseStudies

    struct AroundMeTests {
        private let catalunya = Coordinate(latitude: 41.3870, longitude: 2.1700)

        @Test func showsThePlacesFromTheClosestToTheFarthest() async throws {
            try await withModel(positions: [catalunya]) { model in
                await model.task()
                #expect(model.position == catalunya)
                #expect(model.places.map(\.name) == ["Plaça de Catalunya", "Palau de la Música"])
            }
        }

        @Test func theCrownChangesTheRadius() async throws {
            try await withModel(positions: [catalunya]) { model in
                await model.task()
                model.hundreds = 1
                await model.radiusChanged()
                #expect(model.places.map(\.name) == ["Plaça de Catalunya"])

                model.hundreds = 30
                await model.radiusChanged()
                #expect(model.places.count == 8)
                #expect(model.places.map(\.distance) == model.places.map(\.distance).sorted())
            }
        }

        @Test func usesOnlyTheFirstPosition() async throws {
            let sagradaFamilia = Coordinate(latitude: 41.4036, longitude: 2.1744)
            try await withModel(positions: [catalunya, sagradaFamilia]) { model in
                await model.task()
                #expect(model.position == catalunya)
            }
        }

        @Test func saysThatTheLocationIsDenied() async throws {
            try await withModel(positions: [], error: LocationError.denied) { model in
                await model.task()
                #expect(model.isDenied)
                #expect(model.places.isEmpty)
            }
        }

        private func withModel(
            positions: [Coordinate],
            error: (any Error)? = nil,
            _ operation: (AroundMeModel) async throws -> Void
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
                } operation: {
                    try await operation(AroundMeModel())
                }
            }
        }
    }
#endif
