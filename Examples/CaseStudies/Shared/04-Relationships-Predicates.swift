import Dependencies
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates the difference between containing, covering, touching and \
    intersecting.

    Use the pickers to choose a district and a relationship. The lists show the places and the \
    routes that have that relationship with the district. Plaça de Catalunya is on the border of \
    two districts: they cover it and touch it, but neither of them contains it. Paral·lel is only \
    partly in Ciutat Vella, so the district intersects it and does not cover it. The last picker is \
    the other side: choose a place, and see its districts.

    To accomplish this, `contains`, `covers`, `touches` and `intersects` compare two geometries in \
    a join. `isWithin(_:)` and `isCovered(by:)` ask the same as `contains` and `covers`, but from the \
    other side: a place is within a district if the district contains it. Before that, \
    `spatialIndexIntersects(_:)` leaves only what is in the rectangle around the district. The \
    answer is the same without it, but a big table takes much longer.
    """

enum Relationship: String, CaseIterable {
    case contains = "Contains"
    case covers = "Covers"
    case touches = "Touches"
    case intersects = "Intersects"

    func holds<Shape: GeometryShape>(
        between area: some QueryExpression<Geometry<SpatiaLiteQueries.Polygon>>,
        and other: some QueryExpression<Geometry<Shape>>
    ) -> SQLQueryExpression<Bool> {
        switch self {
        case .contains: area.contains(other)
        case .covers: area.covers(other)
        case .touches: area.touches(other)
        case .intersects: area.intersects(other)
        }
    }
}

extension Place {
    // The SQL for the places that Ciutat Vella contains:
    //
    // SELECT "places"."id", "places"."name", "places"."location"
    // FROM "places"
    // JOIN "districts" ON (("places"."rowid" IN (
    //   SELECT "pkid" FROM (SELECT "districts"."boundary" AS "frame")
    //   CROSS JOIN "idx_places_location"
    //   WHERE "xmin" <= MbrMaxX("frame") + 1e-12 AND "xmax" >= MbrMinX("frame") - 1e-12
    //   AND "ymin" <= MbrMaxY("frame") + 1e-12 AND "ymax" >= MbrMinY("frame") - 1e-12
    // ) AND "places"."rowid" IS NOT NULL)) AND (ST_Contains("districts"."boundary", "places"."location") = 1)
    // WHERE (("districts"."id") = (1))
    // ORDER BY "places"."id"
    static func related(to districtID: District.ID, by relationship: Relationship) -> some Statement<Place> {
        Place
            .order(by: \.id)
            .join(District.all) { places, districts in
                places.location.spatialIndexIntersects(.bounds(of: districts.boundary))
                    && relationship.holds(between: districts.boundary, and: places.location)
            }
            .where { _, districts in districts.id.eq(districtID) }
            .select { places, _ in places }
    }
}

extension Route {
    static func related(to districtID: District.ID, by relationship: Relationship) -> some Statement<Route> {
        Route
            .order(by: \.id)
            .join(District.all) { routes, districts in
                routes.path.spatialIndexIntersects(.bounds(of: districts.boundary))
                    && relationship.holds(between: districts.boundary, and: routes.path)
            }
            .where { _, districts in districts.id.eq(districtID) }
            .select { routes, _ in routes }
    }
}

@Selection
struct DistrictOfPlace: Equatable {
    let name: String
    let isWithin: Bool
    let isCovered: Bool
}

extension Place {
    // The SQL for the first place. A point that intersects an area is covered by it:
    //
    // SELECT "districts"."name" AS "name",
    //   ST_Within("places"."location", "districts"."boundary") = 1 AS "isWithin",
    //   ST_Intersects("places"."location", "districts"."boundary") = 1 AS "isCovered"
    // FROM "places"
    // JOIN "districts" ON ("districts"."rowid" IN (
    //   SELECT "pkid" FROM (SELECT "places"."location" AS "frame")
    //   CROSS JOIN "idx_districts_boundary"
    //   WHERE "xmin" <= MbrMaxX("frame") + 1e-12 AND "xmax" >= MbrMinX("frame") - 1e-12
    //   AND "ymin" <= MbrMaxY("frame") + 1e-12 AND "ymax" >= MbrMinY("frame") - 1e-12
    // ) AND "districts"."rowid" IS NOT NULL)
    // WHERE (("places"."id") = (1))
    // ORDER BY "districts"."id"
    static func districts(of placeID: Place.ID) -> some Statement<DistrictOfPlace> {
        Place
            .where { $0.id.eq(placeID) }
            .join(District.order(by: \.id)) { places, districts in
                districts.boundary.spatialIndexIntersects(.bounds(of: places.location))
            }
            .select { places, districts in
                DistrictOfPlace.Columns(
                    name: districts.name,
                    isWithin: places.location.isWithin(districts.boundary),
                    isCovered: places.location.isCovered(by: districts.boundary)
                )
            }
    }
}

struct RelatedShapes: FetchKeyRequest {
    var districtID: District.ID = 1
    var relationship = Relationship.contains
    var placeID: Place.ID = 1

    struct Value {
        var places: [Place] = []
        var routes: [Route] = []
        var districts: [DistrictOfPlace] = []
    }

    func fetch(_ db: Database) throws -> Value {
        try Value(
            places: Place.related(to: districtID, by: relationship).fetchAll(db),
            routes: Route.related(to: districtID, by: relationship).fetchAll(db),
            districts: Place.districts(of: placeID).fetchAll(db)
        )
    }
}

struct PredicatesView: View {
    @State private var request = RelatedShapes()
    @FetchAll(District.order(by: \.id)) private var districts
    @FetchAll(Place.order(by: \.id)) private var places
    @Fetch(RelatedShapes()) private var related = RelatedShapes.Value()

    var body: some View {
        Form {
            Section {
                AboutView(readMe: readMe)
            }
            Section {
                Picker("District", selection: $request.districtID) {
                    ForEach(districts) { district in
                        Text(district.name)
                    }
                }
                Picker("Relationship", selection: $request.relationship) {
                    ForEach(Relationship.allCases, id: \.self) { relationship in
                        Text(relationship.rawValue)
                    }
                }
            }
            Section("Places") {
                names(related.places.map(\.name))
            }
            Section("Routes") {
                names(related.routes.map(\.name))
            }
            Section("The districts of a place") {
                Picker("Place", selection: $request.placeID) {
                    ForEach(places) { place in
                        Text(place.name)
                    }
                }
                LabeledContent("Is within", value: districts(where: \.isWithin))
                LabeledContent("Is covered by", value: districts(where: \.isCovered))
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Relationships")
        .task(id: request) { await requestChanged() }
    }

    @ViewBuilder
    private func names(_ names: [String]) -> some View {
        if names.isEmpty {
            Text("None")
                .foregroundStyle(.secondary)
        }
        ForEach(names, id: \.self) { name in
            Text(name)
        }
    }

    private func districts(where relation: KeyPath<DistrictOfPlace, Bool>) -> String {
        let names = related.districts.filter { $0[keyPath: relation] }.map(\.name)
        return names.isEmpty ? "None" : names.formatted()
    }

    private func requestChanged() async {
        await withErrorReporting {
            _ = try await $related.load(request, animation: .default)
        }
    }
}

#Preview(
    traits: .dependencies {
        try $0.bootstrapDatabase()
    }
) {
    NavigationStack {
        PredicatesView()
    }
}
