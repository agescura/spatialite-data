import Dependencies
import Foundation
import IssueReporting
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to visit many places one after another, with an arrow on the \
    wrist that points at the closest one you have not seen yet.

    Turn your wrist, and the arrow keeps pointing at the place. When you are less than 40 meters \
    away, the watch taps you and the arrow goes to the next one. The button with somebody walking \
    simulates a walk to the first four places.

    To accomplish this, a `where` leaves out the visited places, and `nearest(_:to:within:by:)` \
    finds the closest one of the others with the spatial index. `bearing(to:)` gives its direction \
    in the same query, and the heading of the watch turns the arrow, as in the compass of the iPhone.
    """

@Selection
struct NextPlace: Identifiable, Equatable {
    let id: Int
    let name: String
    let distance: Double
    /// It is `nil` when you are there.
    let bearing: Double?
}

extension Place {
    // The SQL from Plaça de Catalunya, when you have visited the place 1. Here point is
    // MakePoint(2.17, 41.387, 4326):
    //
    // SELECT "places"."id" AS "id", "places"."name" AS "name",
    //   ST_Distance("places"."location", point, 1) AS "distance",
    //   (SELECT degrees(atan2("x", "y")) + 360 * ("x" < 0) FROM (
    //     SELECT sin("turn") * cos("end") AS "x",
    //       cos("start") * sin("end") - sin("start") * cos("end") * cos("turn") AS "y"
    //     FROM (SELECT radians(ST_Y(point)) AS "start", radians(ST_Y("places"."location")) AS "end",
    //       radians(ST_X("places"."location") - ST_X(point)) AS "turn")
    //   ) WHERE "x" <> 0 OR "y" <> 0) AS "bearing"
    // FROM "places"
    // WHERE (NOT (("places"."id") IN ((1)))) AND ((("places"."rowid" IN (
    //   SELECT "pkid" FROM (SELECT BuildCircleMbr(2.17, 41.387, 0.06027032455902142, 4326) AS "frame")
    //   CROSS JOIN "idx_places_location"
    //   WHERE "xmin" <= MbrMaxX("frame") + 1e-12 AND "xmax" >= MbrMinX("frame") - 1e-12
    //   AND "ymin" <= MbrMaxY("frame") + 1e-12 AND "ymax" >= MbrMinY("frame") - 1e-12
    // ) AND "places"."rowid" IS NOT NULL)) AND (
    //   PtDistWithin("places"."location", point, 5000.0, 1)
    // ))
    // ORDER BY ST_Distance("places"."location", point, 1)
    // LIMIT 1
    static func next(from position: Coordinate, visited: [Place.ID]) -> Select<NextPlace, Place, ()> {
        let point = Geometry<SpatiaLiteQueries.Point>(position)
        return Place
            .where { !$0.id.in(visited) }
            .nearest(1, to: position, within: 5_000, by: \.location)
            .select {
                NextPlace.Columns(
                    id: $0.id,
                    name: $0.name,
                    distance: $0.location.distance(to: point),
                    bearing: point.bearing(to: $0.location)
                )
            }
    }
}

@Observable
final class WristCompassModel {
    var isSimulated = false
    private(set) var position: Coordinate?
    private(set) var heading: Double?
    private(set) var visited: [Place.ID] = []
    private(set) var isDenied = false

    @ObservationIgnored @FetchOne var next: NextPlace?
    @ObservationIgnored @Dependency(LocationClient.self) private var location
    @ObservationIgnored @Dependency(HeadingClient.self) private var compass

    /// How much the arrow turns from the top of the screen.
    var arrow: Double? {
        next.map { ($0.bearing ?? 0) - (heading ?? 0) }
    }

    func task() async {
        isDenied = false
        visited = []
        async let positions: Void = followPosition()
        async let headings: Void = followHeading()
        _ = await (positions, headings)
    }

    private func followPosition() async {
        let location = isSimulated ? .simulated(.tour) : location
        do {
            for try await position in location.positions(false) {
                try await findNext(from: position.coordinate)
                while let next, next.distance < 40 {
                    visited.append(next.id)
                    try await findNext(from: position.coordinate)
                }
                self.position = position.coordinate
            }
        } catch is CancellationError {
        } catch LocationError.denied {
            isDenied = true
        } catch {
            reportIssue(error)
        }
    }

    private func findNext(from position: Coordinate) async throws {
        try await $next.load(Place.next(from: position, visited: visited), animation: .default)
    }

    private func followHeading() async {
        for await degrees in compass.headings() {
            heading = degrees
        }
    }
}

struct WristCompassView: View {
    @State private var model = WristCompassModel()
    @State private var arrow = 0.0

    var body: some View {
        VStack {
            if model.isDenied {
                Text("Allow the location in Settings, or simulate a walk.")
            } else if let next = model.next {
                Text(next.name)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Image(systemName: "location.north.fill")
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(.orange)
                    .rotationEffect(.degrees(arrow))
                    .accessibilityHidden(true)
                Text("\(Int(next.distance.rounded())) m")
                    .monospacedDigit()
            } else if model.position == nil {
                ProgressView()
            } else {
                Text("There are no more places near you.")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle("\(model.visited.count) visited")
        .caseStudyToolbar(readMe: readMe, isSimulated: $model.isSimulated)
        .task(id: model.isSimulated) { await model.task() }
        .onChange(of: model.arrow, initial: true) { arrowChanged() }
        .sensoryFeedback(.success, trigger: model.visited.count) { $1 > $0 }
    }

    private func arrowChanged() {
        guard let target = model.arrow else { return }
        withAnimation {
            arrow = target.closestTurn(to: arrow)
        }
    }
}

extension [Coordinate] {
    /// Through Plaça de Catalunya, La Boqueria, the Catedral and the Palau de la Música.
    fileprivate static var tour: [Coordinate] {
        [
            Coordinate(latitude: 41.3890, longitude: 2.1690),
            Coordinate(latitude: 41.3870, longitude: 2.1700),
            Coordinate(latitude: 41.3817, longitude: 2.1716),
            Coordinate(latitude: 41.3840, longitude: 2.1762),
            Coordinate(latitude: 41.3875, longitude: 2.1753),
        ]
        .divided(into: 15)
    }
}

#Preview(
    traits: .dependencies {
        try $0.bootstrapDatabase()
    }
) {
    NavigationStack {
        WristCompassView()
    }
}
