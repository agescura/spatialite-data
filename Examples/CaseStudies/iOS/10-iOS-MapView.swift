#if os(iOS)
    import Dependencies
    import IssueReporting
    import MapKit
    import SpatiaLiteMapKit
    import SpatiaLiteQueries
    import SQLiteData
    import SwiftUI

    private let readMe = """
        This case study demonstrates how to show geometries on an `MKMapView`, in an app of UIKit.

        Choose a district, or move the map. The bus stops only appear when the map is close, and only \
        the ones that are on the map are read from the database, out of 2,000.

        To accomplish this, all the districts are only one overlay, an `MKMultiPolygon`, and all the \
        routes are another one, an `MKMultiPolyline`. `MKMapRect(containing:)` is the rectangle of a \
        district. The delegate gives the map to two `MapViewChange` each time that it moves: one \
        knows when the map is close, and the other one when it shows another rectangle.
        """

    extension BusStop {
        // The SQL for a map between 41.38 and 41.39 degrees north, and 2.16 and 2.18 degrees east:
        //
        // SELECT "busStops"."id", "busStops"."location"
        // FROM "busStops"
        // WHERE (("busStops"."rowid" IN (
        //   SELECT "pkid" FROM (SELECT BuildMbr(2.16, 41.38, 2.18, 41.39, 4326) AS "frame")
        //   CROSS JOIN "idx_busStops_location"
        //   WHERE "xmin" <= MbrMaxX("frame") + 1e-7 AND "xmax" >= MbrMinX("frame") - 1e-7
        //   AND "ymin" <= MbrMaxY("frame") + 1e-7 AND "ymax" >= MbrMinY("frame") - 1e-7
        // ) AND "busStops"."rowid" IS NOT NULL))
        static func inside(_ frame: SearchFrame) -> Where<BusStop> {
            BusStop.where { $0.location.spatialIndexIntersects(frame) }
        }
    }

    final class CityMapViewController: UIViewController, MKMapViewDelegate {
        let mapView = MKMapView()
        private let database: any DatabaseReader
        private var stops: [BusStop.ID: MKPointAnnotation] = [:]
        private var showsStops = false
        private(set) var loading: Task<Void, Never>?

        // The delegate calls them many times each second, but the actions only run with another value.
        private lazy var closeness = MapViewChange { mapView in
            mapView.region.span.latitudeDelta < 0.05
        } action: { [weak self] isClose in
            self?.showsStops = isClose
        }
        private lazy var frame = MapViewChange { mapView in
            SearchFrame.region(mapView.region)
        } action: { [weak self] frame in
            self?.load(frame)
        }

        init(database: any DatabaseReader) {
            self.database = database
            super.init(nibName: nil, bundle: nil)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func loadView() {
            view = mapView
        }

        override func viewDidLoad() {
            super.viewDidLoad()
            mapView.delegate = self
            mapView.register(StopView.self, forAnnotationViewWithReuseIdentifier: StopView.identifier)
            withErrorReporting {
                let (districts, routes) = try database.read { db in
                    try (District.all.fetchAll(db), Route.all.fetchAll(db))
                }
                mapView.addOverlay(MKMultiPolygon(districts.map(\.boundary)))
                mapView.addOverlay(MKMultiPolyline(routes.map(\.path)))
            }
        }

        func show(_ district: District) {
            guard let rect = MKMapRect(containing: district.boundary) else { return }
            let padding = UIEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
            mapView.setVisibleMapRect(rect, edgePadding: padding, animated: view.window != nil)
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
            switch overlay {
            case let areas as MKMultiPolygon:
                let renderer = MKMultiPolygonRenderer(multiPolygon: areas)
                renderer.fillColor = .systemOrange.withAlphaComponent(0.2)
                renderer.strokeColor = .systemOrange
                renderer.lineWidth = 1
                return renderer
            case let lines as MKMultiPolyline:
                let renderer = MKMultiPolylineRenderer(multiPolyline: lines)
                renderer.strokeColor = .systemBlue
                renderer.lineWidth = 4
                return renderer
            default:
                return MKOverlayRenderer(overlay: overlay)
            }
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: any MKAnnotation) -> MKAnnotationView? {
            mapView.dequeueReusableAnnotationView(withIdentifier: StopView.identifier, for: annotation)
        }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            closeness.update(mapView)
            frame.update(mapView)
        }

        private func load(_ frame: SearchFrame) {
            // The map is already in another place, so what it was loading is not needed.
            loading?.cancel()
            guard showsStops else {
                show([])
                return
            }
            loading = Task {
                await withErrorReporting {
                    let stops = try await database.read { db in
                        try BusStop.inside(frame).fetchAll(db)
                    }
                    try Task.checkCancellation()
                    show(stops)
                }
            }
        }

        /// The stops that were already on the map stay as they are, and do not blink.
        private func show(_ visible: [BusStop]) {
            let gone = Set(stops.keys).subtracting(visible.map(\.id))
            mapView.removeAnnotations(gone.compactMap { stops.removeValue(forKey: $0) })
            for stop in visible where stops[stop.id] == nil {
                let annotation = MKPointAnnotation(stop.location, title: "Bus stop \(stop.id)")
                stops[stop.id] = annotation
                mapView.addAnnotation(annotation)
            }
        }
    }

    /// A small dot, because there can be more than 100 on the map. The map uses each view again for other stops.
    private final class StopView: MKAnnotationView {
        static let identifier = "stop"

        // An annotation view draws a symbol in black, also with a tint color, so the dot is an image.
        private static let dot = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
            UIColor.systemRed.setFill()
            context.cgContext.fillEllipse(in: context.format.bounds)
        }

        override init(annotation: (any MKAnnotation)?, reuseIdentifier: String?) {
            super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
            image = Self.dot
            canShowCallout = true
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
    }

    /// The view controller in an app of SwiftUI.
    struct CityMap: UIViewControllerRepresentable {
        let district: District?

        final class Coordinator {
            var district: District?
        }

        func makeCoordinator() -> Coordinator {
            Coordinator()
        }

        func makeUIViewController(context: Context) -> CityMapViewController {
            @Dependency(\.defaultDatabase) var database
            return CityMapViewController(database: database)
        }

        func updateUIViewController(_ controller: CityMapViewController, context: Context) {
            // SwiftUI also calls it for other changes, and then the map has to stay where it is.
            guard let district, district != context.coordinator.district else { return }
            context.coordinator.district = district
            controller.show(district)
        }
    }

    struct MapViewView: View {
        @State private var districtID: District.ID = 1
        @FetchAll(District.order(by: \.id)) private var districts

        var body: some View {
            Form {
                Section {
                    AboutView(readMe: readMe)
                }
                Section {
                    Picker("District", selection: $districtID) {
                        ForEach(districts) { district in
                            Text(district.name)
                        }
                    }
                    CityMap(district: districts.first { $0.id == districtID })
                        .frame(height: 400)
                        .listRowInsets(EdgeInsets())
                }
            }
            .formStyle(.grouped)
            .navigationTitle("A map of UIKit")
        }
    }

    #Preview(
        traits: .dependencies {
            try $0.bootstrapDatabase()
        }
    ) {
        NavigationStack {
            MapViewView()
        }
    }
#endif
