#if os(iOS)
    import Clocks
    import CoreLocation
    import Dependencies
    import MapKit
    import SpatiaLiteMapKit
    import SpatiaLiteQueries
    import SQLiteData
    import Testing

    @testable import CaseStudies

    @MainActor
    struct WalkRecorderTests {
        private let manager = CLLocationManager()

        @Test func theLocationsOfTheDelegateAreALine() async throws {
            try await withController { controller, database in
                controller.startPart()
                controller.locationManager(manager, didUpdateLocations: [location(0, elevation: 10)])
                controller.locationManager(
                    manager, didUpdateLocations: [location(1, elevation: 25), location(2, elevation: 20)])
                let walk = try #require(try await walk(of: controller, in: database))
                #expect(walk.path.coordinates.count == 1)
                #expect(walk.path.coordinates[0].map(\.elevation) == [10, 25, 20])
                #expect(walk.path.coordinates[0].map(\.measure) == [1_000, 1_001, 1_002])
                #expect(abs(walk.length - 222) < 1)
                #expect(walk.ascent == 15)
            }
        }

        @Test func aPauseStartsAnotherPart() async throws {
            try await withController { controller, database in
                controller.startPart()
                controller.locationManager(manager, didUpdateLocations: [location(0), location(1)])
                controller.recordButtonTapped()
                #expect(!controller.isRecording)
                // One more can come after the pause.
                controller.locationManager(manager, didUpdateLocations: [location(5)])
                controller.startPart()
                controller.locationManager(manager, didUpdateLocations: [location(10), location(11)])
                let walk = try #require(try await walk(of: controller, in: database))
                #expect(walk.path.coordinates.map { $0.map(\.measure) } == [[1_000, 1_001], [1_010, 1_011]])
                #expect(abs(walk.length - 222) < 1)
            }
        }

        @Test func whatIsNotExactIsLeftOut() async throws {
            try await withController { controller, database in
                controller.startPart()
                controller.locationManager(
                    manager, didUpdateLocations: [location(0), location(1, accuracy: 100), location(2, accuracy: -1)])
                #expect(try await walk(of: controller, in: database) == nil)
                controller.locationManager(manager, didUpdateLocations: [location(3)])
                let walk = try #require(try await walk(of: controller, in: database))
                #expect(walk.path.coordinates.map { $0.map(\.measure) } == [[1_000, 1_003]])
            }
        }

        // The controller only reads the query, and UIKit knows that it has to call it again.
        @Test func theTextAndTheMapFollowTheDatabase() async throws {
            try await withController { controller, database in
                try await withWindow(controller) { controller in
                    await wait { controller.summaryLabel.text == "No walk yet" }
                    #expect(controller.summaryLabel.text == "No walk yet")
                    let path = Geometry<MultiLineStringZM>(locations: [(0..<4).map { location($0, elevation: 10 + $0) }])
                    try await database.write { db in
                        try RecordedWalk.insert { RecordedWalk(id: 1, path: path) }.execute(db)
                    }
                    await wait { controller.summaryLabel.text != "No walk yet" }
                    #expect(controller.summaryLabel.text == "333 m, and 3 m up")
                    let overlay = try #require(controller.mapView.overlays.first as? MKMultiPolyline)
                    #expect(controller.mapView.overlays.count == 1)
                    #expect(overlay.polylines.map(\.pointCount) == [4])
                    let rect = try #require(MKMapRect(containing: path))
                    #expect(controller.mapView.visibleMapRect.contains(rect))
                }
            }
        }

        @Test func theSimulatedWalkGoesUpAndThenDown() async throws {
            try await withController { controller, database in
                let hikes = try await database.read { try TimedHike.order(by: \.id).select(\.path).fetchAll($0) }
                controller.simulateButtonTapped()
                await controller.simulation?.value
                #expect(!controller.isRecording)
                controller.simulateButtonTapped()
                await controller.simulation?.value
                let walk = try #require(try await walk(of: controller, in: database))
                #expect(walk.path.coordinates == hikes.map(\.coordinates))
            }
        }

        @Test func generatesTheSQLInTheComment() {
            #expect(
                RecordedWalk.measured.query.debugDescription == """
                    SELECT "recordedWalks"."path" AS "path", \
                    ST_Length("recordedWalks"."path", 1) AS "length", \
                    (WITH RECURSIVE "parts"("part") AS (SELECT 1 UNION ALL SELECT "part" + 1 FROM "parts" \
                    WHERE "part" < ST_NumGeometries("recordedWalks"."path")) \
                    SELECT sum(UphillHeight(ST_GeometryN("recordedWalks"."path", "part"))) FROM "parts") AS "ascent"
                    FROM "recordedWalks"
                    """
            )
        }

        /// Some 111 meters to the north each second.
        private func location(_ index: Int, elevation: Int = 10, accuracy: Double = 5) -> CLLocation {
            CLLocation(
                coordinate: CLLocationCoordinate2D(latitude: 41.38 + Double(index) * 0.001, longitude: 2.17),
                altitude: Double(elevation),
                horizontalAccuracy: accuracy,
                verticalAccuracy: 3,
                timestamp: Date(timeIntervalSince1970: 1_000 + Double(index))
            )
        }

        private func walk(
            of controller: WalkRecorderViewController,
            in database: any DatabaseReader
        ) async throws -> MeasuredWalk? {
            await controller.saving?.value
            return try await database.read { try RecordedWalk.measured.fetchOne($0) }
        }

        private func withController(
            _ operation: (WalkRecorderViewController, any DatabaseWriter) async throws -> Void
        ) async throws {
            try await withDatabaseWriter { database in
                try await withDependencies {
                    $0.continuousClock = ImmediateClock()
                } operation: {
                    let controller = WalkRecorderViewController()
                    try await operation(controller, database)
                    await controller.saving?.value
                }
            }
        }
    }
#endif
