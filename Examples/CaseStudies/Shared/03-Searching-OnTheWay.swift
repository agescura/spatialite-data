import Dependencies
import MapKit
import SpatiaLiteData
import SpatiaLiteMapKit
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to find what is near a route, and how to show it in the order \
    in which you pass by, with a section every 500 meters.

    Use the pickers to choose the route and how far from it you would go.

    To accomplish this, `isWithin(meters:of:in:)` finds the places near the route with the spatial \
    index, and `length(upTo:)` measures the route from its start to the closest point to each \
    place. That length sorts the places, and `roundedDown(toMultipleOf:)` turns it into the start \
    of a section. All of it needs meters, so `transform(to:)` projects the route and the places.
    """

@Selection
struct PlaceOnTheWay: Identifiable, Equatable {
    let id: Int
    let name: String
    let location: Geometry<SpatiaLiteQueries.Point>
    /// From the start of the route.
    let position: Double?
    /// From the route to the place.
    let distance: Double
}

struct PlacesOnTheWay: FetchKeyRequest {
    static let sectionLength = 500.0

    let routeID: Route.ID
    let meters: Double

    // The SQL, where `line` and `place` are the route and the place in UTM, `position` is all that it
    // takes to measure the route up to the place, and `frame` is the rectangle around the route:
    //
    // SELECT "places"."id" AS "id", "places"."name" AS "name", "places"."location" AS "location",
    //   position AS "position", ST_Distance(line, place) AS "distance", (floor(position / 500.0) * 500.0)
    // FROM "places"
    // JOIN "routes" ON (("places"."rowid" IN (
    //   SELECT "pkid" FROM (SELECT ShiftCoords("frame", "turn", 0) AS "frame" FROM (SELECT frame AS "frame")
    //     CROSS JOIN (SELECT 0 AS "turn" UNION ALL SELECT 360 UNION ALL SELECT -360))
    //   CROSS JOIN "idx_places_location"
    //   WHERE "xmin" <= MbrMaxX("frame") + 1e-12 AND "xmax" >= MbrMinX("frame") - 1e-12
    //   AND "ymin" <= MbrMaxY("frame") + 1e-12 AND "ymax" >= MbrMinY("frame") - 1e-12
    // ) AND "places"."rowid" IS NOT NULL)) AND ((SELECT CASE WHEN MbrMaxX("g1") + MbrMaxX("g2") < 1e999
    //   THEN ST_Distance("g1", "g2") <= 750.0 ELSE 0 END FROM (SELECT place AS "g1", line AS "g2")))
    // WHERE (("routes"."id") IN ((3)))
    // ORDER BY (floor(position / 500.0) * 500.0), position
    func fetch(_ db: Database) throws -> ResultsSectionCollection<PlaceOnTheWay, Double?> {
        let utm = SRID.utm(around: Center.catalunya.coordinate)
        return try Place
            .join(Route.find(routeID)) { places, routes in
                places.location.isWithin(meters: meters, of: routes.path, in: utm)
            }
            .order { places, routes in
                routes.path.transform(to: utm).length(upTo: places.location.transform(to: utm))
            }
            .select { places, routes in
                let line = routes.path.transform(to: utm)
                let place = places.location.transform(to: utm)
                return PlaceOnTheWay.Columns(
                    id: places.id,
                    name: places.name,
                    location: places.location,
                    position: line.length(upTo: place),
                    distance: line.distance(to: place)
                )
            }
            .fetchAll(
                db,
                sectionBy: { places, routes in
                    routes.path.transform(to: utm)
                        .length(upTo: places.location.transform(to: utm))
                        .roundedDown(toMultipleOf: Self.sectionLength)
                }
            )
    }
}

struct OnTheWayView: View {
    @State private var routeID: Route.ID = 3
    @State private var meters = 750.0
    @FetchAll(Route.order(by: \.id)) private var routes
    @Fetch private var sections = PlacesOnTheWay.Value()

    private var request: PlacesOnTheWay {
        PlacesOnTheWay(routeID: routeID, meters: meters)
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
                Picker("Not farther than", selection: $meters) {
                    ForEach([100.0, 500, 750], id: \.self) { meters in
                        Text("\(Int(meters)) m")
                    }
                }
            }
            if let route = routes.first(where: { $0.id == routeID }) {
                Section {
                    map(of: route)
                }
            }
            ForEach(sections) { section in
                Section(title(of: section.name)) {
                    ForEach(section) { place in
                        LabeledContent(place.name, value: "\(Int(place.distance.rounded())) m away")
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("What is on the way?")
        .task(id: request) { await requestChanged() }
    }

    private func map(of route: Route) -> some View {
        Map(interactionModes: []) {
            MapPolyline(route.path)
                .stroke(.tint, lineWidth: 5)
            ForEach(sections.flatMap(Array.init)) { place in
                Marker(place.name, coordinate: CLLocationCoordinate2D(place.location.coordinates))
            }
        }
        .frame(height: .mapHeight)
        .listRowInsets(EdgeInsets())
    }

    private func title(of start: Double?) -> String {
        guard let start else { return "" }
        return "\(Int(start)) – \(Int(start + PlacesOnTheWay.sectionLength)) m"
    }

    private func requestChanged() async {
        await withErrorReporting {
            _ = try await $sections.load(request, animation: .default)
        }
    }
}

#Preview(
    traits: .dependencies {
        try $0.bootstrapDatabase()
    }
) {
    NavigationStack {
        OnTheWayView()
    }
}
