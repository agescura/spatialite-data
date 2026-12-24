import Dependencies
import MapKit
import SpatiaLiteMapKit
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to turn the routes that you have walked into the area that \
    you have covered.

    Use the switches to choose the routes, and the picker to choose how far you can see on each \
    side. The map fills the area that you have covered, and the dashed line goes around the \
    routes. At 100 meters every route is an area of its own. At 250 meters Paral·lel and La Rambla \
    are close enough to become only one, and what they share is not counted twice. Without \
    routes there is no area.

    To accomplish this, `transform(to:)` projects each route to a flat map in meters, \
    `buffer(meters:)` widens it, and `union()` merges all the rows into one area. The dashed line \
    is a `concaveHull(factor:)` around the points of the routes, which `collect()` and \
    `dissolvePoints()` put together.
    """

@Selection
struct WalkedArea: Equatable {
    var covered: Geometry<Surface>?
    var squareMeters: Double?
    var outline: Geometry<Surface>?
}

extension Route {
    // The SQL for the first and the third route, 100 meters on each side, where 32631 is the UTM zone of
    // Barcelona. The area around a route, which is `buffer` in the query, is
    // (SELECT CASE WHEN MbrMaxX("g1") < 1e999 THEN ST_Buffer("g1", 100.0) END
    //   FROM (SELECT ST_Transform("routes"."path", 32631) AS "g1"))
    //
    // SELECT
    //   ST_Transform(ST_Union(buffer), 4326) AS "covered",
    //   ST_Area(ST_Union(buffer)) AS "squareMeters",
    //   ConcaveHull(ST_DissolvePoints(ST_Collect("routes"."path")), 10.0) AS "outline"
    // FROM "routes"
    // WHERE (("routes"."id") IN ((1), (3)))
    static func walkedArea(ids: Set<Route.ID>, meters: Double) -> Select<WalkedArea, Route, ()> {
        let utm = SRID.utm(around: Center.catalunya.coordinate)
        return Route
            .where { $0.id.in(ids.sorted()) }
            .select {
                let covered = $0.path.transform(to: utm).buffer(meters: meters).union()
                return WalkedArea.Columns(
                    covered: covered.transformToWGS84().asGeometry(),
                    squareMeters: covered.area(),
                    outline: $0.path.collect().dissolvePoints().concaveHull(factor: 10).asGeometry()
                )
            }
    }
}

struct BufferAndUnionView: View {
    @State private var routeIDs: Set<Route.ID> = [1, 2, 3]
    @State private var meters = 100.0
    @FetchAll(Route.order(by: \.id)) private var routes
    @FetchOne private var area = WalkedArea()

    private var query: Select<WalkedArea, Route, ()> {
        Route.walkedArea(ids: routeIDs, meters: meters)
    }

    var body: some View {
        Form {
            Section {
                AboutView(readMe: readMe)
            }
            Section {
                ForEach(routes) { route in
                    Toggle(route.name, isOn: $routeIDs[contains: route.id])
                }
                Picker("On each side", selection: $meters) {
                    ForEach([25.0, 100, 250, 500], id: \.self) { meters in
                        Text("\(meters.formatted()) m")
                    }
                }
            }
            Section("Area") {
                if let covered = area.covered, let squareMeters = area.squareMeters {
                    LabeledContent("Covered", value: hectares(squareMeters))
                    LabeledContent("Separate areas", value: "\(covered.coordinates.count)")
                } else {
                    Text("None")
                        .foregroundStyle(.secondary)
                }
                if let outline = area.outline {
                    LabeledContent("Inside the dashed line", value: hectares(outline.squareMeters))
                }
                Map(initialPosition: .region(.barcelona), interactionModes: []) {
                    ForEach(area.covered?.parts ?? [], id: \.self) { part in
                        MapPolygon(part)
                            .foregroundStyle(.blue.opacity(0.4))
                    }
                    ForEach(area.outline?.parts ?? [], id: \.self) { part in
                        MapPolygon(part)
                            .foregroundStyle(.clear)
                            .stroke(.orange, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    }
                }
                .frame(height: .mapHeight)
                .listRowInsets(EdgeInsets())
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Covered area")
        .task(id: query.query) { await queryChanged() }
    }

    private func hectares(_ squareMeters: Double) -> String {
        "\((squareMeters / 10_000).formatted(.number.precision(.fractionLength(1)))) ha"
    }

    private func queryChanged() async {
        await withErrorReporting {
            _ = try await $area.load(query, animation: .default)
        }
    }
}

extension Set {
    fileprivate subscript(contains element: Element) -> Bool {
        get { contains(element) }
        set {
            if newValue {
                insert(element)
            } else {
                remove(element)
            }
        }
    }
}

#Preview(
    traits: .dependencies {
        try $0.bootstrapDatabase()
    }
) {
    NavigationStack {
        BufferAndUnionView()
    }
}
