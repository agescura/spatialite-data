#if os(iOS)
    import Dependencies
    import Foundation
    import IssueReporting
    import MapKit
    import SpatiaLiteMapKit
    import SpatiaLiteQueries
    import SQLiteData
    import SwiftUI

    private let readMe = """
        This case study demonstrates how to follow a route: where you are on it, how much is left, and \
        a warning when you leave it.

        Simulate a walk to try it at home. The blue point is your position and the orange one is the \
        closest point of the route. What you have done turns gray. In the middle of the walk you take \
        the wrong street: the warning appears, and it goes away when you come back. Use the toggle to \
        walk the route backwards.

        To accomplish this, one query compares the position with the route. `closestPoint(to:)` is \
        the orange point, `distance(to:)` is how far away the route is, and `fraction(closestTo:)` \
        says how much of it you have done, from 0 to 1. `portion(from:to:)` cuts the route there, and \
        gives what is left. `reverse()` turns the line around, so `startPoint()`, `endPoint()` and the \
        fraction change places.
        """

    @Selection
    struct RouteProgress: Equatable {
        let path: Geometry<LineString>
        let left: Geometry<LineString>?
        let start: Geometry<SpatiaLiteQueries.Point>
        let end: Geometry<SpatiaLiteQueries.Point>
        let closest: Geometry<SpatiaLiteQueries.Point>?
        let distance: Double
        let fraction: Double?
        let length: Double
    }

    extension RouteProgress {
        var isOffRoute: Bool {
            distance > 50
        }

        var remaining: Double {
            length * (1 - (fraction ?? 0))
        }
    }

    extension Route {
        // The SQL, where `point` is MakePoint(2.155375, 41.375, 4326), `line` and `position` are the
        // route and the point in UTM, and `closest` and `distance` are all that it takes to find the
        // closest point in meters, because SpatiaLite looks for it in degrees, and does not look at
        // the other side of the 180° meridian:
        //
        // SELECT "routes"."path" AS "path",
        //   ST_Transform(Line_Substring((SELECT CASE WHEN ST_Length("g1") < 1e999 THEN "g1" END
        //     FROM (SELECT line AS "g1")), fraction, 1.0), 4326) AS "left",
        //   ST_StartPoint("routes"."path") AS "start", ST_EndPoint("routes"."path") AS "end",
        //   closest AS "closest", distance AS "distance",
        //   (SELECT CASE WHEN ST_Intersects("g1", position) BETWEEN 0 AND 1
        //     THEN Line_Locate_Point("g1", position) END FROM (SELECT line AS "g1")) AS "fraction",
        //   ST_Length("routes"."path", 1) AS "length"
        // FROM "routes"
        // WHERE (("routes"."id") IN ((1)))
        static func progress(
            of position: Coordinate,
            along id: Route.ID,
            isReversed: Bool
        ) -> Select<RouteProgress, Route, ()> {
            let point = Geometry<SpatiaLiteQueries.Point>(position)
            let srid = SRID.utm(around: position)
            return Route.find(id).select {
                let path = isReversed ? $0.path.reverse().asGeometry() : SQLQueryExpression($0.path)
                let line = path.transform(to: srid)
                let fraction = line.fraction(closestTo: point.transform(to: srid))
                return RouteProgress.Columns(
                    path: path,
                    left: line.portion(from: fraction).transformToWGS84().asGeometry(),
                    start: path.startPoint().asGeometry(),
                    end: path.endPoint().asGeometry(),
                    closest: path.closestPoint(to: point).asGeometry(),
                    distance: path.distance(to: point),
                    fraction: fraction,
                    length: path.length()
                )
            }
        }
    }

    struct FollowedRoute: Equatable {
        var routeID: Route.ID = 3
        var isReversed = false
        var isSimulated = false
    }

    @Observable
    final class FollowRouteModel {
        var followed = FollowedRoute()
        private(set) var position: Coordinate?
        private(set) var isDenied = false

        @ObservationIgnored @FetchAll(Route.order(by: \.id)) var routes
        @ObservationIgnored @FetchOne var progress: RouteProgress?
        @ObservationIgnored @Dependency(\.defaultDatabase) private var database
        @ObservationIgnored @Dependency(LocationClient.self) private var location

        func task() async {
            isDenied = false
            do {
                let location = followed.isSimulated ? try await simulatedWalk() : location
                for try await position in location.positions(false) {
                    try await $progress.load(
                        Route.progress(
                            of: position.coordinate,
                            along: followed.routeID,
                            isReversed: followed.isReversed
                        ),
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

        private func simulatedWalk() async throws -> LocationClient {
            let followed = followed
            let path = try await database.read { db in
                try Route.find(followed.routeID).select(\.path).fetchOne(db)?.coordinates ?? []
            }
            let walk = followed.isReversed ? path.reversed() : path
            return .simulated(walk.divided(into: 20).withDetour)
        }
    }

    struct FollowRouteView: View {
        @State private var model = FollowRouteModel()

        var body: some View {
            Form {
                Section {
                    AboutView(readMe: readMe)
                }
                Section {
                    Picker("Route", selection: $model.followed.routeID) {
                        ForEach(model.routes) { route in
                            Text(route.name)
                        }
                    }
                    Toggle("Walk it backwards", isOn: $model.followed.isReversed)
                    Toggle("Simulate a walk", isOn: $model.followed.isSimulated)
                } footer: {
                    if model.isDenied {
                        Text("Allow the location of this app in Settings, or simulate a walk.")
                    }
                }
                if let progress = model.progress, let position = model.position {
                    Section {
                        ProgressView(value: progress.fraction ?? 0) {
                            LabeledContent("Done") {
                                Text(progress.fraction ?? 0, format: .percent.precision(.fractionLength(0)))
                            }
                        }
                        LabeledContent("Left", value: "\(Int(progress.remaining.rounded())) m")
                        LabeledContent("From the route", value: "\(Int(progress.distance.rounded())) m")
                        Label(
                            progress.isOffRoute ? "You left the route" : "You are on the route",
                            systemImage: progress.isOffRoute ? "exclamationmark.triangle" : "checkmark"
                        )
                        .foregroundStyle(progress.isOffRoute ? .red : .green)
                        map(progress: progress, position: position)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Follow a route")
            .task(id: model.followed) { await model.task() }
            .sensoryFeedback(.warning, trigger: model.progress?.isOffRoute) { _, isOffRoute in
                isOffRoute == true
            }
        }

        private func map(progress: RouteProgress, position: Coordinate) -> some View {
            Map {
                MapPolyline(progress.path)
                    .stroke(.gray, lineWidth: 5)
                if let left = progress.left {
                    MapPolyline(left)
                        .stroke(.tint, lineWidth: 5)
                }
                Marker(
                    "Start",
                    systemImage: "figure.walk",
                    coordinate: CLLocationCoordinate2D(progress.start.coordinates)
                )
                Marker(
                    "End",
                    systemImage: "flag",
                    coordinate: CLLocationCoordinate2D(progress.end.coordinates)
                )
                if let closest = progress.closest {
                    Annotation("", coordinate: CLLocationCoordinate2D(closest.coordinates)) {
                        point(.orange)
                    }
                }
                Annotation("", coordinate: CLLocationCoordinate2D(position)) {
                    point(.blue)
                }
            }
            .frame(height: .mapHeight)
            .listRowInsets(EdgeInsets())
        }

        private func point(_ color: Color) -> some View {
            Circle()
                .fill(color)
                .stroke(.white, lineWidth: 2)
                .frame(width: 16, height: 16)
        }
    }

    #Preview(
        traits: .dependencies {
            try $0.bootstrapDatabase()
        }
    ) {
        NavigationStack {
            FollowRouteView()
        }
    }
#endif
