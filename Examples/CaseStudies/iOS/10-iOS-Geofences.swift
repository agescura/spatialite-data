#if os(iOS)
    import CoreLocation
    import Dependencies
    import Foundation
    import IssueReporting
    import MapKit
    import SpatiaLiteMapKit
    import SpatiaLiteQueries
    import SQLiteData
    import SwiftUI

    private let readMe = """
        This case study demonstrates how to know when you arrive at one of thousands of places, \
        although the system watches 20 of them at most for each app.

        Tap Watch and walk, or simulate a walk to see it at home: the 20 circles move with you, and \
        the screen counts the ones that come and go. The list shows the bus stops you arrive at, but \
        only on a real walk with an iPhone: the Simulator cannot watch places.

        To accomplish this, every new position asks the database for the closest 20 with \
        `nearest(_:to:within:by:)`, among 2,000 imaginary bus stops. `CLMonitor` stops watching the \
        ones that are not there any more and starts to watch the new ones.
        """

    @Table
    struct BusStop: Identifiable, Equatable {
        let id: Int
        var location: Geometry<SpatiaLiteQueries.Point>
    }

    extension BusStop {
        static func createTable(_ db: Database) throws {
            try #sql(
                """
                CREATE TABLE "busStops" (
                    "id" INTEGER PRIMARY KEY NOT NULL
                )
                """
            )
            .execute(db)
            _ = try BusStop.addGeometryColumn(\.location).fetchOne(db)
            _ = try BusStop.createSpatialIndex(\.location).fetchOne(db)
            try BusStop.insert {
                for (index, location) in locations.enumerated() {
                    BusStop(id: index + 1, location: Geometry(location))
                }
            }
            .execute(db)
        }

        // 50 rows from south to north, with 40 stops each, some 250 meters away from each other.
        private static var locations: [Coordinate] {
            (0..<50).flatMap { row in
                (0..<40).map { column in
                    Coordinate(
                        latitude: 41.340 + Double(row) * 0.0022,
                        longitude: 2.100 + Double(column) * 0.0032
                    )
                }
            }
        }

        // The SQL from Plaça de Catalunya:
        //
        // SELECT "busStops"."id", "busStops"."location"
        // FROM "busStops"
        // WHERE ((("busStops"."rowid" IN (
        //   SELECT "pkid" FROM (SELECT BuildCircleMbr(2.17, 41.387, 0.06027032455902142, 4326) AS "frame")
        //   CROSS JOIN "idx_busStops_location"
        //   WHERE "xmin" <= MbrMaxX("frame") + 1e-12 AND "xmax" >= MbrMinX("frame") - 1e-12
        //   AND "ymin" <= MbrMaxY("frame") + 1e-12 AND "ymax" >= MbrMinY("frame") - 1e-12
        // ) AND "busStops"."rowid" IS NOT NULL)) AND (
        //   PtDistWithin("busStops"."location", MakePoint(2.17, 41.387, 4326), 5000.0, 1)
        // ))
        // ORDER BY ST_Distance("busStops"."location", MakePoint(2.17, 41.387, 4326), 1)
        // LIMIT 20
        static func nearest(to position: Coordinate) -> SelectOf<BusStop> {
            BusStop.nearest(20, to: position, within: 5_000, by: \.location)
        }
    }

    struct GeofenceClient: Sendable {
        /// The places that the system watches now. It remembers them when the app closes.
        var watched: @Sendable () async -> Set<BusStop.ID>
        var watch: @Sendable (BusStop) async -> Void
        var stopWatching: @Sendable (BusStop.ID) async -> Void
        var events: @Sendable () async -> AsyncThrowingStream<GeofenceEvent, any Error>
    }

    enum GeofenceEvent: Equatable {
        case arrived(BusStop.ID)
        /// The device cannot watch places.
        case unsupported
    }

    extension GeofenceClient: DependencyKey {
        static var liveValue: GeofenceClient {
            // There can only be one monitor with each name.
            let monitor = Task { await CLMonitor("BusStops") }
            return GeofenceClient(
                watched: {
                    await Set(monitor.value.identifiers.compactMap(BusStop.ID.init))
                },
                watch: { stop in
                    await monitor.value.add(
                        CLMonitor.CircularGeographicCondition(
                            center: CLLocationCoordinate2D(stop.location.coordinates),
                            radius: BusStop.radius
                        ),
                        identifier: "\(stop.id)",
                        assuming: .unsatisfied
                    )
                },
                stopWatching: { id in
                    await monitor.value.remove("\(id)")
                },
                events: {
                    let events = await monitor.value.events
                    return AsyncThrowingStream { continuation in
                        let task = Task {
                            do {
                                for try await event in events {
                                    if event.conditionUnsupported {
                                        continuation.yield(.unsupported)
                                    } else if event.state == .satisfied, let id = BusStop.ID(event.identifier) {
                                        continuation.yield(.arrived(id))
                                    }
                                }
                                continuation.finish()
                            } catch {
                                continuation.finish(throwing: error)
                            }
                        }
                        continuation.onTermination = { _ in task.cancel() }
                    }
                }
            )
        }

        static var previewValue: GeofenceClient {
            GeofenceClient(
                watched: { [] },
                watch: { _ in },
                stopWatching: { _ in },
                events: { AsyncThrowingStream { $0.finish() } }
            )
        }

        static var testValue: GeofenceClient {
            previewValue
        }
    }

    extension BusStop {
        nonisolated static let radius = 100.0
    }

    @Observable
    final class GeofencesModel {
        var isWatching = false
        var isSimulated = false
        private(set) var position: Coordinate?
        private(set) var started = 0
        private(set) var stopped = 0
        private(set) var arrivals: [BusStop.ID] = []
        private(set) var isDenied = false
        private(set) var isUnsupported = false

        @ObservationIgnored @FetchAll(BusStop.none) var stops
        @ObservationIgnored @FetchOne(BusStop.count()) var stopsCount = 0
        @ObservationIgnored @Dependency(LocationClient.self) private var location
        @ObservationIgnored @Dependency(GeofenceClient.self) private var geofences

        func watchButtonTapped() {
            isWatching.toggle()
        }

        func watchingChanged() async {
            guard isWatching else { return }
            isDenied = false
            isUnsupported = false
            started = 0
            stopped = 0
            arrivals = []
            async let positions: Void = followPosition()
            async let events: Void = followEvents()
            _ = await (positions, events)
            for id in await geofences.watched() {
                await geofences.stopWatching(id)
            }
        }

        private func followPosition() async {
            let location = isSimulated ? .simulated(.walk) : location
            do {
                for try await position in location.positions(true) {
                    self.position = position.coordinate
                    try await watchStops(around: position.coordinate)
                }
            } catch is CancellationError {
            } catch LocationError.denied {
                isDenied = true
            } catch {
                reportIssue(error)
            }
        }

        private func watchStops(around position: Coordinate) async throws {
            try await $stops.load(BusStop.nearest(to: position), animation: .default)
            let watched = await geofences.watched()
            // First the ones that go, so that there are never more than 20.
            for id in watched.subtracting(stops.map(\.id)) {
                await geofences.stopWatching(id)
                stopped += 1
            }
            for stop in stops where !watched.contains(stop.id) {
                await geofences.watch(stop)
                started += 1
            }
        }

        private func followEvents() async {
            do {
                for try await event in await geofences.events() {
                    switch event {
                    case .arrived(let id): arrivals.insert(id, at: 0)
                    case .unsupported: isUnsupported = true
                    }
                }
            } catch is CancellationError {
            } catch {
                reportIssue(error)
            }
        }
    }

    struct GeofencesView: View {
        @State private var model = GeofencesModel()

        var body: some View {
            Form {
                Section {
                    AboutView(readMe: readMe)
                }
                Section {
                    Button(
                        model.isWatching ? "Stop" : "Watch",
                        systemImage: model.isWatching ? "stop.fill" : "eye"
                    ) {
                        model.watchButtonTapped()
                    }
                    Toggle("Simulate a walk", isOn: $model.isSimulated)
                        .disabled(model.isWatching)
                } footer: {
                    if model.isDenied {
                        Text("Allow the location of this app in Settings, or simulate a walk.")
                    } else if model.isUnsupported {
                        Text("This device cannot watch places, so it will not say when you arrive.")
                    }
                }
                Section("Bus stops") {
                    LabeledContent("In the database", value: model.stopsCount, format: .number)
                    LabeledContent("Watched now", value: model.stops.count, format: .number)
                    LabeledContent("Started to watch", value: model.started, format: .number)
                    LabeledContent("Stopped watching", value: model.stopped, format: .number)
                    if let position = model.position {
                        Map {
                            ForEach(model.stops) { stop in
                                MapCircle(
                                    center: CLLocationCoordinate2D(stop.location.coordinates),
                                    radius: BusStop.radius
                                )
                                .foregroundStyle(.orange.opacity(0.3))
                                .stroke(.orange, lineWidth: 2)
                            }
                            Annotation("", coordinate: CLLocationCoordinate2D(position)) {
                                Circle()
                                    .fill(.blue)
                                    .stroke(.white, lineWidth: 2)
                                    .frame(width: 16, height: 16)
                            }
                        }
                        .frame(height: .mapHeight)
                        .listRowInsets(EdgeInsets())
                    }
                }
                if !model.arrivals.isEmpty {
                    Section("You arrived at") {
                        ForEach(model.arrivals.indices, id: \.self) { index in
                            Text("Bus stop \(model.arrivals[index])")
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Geofences")
            .task(id: model.isWatching) { await model.watchingChanged() }
        }
    }

    #Preview(
        traits: .dependencies {
            try $0.bootstrapDatabase()
        }
    ) {
        NavigationStack {
            GeofencesView()
        }
    }
#endif
