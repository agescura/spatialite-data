#if os(iOS)
    import Dependencies
    import Foundation
    import IssueReporting
    import SpatiaLiteQueries
    import SQLiteData
    import SwiftUI

    private let readMe = """
        This case study demonstrates how to point an arrow at the closest place while you walk and \
        turn around.

        Turn the iPhone, and the arrow keeps pointing at the place. Walk, and the place changes when \
        another one is closer. To try it at home, simulate a walk from Plaça de Catalunya to the sea \
        and use the slider to turn around.

        To accomplish this, every new position asks the database for one place with \
        `nearest(_:to:within:by:)`. In the same query, `distance(to:)` says how far away it is, and \
        `bearing(to:)` in which direction. The arrow is the bearing minus the heading that \
        `startUpdatingHeading` gives.
        """

    @Selection
    struct Destination: Equatable {
        let name: String
        let distance: Double
        /// It is `nil` when you are there.
        let bearing: Double?
    }

    extension Place {
        // The SQL from Plaça de Catalunya, where point is MakePoint(2.17, 41.387, 4326):
        //
        // SELECT "places"."name" AS "name", ST_Distance("places"."location", point, 1) AS "distance",
        //   (SELECT degrees(atan2("x", "y")) + 360 * ("x" < 0) FROM (
        //     SELECT sin("turn") * cos("end") AS "x",
        //       cos("start") * sin("end") - sin("start") * cos("end") * cos("turn") AS "y"
        //     FROM (SELECT radians(ST_Y(point)) AS "start", radians(ST_Y("places"."location")) AS "end",
        //       radians(ST_X("places"."location") - ST_X(point)) AS "turn")
        //   ) WHERE "x" <> 0 OR "y" <> 0) AS "bearing"
        // FROM "places"
        // WHERE ((("places"."rowid" IN (
        //   SELECT "pkid" FROM (SELECT BuildCircleMbr(2.17, 41.387, 0.06027032455902142, 4326) AS "frame")
        //   CROSS JOIN "idx_places_location"
        //   WHERE "xmin" <= MbrMaxX("frame") + 1e-12 AND "xmax" >= MbrMinX("frame") - 1e-12
        //   AND "ymin" <= MbrMaxY("frame") + 1e-12 AND "ymax" >= MbrMinY("frame") - 1e-12
        // ) AND "places"."rowid" IS NOT NULL)) AND (
        //   PtDistWithin("places"."location", point, 5000.0, 1)
        // ))
        // ORDER BY ST_Distance("places"."location", point, 1)
        // LIMIT 1
        static func destination(from position: Coordinate) -> Select<Destination, Place, ()> {
            let point = Geometry<SpatiaLiteQueries.Point>(position)
            return Place
                .nearest(1, to: position, within: 5_000, by: \.location)
                .select {
                    Destination.Columns(
                        name: $0.name,
                        distance: $0.location.distance(to: point),
                        bearing: point.bearing(to: $0.location)
                    )
                }
        }
    }

    @Observable
    final class CompassModel {
        var isSimulated = false
        var simulatedHeading = 0.0
        private(set) var position: Coordinate?
        private(set) var measuredHeading: Double?
        private(set) var isDenied = false

        @ObservationIgnored @FetchOne var destination: Destination?
        @ObservationIgnored @Dependency(LocationClient.self) private var location
        @ObservationIgnored @Dependency(HeadingClient.self) private var heading

        var bearing: Double? {
            destination.map { $0.bearing ?? 0 }
        }

        /// How much the arrow turns from the top of the screen.
        var arrow: Double? {
            bearing.map { $0 - (isSimulated ? simulatedHeading : measuredHeading ?? 0) }
        }

        func task() async {
            isDenied = false
            async let positions: Void = followPosition()
            async let headings: Void = followHeading()
            _ = await (positions, headings)
        }

        private func followPosition() async {
            let location = isSimulated ? .simulated(.walk) : location
            do {
                for try await position in location.positions(false) {
                    try await $destination.load(
                        Place.destination(from: position.coordinate),
                        animation: .default
                    )
                    self.position = position.coordinate
                }
            } catch is CancellationError {
            } catch LocationError.denied {
                isDenied = true
            } catch {
                reportIssue(error)
            }
        }

        private func followHeading() async {
            guard !isSimulated else { return }
            for await degrees in heading.headings() {
                measuredHeading = degrees
            }
        }
    }

    struct CompassView: View {
        @State private var model = CompassModel()
        @State private var arrow = 0.0

        var body: some View {
            Form {
                Section {
                    AboutView(readMe: readMe)
                }
                Section {
                    Toggle("Simulate a walk", isOn: $model.isSimulated)
                    if model.isSimulated {
                        LabeledContent("Heading") {
                            Slider(value: $model.simulatedHeading, in: 0...359)
                        }
                    }
                } footer: {
                    if model.isDenied {
                        Text("Allow the location of this app in Settings, or simulate a walk.")
                    }
                }
                if let destination = model.destination, let bearing = model.bearing {
                    Section {
                        Image(systemName: "location.north.fill")
                            .font(.system(size: 120))
                            .foregroundStyle(.blue)
                            .rotationEffect(.degrees(arrow))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 40)
                            .accessibilityHidden(true)
                        LabeledContent("Closest place", value: destination.name)
                        LabeledContent("Distance", value: "\(Int(destination.distance.rounded())) m")
                        LabeledContent("Direction from the north", value: "\(Int(bearing.rounded()))°")
                    } footer: {
                        if !model.isSimulated, model.measuredHeading == nil {
                            Text("Without a compass, the arrow supposes that you look to the north.")
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Compass")
            .task(id: model.isSimulated) { await model.task() }
            .onChange(of: model.arrow, initial: true) { arrowChanged() }
        }

        private func arrowChanged() {
            guard let target = model.arrow else { return }
            withAnimation {
                arrow = target.closestTurn(to: arrow)
            }
        }
    }

    #Preview(
        traits: .dependencies {
            try $0.bootstrapDatabase()
        }
    ) {
        NavigationStack {
            CompassView()
        }
    }
#endif
