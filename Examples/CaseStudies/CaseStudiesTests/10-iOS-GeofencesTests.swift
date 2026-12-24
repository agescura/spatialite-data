#if os(iOS)
    import ConcurrencyExtras
    import Dependencies
    import SpatiaLiteQueries
    import SQLiteData
    import Testing

    @testable import CaseStudies

    struct GeofencesTests {
        private let catalunya = Coordinate(latitude: 41.3870, longitude: 2.1700)

        @Test func findsTheClosest20() throws {
            try withDatabase { db in
                let stops = try BusStop.nearest(to: catalunya).fetchAll(db)
                #expect(stops.count == 20)
                #expect(try BusStop.fetchCount(db) == 2_000)

                // The farthest one that is watched is closer than all the others.
                let point = Geometry<SpatiaLiteQueries.Point>(catalunya)
                let sorted = try BusStop
                    .order { $0.location.distance(to: point) }
                    .limit(20)
                    .select(\.id)
                    .fetchAll(db)
                #expect(Set(stops.map(\.id)) == Set(sorted))
            }
        }

        @Test func watchesTheNewOnesAndForgetsTheOldOnes() async throws {
            // 600 meters to the north.
            let north = Coordinate(latitude: 41.3924, longitude: 2.1700)
            let (first, second) = try withDatabase { db in
                try (
                    Set(BusStop.nearest(to: catalunya).fetchAll(db).map(\.id)),
                    Set(BusStop.nearest(to: north).fetchAll(db).map(\.id))
                )
            }
            #expect(first != second)
            #expect(!first.isDisjoint(with: second))

            let system = LockIsolated(System())
            try await withModel(positions: [catalunya, north], system: system) { model in
                model.watchButtonTapped()
                await model.watchingChanged()
                #expect(model.started == 20 + second.subtracting(first).count)
                #expect(model.stopped == first.subtracting(second).count)
                #expect(Set(model.stops.map(\.id)) == second)
                #expect(system.value.history.last { $0.count == 20 } == second)
                #expect(system.value.most == 20)
            }
        }

        @Test func stayingInTheSamePlaceChangesNothing() async throws {
            let system = LockIsolated(System())
            try await withModel(positions: [catalunya, catalunya], system: system) { model in
                model.watchButtonTapped()
                await model.watchingChanged()
                #expect(model.started == 20)
                #expect(model.stopped == 0)
            }
        }

        @Test func forgetsTheOnesFromTheLastTime() async throws {
            let system = LockIsolated(System(watched: [1, 2, 3]))
            try await withModel(positions: [catalunya], system: system) { model in
                model.watchButtonTapped()
                await model.watchingChanged()
                #expect(model.stopped == 3)
                #expect(system.value.most == 20)
                #expect(system.value.watched.isEmpty)
            }
        }

        @Test func showsTheArrivals() async throws {
            let system = LockIsolated(System(events: [.arrived(7), .arrived(8)]))
            try await withModel(positions: [], system: system) { model in
                model.watchButtonTapped()
                await model.watchingChanged()
                #expect(model.arrivals == [8, 7])
                #expect(!model.isUnsupported)
            }
        }

        @Test func saysThatTheDeviceCannotWatch() async throws {
            let system = LockIsolated(System(events: [.unsupported]))
            try await withModel(positions: [catalunya], system: system) { model in
                model.watchButtonTapped()
                await model.watchingChanged()
                #expect(model.isUnsupported)
                #expect(model.arrivals.isEmpty)
            }
        }

        @Test func generatesTheSQLInTheComment() {
            #expect(
                BusStop.nearest(to: catalunya).query.debugDescription == """
                    SELECT "busStops"."id", "busStops"."location"
                    FROM "busStops"
                    WHERE ((("busStops"."rowid" IN (\
                    SELECT "pkid" FROM (SELECT BuildCircleMbr(2.17, 41.387, 0.06027032455902142, 4326) AS "frame") \
                    CROSS JOIN "idx_busStops_location" \
                    WHERE "xmin" <= MbrMaxX("frame") + 1e-12 AND "xmax" >= MbrMinX("frame") - 1e-12 \
                    AND "ymin" <= MbrMaxY("frame") + 1e-12 AND "ymax" >= MbrMinY("frame") - 1e-12\
                    ) AND "busStops"."rowid" IS NOT NULL)) AND (\
                    PtDistWithin("busStops"."location", MakePoint(2.17, 41.387, 4326), 5000.0, 1)\
                    ))
                    ORDER BY ST_Distance("busStops"."location", MakePoint(2.17, 41.387, 4326), 1)
                    LIMIT 20
                    """
            )
        }

        /// What Core Location would do.
        nonisolated private struct System {
            var watched: Set<BusStop.ID> = [] {
                didSet {
                    most = max(most, watched.count)
                    history.append(watched)
                }
            }
            var events: [GeofenceEvent] = []
            /// The watched ones after each change, until the model stops watching all of them.
            var history: [Set<BusStop.ID>] = []
            var most = 0
        }

        private func withModel(
            positions: [Coordinate],
            system: LockIsolated<System>,
            _ operation: (GeofencesModel) async throws -> Void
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
                    $0[GeofenceClient.self] = GeofenceClient(
                        watched: { system.value.watched },
                        watch: { stop in system.withValue { _ = $0.watched.insert(stop.id) } },
                        stopWatching: { id in system.withValue { _ = $0.watched.remove(id) } },
                        events: {
                            AsyncThrowingStream { continuation in
                                for event in system.value.events {
                                    continuation.yield(event)
                                }
                                continuation.finish()
                            }
                        }
                    )
                } operation: {
                    try await operation(GeofencesModel())
                }
            }
        }
    }
#endif
