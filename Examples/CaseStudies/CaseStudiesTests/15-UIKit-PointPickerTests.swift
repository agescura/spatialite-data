#if os(iOS)
    import MapKit
    import SpatiaLiteMapKit
    import SpatiaLiteQueries
    import SQLiteData
    import Testing

    @testable import CaseStudies

    @MainActor
    struct PointPickerTests {
        @Test func saysWhereTheMiddleOfTheMapIs() async throws {
            try await withController { controller in
                await move(controller, to: Center.sagradaFamilia.coordinate)
                #expect(controller.pointLabel.text == "Eixample\nSagrada Família, 0 m")

                // To the north, some 111 meters.
                await move(controller, to: Coordinate(latitude: 41.4046, longitude: 2.1744))
                #expect(controller.pointLabel.text == "Eixample\nSagrada Família, 111 m")
                let circle = try #require(controller.mapView.overlays.first as? MKCircle)
                #expect(controller.mapView.overlays.count == 1)
                #expect(abs(circle.radius - 111) < 1)
                #expect(abs(circle.coordinate.latitude - 41.4046) < 1e-6)

                await move(controller, to: Coordinate(latitude: 41.30, longitude: 2.30))
                #expect(controller.pointLabel.text == "Out of the districts")
                #expect(controller.mapView.overlays.isEmpty)
            }
        }

        @Test func aSmallMovementDoesNotAskTheDatabase() async throws {
            try await withController { controller in
                await move(controller, to: Coordinate(latitude: 41.3870, longitude: 2.1700))
                let (movements, searches) = (controller.movements, controller.searches)
                for step in 1...4 {
                    await move(controller, to: Coordinate(latitude: 41.3870 + Double(step) * 0.000_01, longitude: 2.1700))
                }
                #expect(controller.movements == movements + 4)
                #expect(controller.searches == searches)
                await move(controller, to: Coordinate(latitude: 41.3872, longitude: 2.1700))
                #expect(controller.searches == searches + 1)
            }
        }

        @Test func allThePlacesAreOnTheMap() async throws {
            try await withController { controller in
                #expect(controller.mapView.annotations.count == 8)
            }
        }

        @Test func generatesTheSQLInTheComment() {
            #expect(
                District.around(Center.catalunya.coordinate).select(\.name).query.debugDescription == """
                    SELECT "districts"."name"
                    FROM "districts"
                    WHERE (ST_Intersects("districts"."boundary", MakePoint(2.17, 41.387, 4326)) = 1)
                    """
            )
        }

        private func move(_ controller: PointPickerViewController, to center: Coordinate) async {
            controller.mapView.centerCoordinate = CLLocationCoordinate2D(center)
            controller.mapViewDidChangeVisibleRegion(controller.mapView)
            await controller.loading?.value
        }

        private func withController(_ operation: (PointPickerViewController) async throws -> Void) async throws {
            try await withDatabaseWriter { database in
                let controller = PointPickerViewController()
                controller.view.frame = CGRect(x: 0, y: 0, width: 360, height: 500)
                controller.view.layoutIfNeeded()
                // The tests say when the map moves, and not the map.
                controller.mapView.delegate = nil
                await controller.loading?.value
                try await operation(controller)
            }
        }
    }
#endif
