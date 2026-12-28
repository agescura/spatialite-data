#if os(macOS)
    import AppKit
    import MapKit
    import SpatiaLiteMapKit
    import SpatiaLiteQueries
    import SwiftUI
    import Testing

    // A Map of SwiftUI has an MKMapView inside. The tests look at it to know what an update of a view costs: if an overlay is
    // still the same object, the map did not have to make it and to draw it again.
    @MainActor
    @Suite(.serialized)
    struct UpdateTests {
        @available(macOS 14.0, *)
        @Test func theSameGeometryIsNotMadeAgain() async throws {
            let model = Model()
            let lines = Geometry<MultiLineString>((0..<3).map(line))
            let area = Geometry<SpatiaLiteQueries.Polygon>([line(0) + line(1).reversed() + line(0).prefix(1)])
            let (window, mapView) = try await show(model) {
                MapGeometry(lines).stroke(.blue, lineWidth: 2)
                MapGeometry(area).foregroundStyle(.red)
            }
            defer { window.close() }
            let overlays = mapView.overlays
            #expect(overlays.count == 4)
            model.updates += 1
            await settle()
            #expect(areTheSame(mapView.overlays, overlays))
        }

        @available(macOS 14.0, *)
        @Test func aListOnlyChangesWithItsGeometries() async throws {
            let model = Model()
            let (window, mapView) = try await show(model) {
                MapGeometries(model.streets, geometry: \.path).stroke(model.color, lineWidth: 2)
            }
            defer { window.close() }
            let overlays = mapView.overlays
            #expect(overlays.count == 4)

            // The query gives the same rows again, with another name.
            model.streets = (0..<4).map { Street(id: $0, name: "New", path: Geometry(line($0))) }
            await settle()
            #expect(areTheSame(mapView.overlays, overlays))

            model.streets[1].path = Geometry(line(7))
            model.streets.removeLast()
            await wait { mapView.overlays.count == 3 }
            #expect(mapView.overlays.count == 3)
            #expect(mapView.overlays.contains { abs($0.coordinate.latitude - 41.45) < 1e-6 })
        }

        @available(macOS 14.0, *)
        @Test func anotherColorIsDrawn() async throws {
            let model = Model()
            let (window, mapView) = try await show(model) {
                MapGeometries(model.streets, geometry: \.path).stroke(model.color, lineWidth: 2)
            }
            defer { window.close() }
            func red() throws -> CGFloat {
                let overlay = try #require(mapView.overlays.first)
                let renderer = try #require(mapView.renderer(for: overlay) as? MKOverlayPathRenderer)
                return try #require(renderer.strokeColor?.usingColorSpace(.sRGB)).redComponent
            }
            #expect(try red() < 0.5)
            model.color = .red
            await wait { (try? red()) ?? 0 > 0.5 }
            #expect(try red() > 0.5)
        }

        @available(macOS 14.0, *)
        @Test func aRowWithoutAGeometryDrawsNothing() async throws {
            let model = Model()
            let (window, mapView) = try await show(model) {
                MapGeometries(model.streets) { street in street.id == 2 ? street.path : nil }
            }
            defer { window.close() }
            #expect(mapView.overlays.count == 1)
        }

        @available(macOS 14.0, *)
        @Test func theActionsRunWhenTheMapMoves() async throws {
            let model = Model()
            let (window, mapView) = try await show(model) {
                MapGeometries(model.streets, geometry: \.path)
            } modifiers: { map in
                map
                    .onMapCameraChange(for: Bool.self) { context in
                        context.region.span.latitudeDelta < 0.05
                    } action: { isClose in
                        model.answers.append(isClose)
                    }
                    .onSearchFrameChange { frame in
                        model.frames.append(frame)
                        do { try await Task.sleep(for: .seconds(60)) } catch { model.cancelled += 1 }
                    }
            }
            defer { window.close() }
            model.answers = []
            model.frames = []
            model.cancelled = 0
            let bodies = model.bodies
            for (index, latitudeDelta) in [0.3, 0.2, 0.02, 0.01, 0.2].enumerated() {
                mapView.setRegion(
                    MKCoordinateRegion(
                        center: CLLocationCoordinate2D(latitude: 41.4, longitude: 2.17),
                        span: MKCoordinateSpan(latitudeDelta: latitudeDelta, longitudeDelta: latitudeDelta)
                    ),
                    animated: false
                )
                await wait { model.frames.count > index && model.cancelled > index }
            }
            await settle()
            #expect(model.answers.suffix(2) == [true, false])
            #expect(model.answers.count <= 3)
            #expect(model.frames.count == 5)
            // Each frame cancels what the one before was loading.
            #expect(model.cancelled == 5)
            // And the view with the map did not update.
            #expect(model.bodies == bodies)
        }
    }

    private struct Street: Identifiable {
        let id: Int
        var name = ""
        var path: Geometry<LineString>
    }

    @available(macOS 14.0, *)
    @MainActor
    @Observable
    private final class Model {
        var updates = 0
        @ObservationIgnored var bodies = 0
        var streets = (0..<4).map { Street(id: $0, path: Geometry(line($0))) }
        var color = Color.blue
        var frames: [SearchFrame] = []
        var answers: [Bool] = []
        var cancelled = 0
    }

    private func line(_ index: Int) -> [Coordinate] {
        (0..<3).map { Coordinate(latitude: 41.38 + Double(index) * 0.01, longitude: 2.16 + Double($0) * 0.01) }
    }

    @available(macOS 14.0, *)
    private struct Host<Content: MapContent, Modified: View>: View {
        let model: Model
        @MapContentBuilder let content: () -> Content
        let modifiers: (AnyView) -> Modified

        var body: some View {
            let _ = model.bodies += 1
            VStack {
                Text("\(model.updates)")
                modifiers(AnyView(Map { content() }))
            }
        }
    }

    @available(macOS 14.0, *)
    @MainActor
    private func show(
        _ model: Model,
        @MapContentBuilder _ content: @escaping () -> some MapContent
    ) async throws -> (NSWindow, MKMapView) {
        try await show(model, content) { $0 }
    }

    @available(macOS 14.0, *)
    @MainActor
    private func show<Content: MapContent>(
        _ model: Model,
        @MapContentBuilder _ content: @escaping () -> Content,
        modifiers: @escaping (AnyView) -> some View
    ) async throws -> (NSWindow, MKMapView) {
        let view = NSHostingView(rootView: Host(model: model, content: content, modifiers: modifiers))
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 300, height: 400), styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderFrontRegardless()
        await wait { mapView(in: view)?.overlays.isEmpty == false }
        await settle()
        return (window, try #require(mapView(in: view)))
    }

    /// A moment, to see that nothing happens.
    private func settle() async {
        try? await Task.sleep(for: .milliseconds(150))
    }

    /// Until something happens. A busy computer can need some seconds, and then the test says what is missing.
    @MainActor
    private func wait(until isDone: () -> Bool) async {
        for _ in 0..<500 where !isDone() {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    /// The test has the first overlays, so another one cannot be in the same place of the memory.
    private func areTheSame(_ overlays: [any MKOverlay], _ others: [any MKOverlay]) -> Bool {
        overlays.count == others.count && zip(overlays, others).allSatisfy { $0 === $1 }
    }

    @MainActor
    private func mapView(in view: NSView) -> MKMapView? {
        (view as? MKMapView) ?? view.subviews.lazy.compactMap { mapView(in: $0) }.first
    }
#endif
