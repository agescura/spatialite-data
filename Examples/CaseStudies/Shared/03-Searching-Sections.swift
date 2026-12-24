import Dependencies
import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to show the places in sections: by their distance, by their \
    direction or by their district.

    Use the pickers to change the sections and the starting point. Plaça de Catalunya is on the \
    border of two districts, so it is in both sections.

    To accomplish this, the `sectionBy` of SQLiteData takes any expression. `roundedUp(to:)` turns \
    the distance of each place into the limit of its section, and `compassPoint(to:)` says in which \
    of eight directions it is. The sections go in the order of these numbers. With a text, "1 km" \
    would go before "500 m". The names of the districts come from a `leftJoin`, which finds the \
    district of each place with the spatial index and `covers(_:)`.
    """

struct PlaceSection: Identifiable, Equatable {
    let title: String
    let places: [NearbyPlace]

    var id: String { title }
}

struct PlaceSections: FetchKeyRequest {
    enum Grouping: String, CaseIterable {
        case distance = "Distance"
        case direction = "Direction"
        case district = "District"
    }

    let grouping: Grouping
    let center: Coordinate

    // The SQL of the sections by distance around Plaça de Catalunya. The distance is
    // ST_Distance("places"."location", MakePoint(2.17, 41.387, 4326), 1), and the limit is
    // (SELECT CASE WHEN "value" <= 500.0 THEN 500.0 WHEN "value" <= 1000.0 THEN 1000.0
    //   WHEN "value" <= 2000.0 THEN 2000.0 END FROM (SELECT distance AS "value"))
    //
    // SELECT "places"."id" AS "id", "places"."name" AS "name", distance AS "distance", limit
    // FROM "places"
    // ORDER BY limit ASC NULLS LAST, distance
    //
    // And the one of the sections by district:
    //
    // SELECT "places"."id" AS "id", "places"."name" AS "name", distance AS "distance", "districts"."name"
    // FROM "places"
    // LEFT JOIN "districts" ON (("districts"."rowid" IN (
    //   SELECT "pkid" FROM (SELECT "places"."location" AS "frame") CROSS JOIN "idx_districts_boundary"
    //   WHERE "xmin" <= MbrMaxX("frame") + 1e-12 AND "xmax" >= MbrMinX("frame") - 1e-12
    //   AND "ymin" <= MbrMaxY("frame") + 1e-12 AND "ymax" >= MbrMinY("frame") - 1e-12
    // ) AND "districts"."rowid" IS NOT NULL))
    //   AND (CASE ST_Intersects("districts"."boundary", "places"."location")
    //     WHEN 1 THEN ST_Covers("districts"."boundary", "places"."location") = 1 ELSE 0 END)
    // ORDER BY "districts"."name" ASC NULLS LAST, distance
    func fetch(_ db: Database) throws -> [PlaceSection] {
        let center = Geometry<SpatiaLiteQueries.Point>(center)
        let places = Place
            .order { $0.location.distance(to: center) }
            .select {
                NearbyPlace.Columns(
                    id: $0.id,
                    name: $0.name,
                    distance: $0.location.distance(to: center)
                )
            }

        switch grouping {
        case .distance:
            return try places
                .fetchAll(
                    db,
                    sectionBy: {
                        $0.location.distance(to: center)
                            .roundedUp(to: [500, 1_000, 2_000])
                            .asc(nulls: .last)
                    }
                )
                .map { section in
                    let title = section.name.map { "Up to \(Int($0)) m" } ?? "Farther"
                    return PlaceSection(title: title, places: Array(section))
                }

        case .direction:
            return try places
                .fetchAll(db, sectionBy: { center.compassPoint(to: $0.location) })
                .map { section in
                    let title = section.name.map { "\($0)".capitalized } ?? "Here"
                    return PlaceSection(title: title, places: Array(section))
                }

        case .district:
            return try places
                .leftJoin(District.all) { places, districts in
                    districts.boundary.spatialIndexIntersects(.bounds(of: places.location))
                        && districts.boundary.covers(places.location)
                }
                .fetchAll(db, sectionBy: { _, districts in districts.name.asc(nulls: .last) })
                .map { section in
                    PlaceSection(title: section.name ?? "No district", places: Array(section))
                }
        }
    }
}

struct SectionsView: View {
    @State private var grouping = PlaceSections.Grouping.distance
    @State private var center = Center.catalunya
    @Fetch private var sections: [PlaceSection] = []

    private var request: PlaceSections {
        PlaceSections(grouping: grouping, center: center.coordinate)
    }

    var body: some View {
        Form {
            Section {
                AboutView(readMe: readMe)
            }
            Section {
                Picker("Sections", selection: $grouping) {
                    ForEach(PlaceSections.Grouping.allCases, id: \.self) { grouping in
                        Text(grouping.rawValue)
                    }
                }
                Picker("From", selection: $center) {
                    ForEach(Center.allCases, id: \.self) { center in
                        Text(center.rawValue)
                    }
                }
            }
            ForEach(sections) { section in
                Section(section.title) {
                    ForEach(section.places) { place in
                        LabeledContent(place.name, value: "\(Int(place.distance.rounded())) m")
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Places in sections")
        .task(id: request) { await requestChanged() }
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
        SectionsView()
    }
}
