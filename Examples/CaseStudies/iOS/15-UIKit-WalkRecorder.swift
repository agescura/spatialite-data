#if os(iOS)
    import CoreLocation
    import Dependencies
    import IssueReporting
    import MapKit
    import SpatiaLiteMapKit
    import SpatiaLiteQueries
    import SQLiteData
    import SwiftUI

    private let readMe = """
        This case study demonstrates how to record a walk in an app of UIKit, from the delegate of a \
        `CLLocationManager`.

        Tap Record and walk, or simulate a walk to try it at home. Tap Pause, and then Record again: \
        the walk has a new part, and what is between both parts does not count. The walk stays in the \
        database until you record another one.

        To accomplish this, the controller keeps an array of `CLLocation` for each part, and \
        `Geometry(locations:)` makes the line, with the elevation and the time of each position. The \
        database measures it. The controller reads the result in `updateProperties()`, so UIKit calls \
        that method again each time that there is another one. The simulated walk goes the other way: \
        the `locations` of a line that is already in the database.
        """

    @Table
    struct RecordedWalk: Identifiable, Equatable {
        let id: Int
        var path: Geometry<MultiLineStringZM>
    }

    extension RecordedWalk {
        static func createTable(_ db: Database) throws {
            try #sql(
                """
                CREATE TABLE "recordedWalks" (
                    "id" INTEGER PRIMARY KEY NOT NULL
                )
                """
            )
            .execute(db)
            _ = try RecordedWalk.addGeometryColumn(\.path).fetchOne(db)
        }
    }

    @Selection
    struct MeasuredWalk: Equatable {
        var path: Geometry<MultiLineStringZM>
        var length: Double
        var ascent: Double
    }

    extension RecordedWalk {
        // The SQL, which goes through the parts one by one to add up what each one goes up:
        //
        // SELECT "recordedWalks"."path" AS "path",
        //   ST_Length("recordedWalks"."path", 1) AS "length",
        //   (
        //     WITH RECURSIVE "parts"("part") AS (
        //       SELECT 1 UNION ALL
        //       SELECT "part" + 1 FROM "parts" WHERE "part" < ST_NumGeometries("recordedWalks"."path")
        //     )
        //     SELECT sum(UphillHeight(ST_GeometryN("recordedWalks"."path", "part"))) FROM "parts"
        //   ) AS "ascent"
        // FROM "recordedWalks"
        static var measured: Select<MeasuredWalk, RecordedWalk, ()> {
            RecordedWalk.select {
                MeasuredWalk.Columns(path: $0.path, length: $0.path.length(), ascent: $0.path.ascent())
            }
        }
    }

    final class WalkRecorderViewController: UIViewController, CLLocationManagerDelegate, MKMapViewDelegate {
        let mapView = MKMapView()
        let summaryLabel = UILabel()
        private let recordButton = UIButton(configuration: .borderedProminent())
        private let simulateButton = UIButton(configuration: .bordered())
        private let manager = CLLocationManager()

        @FetchOne(RecordedWalk.measured, animation: .default) private var walk
        @Dependency(\.defaultDatabase) private var database
        @Dependency(\.continuousClock) private var clock

        /// The locations of each part. A pause starts another one.
        private var parts: [[CLLocation]] = []
        private var shownPath: Geometry<MultiLineStringZM>?
        private(set) var isRecording = false {
            didSet { setNeedsUpdateProperties() }
        }
        private var isDenied = false {
            didSet { setNeedsUpdateProperties() }
        }
        private(set) var saving: Task<Void, Never>?
        private(set) var simulation: Task<Void, Never>?

        override func viewDidLoad() {
            super.viewDidLoad()
            mapView.delegate = self
            mapView.region = Center.catalunya.region
            manager.delegate = self
            manager.activityType = .fitness
            recordButton.addAction(UIAction { [weak self] _ in self?.recordButtonTapped() }, for: .primaryActionTriggered)
            simulateButton.setTitle("Simulate", for: .normal)
            simulateButton.addAction(
                UIAction { [weak self] _ in self?.simulateButtonTapped() }, for: .primaryActionTriggered)
            layOut()
        }

        /// UIKit calls it again when something that it reads changes, as the body of a view of SwiftUI.
        override func updateProperties() {
            super.updateProperties()
            recordButton.setTitle(isRecording ? "Pause" : "Record", for: .normal)
            simulateButton.isEnabled = !isRecording
            summaryLabel.text =
                if isDenied {
                    "Allow the location of this app in Settings, or simulate a walk."
                } else if let walk {
                    "\(walk.length.formatted(.meters)), and \(walk.ascent.formatted(.meters)) up"
                } else {
                    "No walk yet"
                }
            show(walk?.path)
        }

        func recordButtonTapped() {
            simulation?.cancel()
            guard !isRecording else {
                manager.stopUpdatingLocation()
                isRecording = false
                return
            }
            startPart()
            // Without a permission, the delegate starts it when there is one.
            if manager.authorizationStatus == .notDetermined {
                manager.requestWhenInUseAuthorization()
            } else {
                manager.startUpdatingLocation()
            }
        }

        func startPart() {
            isDenied = false
            isRecording = true
            parts.append([])
        }

        func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
            guard isRecording, simulation == nil else { return }
            switch manager.authorizationStatus {
            case .authorizedAlways, .authorizedWhenInUse:
                manager.startUpdatingLocation()
            case .denied, .restricted:
                isRecording = false
                isDenied = true
            default:
                break
            }
        }

        func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
            guard isRecording else { return }
            parts[parts.count - 1] += locations.filter { $0.horizontalAccuracy <= 30 }
            save()
        }

        func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
            // It keeps trying if it does not know where the device is.
            switch (error as? CLError)?.code {
            case .locationUnknown: break
            case .denied:
                isRecording = false
                isDenied = true
            default: reportIssue(error)
            }
        }

        private func save() {
            // It leaves out the parts that are not a line yet, with less than two locations.
            let path = Geometry<MultiLineStringZM>(locations: parts)
            guard !path.coordinates.isEmpty else { return }
            saving = Task { [saving, database] in
                // One after another, or an older walk could be the last one.
                await saving?.value
                await withErrorReporting {
                    try await database.write { db in
                        try RecordedWalk.upsert { RecordedWalk(id: 1, path: path) }.execute(db)
                    }
                }
            }
        }

        /// The first time it goes up to the castle, and the next one it comes down.
        func simulateButtonTapped() {
            let hike = parts.count.isMultiple(of: 2) ? 1 : 2
            startPart()
            simulation = Task { [weak self, database, clock] in
                await withErrorReporting {
                    let path = try await database.read { db in
                        try TimedHike.find(hike).select(\.path).fetchOne(db)
                    }
                    for location in path?.locations ?? [] {
                        guard let self else { return }
                        self.locationManager(self.manager, didUpdateLocations: [location])
                        try await clock.sleep(for: .milliseconds(500))
                    }
                    self?.isRecording = false
                }
                self?.simulation = nil
            }
        }

        private func show(_ path: Geometry<MultiLineStringZM>?) {
            guard path != shownPath else { return }
            let isFirst = shownPath == nil
            shownPath = path
            mapView.removeOverlays(mapView.overlays)
            guard let path, let rect = MKMapRect(containing: path) else { return }
            mapView.addOverlay(MKMultiPolyline(path))
            // The map does not move with each position, but only when the walk leaves it.
            guard isFirst || !mapView.visibleMapRect.contains(rect) else { return }
            let padding = UIEdgeInsets(top: 60, left: 60, bottom: 60, right: 60)
            mapView.setVisibleMapRect(rect, edgePadding: padding, animated: !isFirst)
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
            let renderer = MKMultiPolylineRenderer(overlay: overlay)
            renderer.strokeColor = .systemBlue
            renderer.lineWidth = 5
            return renderer
        }

        private func layOut() {
            summaryLabel.font = .preferredFont(forTextStyle: .headline)
            summaryLabel.adjustsFontForContentSizeCategory = true
            summaryLabel.numberOfLines = 0
            summaryLabel.textAlignment = .center

            let buttons = UIStackView(arrangedSubviews: [recordButton, simulateButton])
            buttons.distribution = .fillEqually
            buttons.spacing = 12
            let controls = UIStackView(arrangedSubviews: [summaryLabel, buttons])
            controls.axis = .vertical
            controls.spacing = 12
            controls.isLayoutMarginsRelativeArrangement = true
            controls.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 12, leading: 16, bottom: 16, trailing: 16)
            view.fill(with: UIStackView(arrangedSubviews: [mapView, controls]))
        }
    }

    struct WalkRecorderView: View {
        var body: some View {
            Form {
                Section {
                    AboutView(readMe: readMe)
                }
                Section {
                    ViewController { WalkRecorderViewController() }
                        .frame(height: 450)
                        .listRowInsets(EdgeInsets())
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Record a walk")
        }
    }

    #Preview(
        traits: .dependencies {
            try $0.bootstrapDatabase()
        }
    ) {
        NavigationStack {
            WalkRecorderView()
        }
    }
#endif
