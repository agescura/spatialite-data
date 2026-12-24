#if os(visionOS)
    import Dependencies
    import MapKit
    import SpatiaLiteMapKit
    import SpatiaLiteQueries
    import SQLiteData
    import SwiftUI

    private let readMe = """
        This case study demonstrates how to search around a position that is not exact. Apple Vision \
        Pro has no GPS: it finds out where it is from the Wi-Fi networks, and it can be wrong by a \
        hundred meters.

        Use the pickers to choose the radius and the position: one that is exact, one that is not, or \
        the one of your device. The places in green are inside the radius for sure. The ones in \
        orange may be inside or outside, because of the error, which the gray ring shows.

        To accomplish this, `Position` has the `horizontalAccuracy` of Core Location. \
        `isWithin(meters:of:)` finds everything that may be inside: the radius plus the error. Then \
        `distance(to:)` tells which places are sure: the ones that are closer than the radius minus \
        the error.
        """

    @Selection
    struct ProbablePlace: Identifiable, Equatable {
        let id: Place.ID
        let name: String
        let location: Geometry<SpatiaLiteQueries.Point>
        let distance: Double
        let isSure: Bool
    }

    extension Place {
        // The SQL for 500 meters around Plaça de Catalunya, with an error of 100 meters:
        //
        // SELECT "places"."id" AS "id", "places"."name" AS "name", "places"."location" AS "location",
        //   ST_Distance("places"."location", MakePoint(2.17, 41.387, 4326), 1) AS "distance",
        //   (ST_Distance("places"."location", MakePoint(2.17, 41.387, 4326), 1)) <= (400.0) AS "isSure"
        // FROM "places"
        // WHERE ((("places"."rowid" IN (
        //   SELECT "pkid" FROM (SELECT BuildCircleMbr(2.17, 41.387, 0.007232438372456724, 4326) AS "frame")
        //   CROSS JOIN "idx_places_location"
        //   WHERE "xmin" <= MbrMaxX("frame") + 1e-12 AND "xmax" >= MbrMinX("frame") - 1e-12
        //   AND "ymin" <= MbrMaxY("frame") + 1e-12 AND "ymax" >= MbrMinY("frame") - 1e-12
        // ) AND "places"."rowid" IS NOT NULL)) AND (
        //   PtDistWithin("places"."location", MakePoint(2.17, 41.387, 4326), 600.0, 1)
        // ))
        // ORDER BY ST_Distance("places"."location", MakePoint(2.17, 41.387, 4326), 1)
        static func near(
            _ position: Position,
            meters: Double
        ) -> Select<ProbablePlace, Place, ()> {
            let point = Geometry<SpatiaLiteQueries.Point>(position.coordinate)
            return
                Place
                .where {
                    $0.location.isWithin(meters: meters + position.accuracy, of: position.coordinate)
                }
                .order { $0.location.distance(to: point) }
                .select {
                    ProbablePlace.Columns(
                        id: $0.id,
                        name: $0.name,
                        location: $0.location,
                        distance: $0.location.distance(to: point),
                        isSure: $0.location.distance(to: point).lte(meters - position.accuracy)
                    )
                }
        }
    }

    @Observable
    final class ApproximateLocationModel {
        enum Source: String, CaseIterable {
            case exact = "Simulated, 5 m of error"
            case approximate = "Simulated, 100 m of error"
            case device = "This device"
        }

        var source = Source.approximate
        var meters = 500.0
        private(set) var position: Position?
        private(set) var isDenied = false

        @ObservationIgnored @FetchAll var places: [ProbablePlace]
        @ObservationIgnored @Dependency(LocationClient.self) private var locationClient

        func sourceChanged() async {
            isDenied = false
            position = nil
            switch source {
            case .exact:
                position = Position(coordinate: Center.catalunya.coordinate, accuracy: 5)
            case .approximate:
                position = Position(coordinate: Center.catalunya.coordinate, accuracy: 100)
            case .device:
                do {
                    for try await position in locationClient.positions(false) {
                        self.position = position
                    }
                } catch LocationError.denied {
                    isDenied = true
                } catch {
                    reportIssue(error)
                }
            }
        }

        func queryChanged() async {
            await withErrorReporting {
                guard let position else { return }
                try await $places.load(Place.near(position, meters: meters), animation: .default)
            }
        }
    }

    struct ApproximateLocationView: View {
        @State private var model = ApproximateLocationModel()

        private struct Query: Equatable {
            var position: Position?
            var meters: Double
        }

        var body: some View {
            Form {
                Section {
                    AboutView(readMe: readMe)
                }
                Section {
                    Picker("Position", selection: $model.source) {
                        ForEach(ApproximateLocationModel.Source.allCases, id: \.self) { source in
                            Text(source.rawValue)
                        }
                    }
                    Picker("Radius", selection: $model.meters) {
                        ForEach([250.0, 500, 1_000], id: \.self) { meters in
                            Text("\(Int(meters)) m")
                        }
                    }
                } footer: {
                    if model.isDenied {
                        Text("Allow the location in Settings, or choose a simulated position.")
                    }
                }
                if let position = model.position {
                    Section("\(Int(model.meters)) m, ± \(Int(position.accuracy.rounded())) m") {
                        Map(position: .constant(.region(region(position))), interactionModes: []) {
                            MapCircle(
                                center: CLLocationCoordinate2D(position.coordinate),
                                radius: model.meters + position.accuracy
                            )
                            .foregroundStyle(.gray.opacity(0.4))
                            MapCircle(
                                center: CLLocationCoordinate2D(position.coordinate),
                                radius: max(model.meters - position.accuracy, 0)
                            )
                            .foregroundStyle(.green.opacity(0.3))
                            ForEach(model.places) { place in
                                Marker(
                                    place.name,
                                    coordinate: CLLocationCoordinate2D(place.location.coordinates)
                                )
                                .tint(place.isSure ? .green : .orange)
                            }
                        }
                        .frame(height: .mapHeight)
                        ForEach(model.places) { place in
                            LabeledContent {
                                Text("\(Int(place.distance.rounded())) m")
                            } label: {
                                Label(
                                    place.name,
                                    systemImage: place.isSure
                                        ? "checkmark.circle.fill" : "questionmark.circle.fill"
                                )
                                .foregroundStyle(place.isSure ? .green : .orange)
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Approximate location")
            .task(id: model.source) { await model.sourceChanged() }
            .task(id: Query(position: model.position, meters: model.meters)) {
                await model.queryChanged()
            }
        }

        private func region(_ position: Position) -> MKCoordinateRegion {
            let meters = (model.meters + position.accuracy) * 2.4
            return MKCoordinateRegion(
                center: CLLocationCoordinate2D(position.coordinate),
                latitudinalMeters: meters,
                longitudinalMeters: meters
            )
        }
    }

    #Preview(
        traits: .dependencies {
            try $0.bootstrapDatabase()
        }
    ) {
        NavigationStack {
            ApproximateLocationView()
        }
    }
#endif
