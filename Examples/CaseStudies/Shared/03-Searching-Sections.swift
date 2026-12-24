import Dependencies
import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to show the places in sections, by their distance or by their \
    direction.

    Use the pickers to change the sections and the starting point.

    To accomplish this, the `sectionBy` of SQLiteData takes any expression. `roundedUp(to:)` turns \
    the distance of each place into the limit of its section, and `compassPoint(to:)` says in which \
    of eight directions it is. The sections go in the order of these numbers. With a text, "1 km" \
    would go before "500 m".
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
