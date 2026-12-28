#if os(iOS)
    import Dependencies
    import IssueReporting
    import MapKit
    import SpatiaLiteMapKit
    import SpatiaLiteQueries
    import SQLiteData
    import SwiftUI

    private let readMe = """
        This case study demonstrates how to choose a point with an `MKMapView`, as when you ask for a \
        taxi: the pin stays in the middle, and you move the map.

        Move the map slowly. While your finger is on it, the text says the district and the closest \
        place, and the circle reaches that place. The last line counts how many times the map moved, \
        and how many of them asked the database. Come closer with two fingers, and there are fewer.

        To accomplish this, the delegate gives the map to a `MapViewChange` in \
        `mapViewDidChangeVisibleRegion(_:)`, many times each second. Its value is the coordinate in \
        the middle, rounded to some 10 meters, so the movements that are smaller do not ask the \
        database. If the map moves again before the answer, that search is cancelled. \
        `MKCircle(center:radius:)` and `MKPointAnnotation(_:title:)` take the coordinates and the \
        points of the database.
        """

    struct PickedPoint: Equatable {
        var district: String?
        var place: NearestPlace?
    }

    extension District {
        // The SQL for the name of the district around Plaça de Catalunya:
        //
        // SELECT "districts"."name"
        // FROM "districts"
        // WHERE (ST_Intersects("districts"."boundary", MakePoint(2.17, 41.387, 4326)) = 1)
        static func around(_ point: Coordinate) -> Where<District> {
            District.where { $0.boundary.covers(Geometry<SpatiaLiteQueries.Point>(point)) }
        }
    }

    extension Coordinate {
        /// The same place for all the coordinates in some 10 meters.
        var rounded: Coordinate {
            Coordinate(latitude: (latitude * 10_000).rounded() / 10_000, longitude: (longitude * 10_000).rounded() / 10_000)
        }
    }

    final class PointPickerViewController: UIViewController, MKMapViewDelegate {
        let mapView = MKMapView()
        let pointLabel = UILabel()
        private let countsLabel = UILabel()
        private let pin = UIImageView(
            image: UIImage(systemName: "mappin", withConfiguration: UIImage.SymbolConfiguration(pointSize: 36))
        )

        @Dependency(\.defaultDatabase) private var database
        private(set) var movements = 0
        private(set) var searches = 0
        private(set) var loading: Task<Void, Never>?

        private lazy var center = MapViewChange { mapView in
            Coordinate(mapView.centerCoordinate).rounded
        } action: { [weak self] center in
            self?.load(center)
        }

        override func viewDidLoad() {
            super.viewDidLoad()
            mapView.delegate = self
            mapView.region = Center.catalunya.region
            withErrorReporting {
                let places = try database.read { try Place.all.fetchAll($0) }
                mapView.addAnnotations(places.map { MKPointAnnotation($0.location, title: $0.name) })
            }
            layOut()
        }

        // It is called while the map moves, and not only at the end as mapView(_:regionDidChangeAnimated:).
        func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
            movements += 1
            center.update(mapView)
            countsLabel.text = "Movements: \(movements), searches: \(searches)"
        }

        private func load(_ center: Coordinate) {
            searches += 1
            loading?.cancel()
            loading = Task {
                await withErrorReporting {
                    let point = try await database.read { db in
                        try PickedPoint(
                            district: District.around(center).select(\.name).fetchOne(db),
                            place: Place.nearest(1, to: center).fetchOne(db)
                        )
                    }
                    try Task.checkCancellation()
                    show(point, at: center)
                }
            }
        }

        private func show(_ point: PickedPoint, at center: Coordinate) {
            let district = point.district ?? "Out of the districts"
            mapView.removeOverlays(mapView.overlays)
            guard let place = point.place else {
                pointLabel.text = district
                return
            }
            pointLabel.text = "\(district)\n\(place.name), \(Int(place.distance.rounded())) m"
            mapView.addOverlay(MKCircle(center: center, radius: place.distance))
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
            let renderer = MKCircleRenderer(overlay: overlay)
            renderer.fillColor = .systemBlue.withAlphaComponent(0.1)
            renderer.strokeColor = .systemBlue
            renderer.lineWidth = 1
            return renderer
        }

        private func layOut() {
            pointLabel.font = .preferredFont(forTextStyle: .headline)
            countsLabel.font = .preferredFont(forTextStyle: .footnote)
            countsLabel.textColor = .secondaryLabel
            for label in [pointLabel, countsLabel] {
                label.adjustsFontForContentSizeCategory = true
                label.numberOfLines = 0
                label.textAlignment = .center
            }
            let texts = UIStackView(arrangedSubviews: [pointLabel, countsLabel])
            texts.axis = .vertical
            texts.spacing = 8
            texts.isLayoutMarginsRelativeArrangement = true
            texts.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 12, leading: 16, bottom: 16, trailing: 16)
            view.fill(with: UIStackView(arrangedSubviews: [mapView, texts]))

            // The tip of the pin is in the middle of the map, and the pin does not take the touches.
            pin.tintColor = .label
            pin.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(pin)
            NSLayoutConstraint.activate([
                pin.centerXAnchor.constraint(equalTo: mapView.centerXAnchor),
                pin.bottomAnchor.constraint(equalTo: mapView.centerYAnchor),
            ])
        }
    }

    struct PointPickerView: View {
        var body: some View {
            Form {
                Section {
                    AboutView(readMe: readMe)
                }
                Section {
                    ViewController { PointPickerViewController() }
                        .frame(height: 500)
                        .listRowInsets(EdgeInsets())
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Choose a point")
        }
    }

    #Preview(
        traits: .dependencies {
            try $0.bootstrapDatabase()
        }
    ) {
        NavigationStack {
            PointPickerView()
        }
    }
#endif
