#if !os(watchOS)
    import MapKit
    import SpatiaLiteMapKit
    import SpatiaLiteQueries
    import Testing

    @MainActor
    struct ChangeTests {
        private let mapView = MKMapView(frame: CGRect(x: 0, y: 0, width: 300, height: 400))

        private func show(_ latitudeDelta: Double) {
            mapView.region = MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: 41.4, longitude: 2.17),
                span: MKCoordinateSpan(latitudeDelta: latitudeDelta, longitudeDelta: latitudeDelta / 2)
            )
        }

        @Test func theActionOnlyRunsWithAnotherValue() {
            var answers: [Bool] = []
            let closeness = MapViewChange { mapView in
                mapView.region.span.latitudeDelta < 0.05
            } action: { isClose in
                answers.append(isClose)
            }
            for latitudeDelta in [0.4, 0.3, 0.2, 0.03, 0.02, 0.01, 0.2, 0.3] {
                show(latitudeDelta)
                closeness.update(mapView)
            }
            #expect(answers == [false, true, false])
        }

        // The first value is always new, also if it is nil.
        @Test func aValueCanBeMissing() {
            var names: [String?] = []
            var name: String?
            let change = MapViewChange { _ in name } action: { names.append($0) }
            change.update(mapView)
            change.update(mapView)
            name = "Gràcia"
            change.update(mapView)
            name = nil
            change.update(mapView)
            #expect(names == [nil, "Gràcia", nil])
        }

        @Test func aFrameIsNewWhenTheMapMoves() {
            var frames: [SearchFrame] = []
            let change = MapViewChange { SearchFrame.region($0.region) } action: { frames.append($0) }
            show(0.2)
            change.update(mapView)
            change.update(mapView)
            #expect(frames == [.region(mapView.region)])
            show(0.1)
            change.update(mapView)
            #expect(frames.count == 2)
            #expect(frames.last == .region(mapView.region))
        }
    }
#endif
