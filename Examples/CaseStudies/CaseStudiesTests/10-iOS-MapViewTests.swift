#if os(iOS)
    import MapKit
    import SpatiaLiteMapKit
    import SpatiaLiteQueries
    import SQLiteData
    import Testing

    @testable import CaseStudies

    @MainActor
    struct MapViewTests {
        @Test func allTheRowsAreTwoOverlays() async throws {
            try await withController { controller, _ in
                let overlays = controller.mapView.overlays
                #expect(overlays.count == 2)
                #expect(overlays.compactMap { $0 as? MKMultiPolygon }.first?.polygons.count == 3)
                #expect(overlays.compactMap { $0 as? MKMultiPolyline }.first?.polylines.count == 3)
                let renderers = overlays.map { controller.mapView(controller.mapView, rendererFor: $0) }
                #expect(renderers.contains { $0 is MKMultiPolygonRenderer })
                #expect(renderers.contains { $0 is MKMultiPolylineRenderer })
            }
        }

        @Test func onlyTheStopsOnTheMapAreLoaded() async throws {
            try await withController { controller, database in
                let district = try #require(try await database.read { try District.find(1).fetchOne($0) })
                controller.show(district)
                let first = try await stops(of: controller, in: database)
                #expect(first.count > 20)
                #expect(first.count < 400)

                controller.mapView.centerCoordinate.longitude += 0.01
                let second = try await stops(of: controller, in: database)
                let still = Set(first.keys).intersection(second.keys)
                #expect(!still.isEmpty)
                #expect(still.count < first.count)
                #expect(still.count < second.count)
                // The ones that are still on the map are the same objects, so they do not blink.
                #expect(still.allSatisfy { first[$0] === second[$0] })
            }
        }

        @Test func eachDistrictIsCloseEnoughForItsStops() async throws {
            try await withController { controller, database in
                for district in try await database.read({ try District.all.fetchAll($0) }) {
                    controller.show(district)
                    #expect(try await !stops(of: controller, in: database).isEmpty, "\(district.name)")
                }
            }
        }

        // An annotation view draws a symbol in black, and not in its color.
        @Test func aStopIsADotWithAColor() async throws {
            try await withController { controller, _ in
                let annotation = MKPointAnnotation(Center.catalunya.coordinate, title: "Bus stop")
                let view = try #require(controller.mapView(controller.mapView, viewFor: annotation))
                #expect(try #require(view.image).isSymbolImage == false)
                #expect(view.canShowCallout)
            }
        }

        @Test func aFarMapHasNoStops() async throws {
            try await withController { controller, database in
                let district = try #require(try await database.read { try District.find(1).fetchOne($0) })
                controller.show(district)
                #expect(try await !stops(of: controller, in: database).isEmpty)
                controller.mapView.region.span = MKCoordinateSpan(latitudeDelta: 0.5, longitudeDelta: 0.5)
                controller.mapView(controller.mapView, regionDidChangeAnimated: false)
                await controller.loading?.value
                #expect(controller.mapView.annotations.isEmpty)
            }
        }

        @Test func generatesTheSQLInTheComment() {
            let frame = SearchFrame.box(
                southWest: Coordinate(latitude: 41.38, longitude: 2.16),
                northEast: Coordinate(latitude: 41.39, longitude: 2.18)
            )
            #expect(
                BusStop.inside(frame).query.debugDescription == """
                    SELECT "busStops"."id", "busStops"."location"
                    FROM "busStops"
                    WHERE (("busStops"."rowid" IN (\
                    SELECT "pkid" FROM (SELECT BuildMbr(2.16, 41.38, 2.18, 41.39, 4326) AS "frame") \
                    CROSS JOIN "idx_busStops_location" \
                    WHERE "xmin" <= MbrMaxX("frame") + 1e-7 AND "xmax" >= MbrMinX("frame") - 1e-7 \
                    AND "ymin" <= MbrMaxY("frame") + 1e-7 AND "ymax" >= MbrMinY("frame") - 1e-7\
                    ) AND "busStops"."rowid" IS NOT NULL))
                    """
            )
        }

        /// The stops on the map, which have to be the ones that the database finds in its region.
        private func stops(
            of controller: CityMapViewController,
            in database: any DatabaseReader
        ) async throws -> [String: MKPointAnnotation] {
            controller.mapView(controller.mapView, regionDidChangeAnimated: false)
            // The map can say once more that it has moved, and then there is another task.
            var loaded: Task<Void, Never>?
            while let loading = controller.loading, loading != loaded {
                await loading.value
                loaded = loading
            }
            // Nothing can move between these two lines, because there is no await.
            let frame = SearchFrame.region(controller.mapView.region)
            let annotations = controller.mapView.annotations.compactMap { $0 as? MKPointAnnotation }
            let ids = try await database.read { try BusStop.inside(frame).fetchAll($0) }.map(\.id)
            #expect(Set(annotations.compactMap(\.title)) == Set(ids.map { "Bus stop \($0)" }))
            return Dictionary(uniqueKeysWithValues: annotations.map { ($0.title ?? "", $0) })
        }

        private func withController(
            _ operation: (CityMapViewController, any DatabaseWriter) async throws -> Void
        ) async throws {
            try await withDatabaseWriter { database in
                let controller = CityMapViewController(database: database)
                controller.view.frame = CGRect(x: 0, y: 0, width: 360, height: 400)
                controller.view.layoutIfNeeded()
                try await operation(controller, database)
                await controller.loading?.value
            }
        }
    }
#endif
