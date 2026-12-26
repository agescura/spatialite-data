import Dependencies
import MapKit
import SpatiaLiteMapKit
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to cut a route with the border of a district.

    Use the pickers to choose a route and a district. The map draws in blue the part of the route \
    that is inside the district, and in gray the part that is outside. Ciutat Vella cuts Paral·lel \
    in two, and has all of La Rambla. Eixample only touches the start of both routes: that is a \
    point, and not a part of the route, so it measures 0 meters.

    To accomplish this, `intersection(_:)` gives the part that a line shares with an area, and \
    `difference(_:)` gives the rest. Both are `nil` if nothing is left. If you only need the \
    meters inside, `length(within:)` measures them and does not load the line.
    """

@Selection
struct ClippedRoute: Equatable {
    let boundary: Geometry<SpatiaLiteQueries.Polygon>
    let inside: Geometry<Curves>?
    let outside: Geometry<Curves>?
    let total: Double
    let metersInside: Double?
    let metersOutside: Double?
}

extension Route {
    // The SQL for the first route and the first district:
    //
    // SELECT "districts"."boundary" AS "boundary",
    //   ST_CollectionExtract(ST_Intersection("routes"."path", "districts"."boundary"), 2)
    //     AS "inside",
    //   ST_Difference("routes"."path", "districts"."boundary") AS "outside",
    //   ST_Length("routes"."path", 1) AS "total",
    //   CASE WHEN ST_Within("routes"."path", "districts"."boundary") = 1
    //     THEN ST_Length("routes"."path", 1)
    //   WHEN ST_Intersects("routes"."path", "districts"."boundary") = 1
    //     AND ST_Length(ST_UnaryUnion("routes"."path")) < ST_Length("routes"."path") * (1 - 1e-9)
    //     THEN (WITH RECURSIVE "parts"("part", "n") AS (
    //       SELECT ST_GeometryN("routes"."path", 1), 1
    //       UNION ALL SELECT ST_GeometryN("routes"."path", "n" + 1), "n" + 1 FROM "parts"
    //         WHERE "n" < ST_NumGeometries("routes"."path")),
    //     "pieces"("piece", "cuts") AS (
    //       SELECT "part", 0 FROM "parts"
    //       UNION ALL SELECT CASE "half"
    //         WHEN 1 THEN ST_Line_Substring("piece", 0, ifnull(nullif(nullif(ST_M(ST_PointN(
    //           ST_AddMeasure("piece", 0, 1), ST_NumPoints("piece") / 2 + 1)), 0), 1), 0.5))
    //         ELSE ST_Line_Substring("piece", ifnull(nullif(nullif(ST_M(ST_PointN(
    //           ST_AddMeasure("piece", 0, 1), ST_NumPoints("piece") / 2 + 1)), 0), 1), 0.5), 1) END, "cuts" + 1
    //         FROM "pieces" CROSS JOIN (SELECT 1 AS "half" UNION ALL SELECT 2)
    //         WHERE "cuts" < 40 AND ST_Length(ST_UnaryUnion("piece")) < ST_Length("piece") * (1 - 1e-9))
    //       SELECT sum(ST_Length(ST_Intersection("piece", "districts"."boundary"), 1)) FROM "pieces"
    //       WHERE "cuts" = 40 OR NOT ST_Length(ST_UnaryUnion("piece")) < ST_Length("piece") * (1 - 1e-9))
    //     ELSE ST_Length(ST_Intersection("routes"."path", "districts"."boundary"), 1)
    //     END AS "metersInside",
    //   ST_Length(ST_Difference("routes"."path", "districts"."boundary"), 1) AS "metersOutside"
    // FROM "routes"
    // JOIN "districts" ON ("districts"."id") = (1)
    // WHERE (("routes"."id") = (1))
    static func clipped(
        id: Route.ID,
        by districtID: District.ID
    ) -> Select<ClippedRoute, Route, District> {
        Route
            .where { $0.id.eq(id) }
            .join(District.all) { _, districts in districts.id.eq(districtID) }
            .select { routes, districts in
                let outside = routes.path.difference(districts.boundary)
                return ClippedRoute.Columns(
                    boundary: districts.boundary,
                    inside: routes.path.intersection(districts.boundary).asGeometry(),
                    outside: outside.asGeometry(),
                    total: routes.path.length(),
                    metersInside: routes.path.length(within: districts.boundary),
                    metersOutside: outside.length()
                )
            }
    }
}

struct ClippingView: View {
    @State private var routeID: Route.ID = 1
    @State private var districtID: District.ID = 1
    @FetchAll(Route.order(by: \.id)) private var routes
    @FetchAll(District.order(by: \.id)) private var districts
    @FetchOne private var clipped: ClippedRoute?

    private var query: Select<ClippedRoute, Route, District> {
        Route.clipped(id: routeID, by: districtID)
    }

    var body: some View {
        Form {
            Section {
                AboutView(readMe: readMe)
            }
            Section {
                Picker("Route", selection: $routeID) {
                    ForEach(routes) { route in
                        Text(route.name)
                    }
                }
                Picker("District", selection: $districtID) {
                    ForEach(districts) { district in
                        Text(district.name)
                    }
                }
            }
            if let clipped {
                Section("Length") {
                    LabeledContent("Inside", value: meters(clipped.metersInside))
                    LabeledContent("Outside", value: meters(clipped.metersOutside))
                    LabeledContent("Total", value: meters(clipped.total))
                    Map(initialPosition: .region(.barcelona), interactionModes: []) {
                        MapPolygon(clipped.boundary)
                            .foregroundStyle(.orange.opacity(0.2))
                            .stroke(.orange)
                        ForEach(clipped.outside?.parts ?? [], id: \.self) { line in
                            MapPolyline(line)
                                .stroke(.gray, lineWidth: 5)
                        }
                        ForEach(clipped.inside?.parts ?? [], id: \.self) { line in
                            MapPolyline(line)
                                .stroke(.blue, lineWidth: 5)
                        }
                    }
                    .frame(height: .mapHeight)
                    .listRowInsets(EdgeInsets())
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Clipping")
        .task(id: query.query) { await queryChanged() }
    }

    private func meters(_ length: Double?) -> String {
        "\((length ?? 0).formatted(.number.precision(.fractionLength(0)))) m"
    }

    private func queryChanged() async {
        await withErrorReporting {
            _ = try await $clipped.load(query, animation: .default)
        }
    }
}

#Preview(
    traits: .dependencies {
        try $0.bootstrapDatabase()
    }
) {
    NavigationStack {
        ClippingView()
    }
}
