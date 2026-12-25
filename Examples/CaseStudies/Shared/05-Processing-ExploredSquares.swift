import Dependencies
import Foundation
import MapKit
import SpatiaLiteMapKit
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to make a game of exploring a city: every square of the map where \
    you have been is yours.

    Use the pickers to choose how many walks you have done and the size of the squares. Each color is \
    a walk, and a square belongs to the first one that went there. The dashed line goes around all the \
    walks, also the ones that you have not done yet, and the list says how much of that area you know.

    To accomplish this, a recursive query goes along each walk, 5 meters in each step. \
    `point(at:)` gives the point, `square(side:)` the square of a grid where it is, and the query \
    groups the points by it. The grid is always the same, so the squares of a new walk fit with the \
    ones that you already had. `convexHull()` is the line around the squares of all the walks.
    """

/// A point of a walk.
@Selection
struct WalkStep: Equatable {
    let routeID: Route.ID
    let meters: Double
    let length: Double
}

@Selection
struct ExploredSquare: Equatable {
    let boundary: Geometry<SpatiaLiteQueries.Polygon>?
    /// The first walk that went there.
    let routeID: Route.ID
}

extension ExploredSquare {
    static let metersInEachStep = 5.0

    // The SQL for squares of 250 meters, where `path` is "routes"."path" in UTM, and `square` is the one
    // of the point at "meters" / "length" of it:
    //
    // WITH "walkSteps" AS (
    //   SELECT "routes"."id" AS "routeID", 0.0 AS "meters", coalesce(ST_Length(path), 0.0) AS "length"
    //   FROM "routes"
    //   WHERE (("routes"."id") <= (3))
    //   UNION ALL
    //   SELECT "walkSteps"."routeID" AS "routeID",
    //     min("walkSteps"."meters" + 5.0, "walkSteps"."length") AS "meters", "walkSteps"."length" AS "length"
    //   FROM "walkSteps"
    //   WHERE (("walkSteps"."meters") < ("walkSteps"."length"))
    // )
    // SELECT ST_Transform(square, 4326) AS "boundary", coalesce(min("walkSteps"."routeID"), 0) AS "routeID"
    // FROM "walkSteps"
    // JOIN "routes" ON ("walkSteps"."routeID") = ("routes"."id")
    // GROUP BY square
    static func all(walks: Int, side: Double) -> some Statement<ExploredSquare> {
        let zone = SRID.utm(around: Center.catalunya.coordinate)
        return With {
            Route
                .where { $0.id <= walks }
                .select {
                    WalkStep.Columns(
                        routeID: $0.id,
                        meters: 0.0,
                        length: $0.path.transform(to: zone).length() ?? 0
                    )
                }
                .union(
                    all: true,
                    WalkStep
                        .where { $0.meters < $0.length }
                        .select {
                            WalkStep.Columns(
                                routeID: $0.routeID,
                                meters: #sql("min(\($0.meters) + \(metersInEachStep), \($0.length))"),
                                length: $0.length
                            )
                        }
                )
        } query: {
            WalkStep
                .join(Route.all) { $0.routeID.eq($1.id) }
                .group { steps, routes in
                    routes.path.transform(to: zone).point(at: steps.meters / steps.length).square(side: side)
                }
                .select { steps, routes in
                    ExploredSquare.Columns(
                        boundary: routes.path.transform(to: zone).point(at: steps.meters / steps.length)
                            .square(side: side).transformToWGS84().asGeometry(),
                        routeID: steps.routeID.min() ?? 0
                    )
                }
        }
    }
}

struct Exploration: FetchKeyRequest {
    struct Value: Equatable, Sendable {
        var squares: [ExploredSquare] = []
        /// What is around the squares of all the walks, also the ones that are not done yet.
        var around: Geometry<Surface>?
        var squareMetersAround = 0.0
    }

    var walks = 3
    var side = 250.0

    /// How much of the area around all the walks is explored.
    static func part(of value: Value, side: Double) -> Double {
        guard value.squareMetersAround > 0 else { return 0 }
        return Double(value.squares.count) * side * side / value.squareMetersAround
    }

    func fetch(_ db: Database) throws -> Value {
        let squares = try ExploredSquare.all(walks: walks, side: side).fetchAll(db)
        // The area does not depend on the walks that are done: with only the squares of a straight walk,
        // the line around them would be the squares, and all of it would be explored.
        let everything = try ExploredSquare.all(walks: Route.fetchCount(db), side: side).fetchAll(db)
        let hull = Geometry<MultiPolygon>(everything.compactMap(\.boundary?.coordinates)).convexHull()
        let zone = SRID.utm(around: Center.catalunya.coordinate)
        let around = try #sql(
            "SELECT \(hull), \(hull.transform(to: zone).area())", as: (Geometry<Surface>?, Double?).self
        )
        .fetchOne(db)
        return Value(squares: squares, around: around?.0, squareMetersAround: (around?.1 ?? nil) ?? 0)
    }
}

struct ExploredSquaresView: View {
    @State private var request = Exploration()
    @FetchAll(Route.order(by: \.id)) private var routes
    @Fetch(Exploration()) private var exploration = Exploration.Value()

    private var walks: [Route] {
        Array(routes.prefix(request.walks))
    }

    var body: some View {
        Form {
            Section {
                AboutView(readMe: readMe)
            }
            Section {
                Picker("Walks", selection: $request.walks) {
                    ForEach(1...3, id: \.self) { count in
                        Text("\(count)")
                    }
                }
                Picker("Side of each square", selection: $request.side) {
                    ForEach([100.0, 250, 500], id: \.self) { side in
                        Text("\(side.formatted()) m")
                    }
                }
                LabeledContent("Squares", value: "\(exploration.squares.count)")
                LabeledContent(
                    "Explored",
                    value: Exploration.part(of: exploration, side: request.side)
                        .formatted(.percent.precision(.fractionLength(0)))
                )
                Map(initialPosition: .region(.barcelona), interactionModes: []) {
                    ForEach(exploration.squares, id: \.boundary) { square in
                        if let boundary = square.boundary {
                            MapPolygon(boundary)
                                .foregroundStyle(color(of: square.routeID).opacity(0.4))
                                .stroke(color(of: square.routeID), lineWidth: 1)
                        }
                    }
                    ForEach(exploration.around?.parts ?? [], id: \.self) { part in
                        MapPolygon(part)
                            .foregroundStyle(.clear)
                            .stroke(.primary, style: StrokeStyle(lineWidth: 1, dash: [6, 4]))
                    }
                    ForEach(walks) { walk in
                        MapPolyline(walk.path)
                            .stroke(color(of: walk.id), lineWidth: 2)
                    }
                }
                .frame(height: .mapHeight)
                .listRowInsets(EdgeInsets())
            }
            Section("New squares of each walk") {
                ForEach(walks) { walk in
                    LabeledContent {
                        Text("\(exploration.squares.count { $0.routeID == walk.id })")
                    } label: {
                        Label {
                            Text(walk.name)
                        } icon: {
                            Image(systemName: "square.fill")
                                .foregroundStyle(color(of: walk.id))
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Explored squares")
        .task(id: request) { await requestChanged() }
    }

    private func color(of id: Route.ID) -> Color {
        let colors: [Color] = [.green, .blue, .purple]
        return colors[id % colors.count]
    }

    private func requestChanged() async {
        await withErrorReporting {
            _ = try await $exploration.load(request, animation: .default)
        }
    }
}

#Preview(
    traits: .dependencies {
        try $0.bootstrapDatabase()
    }
) {
    NavigationStack {
        ExploredSquaresView()
    }
}
