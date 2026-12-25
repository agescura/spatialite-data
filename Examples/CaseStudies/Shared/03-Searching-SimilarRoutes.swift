import Dependencies
import Foundation
import MapKit
import SpatiaLiteMapKit
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to know which route somebody followed, from the track that \
    they recorded.

    Use the picker to choose a track. The routes are in order, and the first one is the most like \
    the track. Look at the two tracks of La Rambla: they are on the same streets, but one goes up \
    and the route goes down.

    To accomplish this, `frechetDistance(to:precision:)` measures how far from each other two \
    people have to be, at least, if one walks the track and the other one the route, without going \
    back. `hausdorffDistance(to:)` is faster, but it only says how far apart the lines are, so for \
    it the direction does not matter. Both are in meters, so `transform(to:)` projects the lines.
    """

enum SampleTrack: String, CaseIterable {
    case down = "Down La Rambla"
    case up = "Up La Rambla"
    case detour = "Paral·lel, with a detour"
    case elsewhere = "Somewhere else"

    var path: Geometry<LineString> {
        switch self {
        case .down: Geometry(Self.rambla)
        case .up: Geometry(Self.rambla.reversed())
        case .detour:
            Geometry([
                Coordinate(latitude: 41.3751, longitude: 2.1492),
                Coordinate(latitude: 41.3749, longitude: 2.1580),
                Coordinate(latitude: 41.3772, longitude: 2.1600),
                Coordinate(latitude: 41.3772, longitude: 2.1640),
                Coordinate(latitude: 41.3751, longitude: 2.1660),
                Coordinate(latitude: 41.3750, longitude: 2.1743),
            ])
        case .elsewhere:
            Geometry([
                Coordinate(latitude: 41.3965, longitude: 2.1580),
                Coordinate(latitude: 41.4000, longitude: 2.1470),
                Coordinate(latitude: 41.4100, longitude: 2.1400),
            ])
        }
    }

    // A telephone is never exactly on the street.
    private static let rambla = [
        Coordinate(latitude: 41.3869, longitude: 2.1702),
        Coordinate(latitude: 41.3838, longitude: 2.1716),
        Coordinate(latitude: 41.3807, longitude: 2.1736),
        Coordinate(latitude: 41.3759, longitude: 2.1776),
        Coordinate(latitude: 41.3788, longitude: 2.1817),
        Coordinate(latitude: 41.3816, longitude: 2.1851),
    ]
}

@Selection
struct SimilarRoute: Identifiable, Equatable {
    let id: Route.ID
    let name: String
    let path: Geometry<LineString>
    /// It is `nil` if one of the lines has too many points.
    let apart: Double?
    let apartInAnyDirection: Double?
}

extension SimilarRoute {
    /// More than what a telephone gets wrong.
    var isTheSame: Bool {
        apart.map { $0 < 50 } ?? false
    }
}

extension Route {
    // The SQL, where `line` and `track` are the route and the track in UTM, and `apart` is all that it
    // takes to compare them, because GEOS is extremely slow with too many points:
    //
    // (SELECT CASE WHEN ST_NumPoints("g1") + ST_Length("g1") / 10.0 < 1024
    //   AND ST_NumPoints(track) + ST_Length(track) / 10.0 < 1024
    //   THEN ST_FrechetDistance(GEOSDensify("g1", 10.0), GEOSDensify(track, 10.0)) END
    //   FROM (SELECT line AS "g1"))
    //
    // SELECT "routes"."id" AS "id", "routes"."name" AS "name", "routes"."path" AS "path",
    //   apart AS "apart", (SELECT CASE WHEN ST_Intersects("g1", track) BETWEEN 0 AND 1
    //     THEN ST_HausdorffDistance("g1", track) END FROM (SELECT line AS "g1")) AS "apartInAnyDirection"
    // FROM "routes"
    // ORDER BY apart ASC NULLS LAST
    static func similar(to track: Geometry<LineString>) -> Select<SimilarRoute, Route, ()> {
        let zone = SRID.utm(around: Center.catalunya.coordinate)
        let followed = track.transform(to: zone)
        return Route
            .order { $0.path.transform(to: zone).frechetDistance(to: followed).asc(nulls: .last) }
            .select {
                let line = $0.path.transform(to: zone)
                return SimilarRoute.Columns(
                    id: $0.id,
                    name: $0.name,
                    path: $0.path,
                    apart: line.frechetDistance(to: followed),
                    apartInAnyDirection: line.hausdorffDistance(to: followed)
                )
            }
    }
}

struct SimilarRoutesView: View {
    @State private var track = SampleTrack.down
    @FetchAll private var routes: [SimilarRoute]

    var body: some View {
        Form {
            Section {
                AboutView(readMe: readMe)
            }
            Section {
                Picker("Track", selection: $track) {
                    ForEach(SampleTrack.allCases, id: \.self) { track in
                        Text(track.rawValue)
                    }
                }
                LabeledContent("Route", value: routes.first { $0.isTheSame }?.name ?? "None")
                Map(initialPosition: .region(.barcelona), interactionModes: []) {
                    ForEach(routes) { route in
                        MapPolyline(route.path)
                            .stroke(route.isTheSame ? .green : .gray, lineWidth: 6)
                    }
                    MapPolyline(track.path)
                        .stroke(.blue, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                }
                .frame(height: .mapHeight)
                .listRowInsets(EdgeInsets())
            }
            ForEach(routes) { route in
                Section(route.name) {
                    LabeledContent("Walked together", value: meters(route.apart))
                    LabeledContent("Only the lines", value: meters(route.apartInAnyDirection))
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Similar routes")
        .task(id: track) { await trackChanged() }
    }

    private func meters(_ length: Double?) -> String {
        guard let length else { return "Too long" }
        return "\(length.formatted(.number.precision(.fractionLength(0)))) m"
    }

    private func trackChanged() async {
        await withErrorReporting {
            _ = try await $routes.load(Route.similar(to: track.path), animation: .default)
        }
    }
}

#Preview(
    traits: .dependencies {
        try $0.bootstrapDatabase()
    }
) {
    NavigationStack {
        SimilarRoutesView()
    }
}
