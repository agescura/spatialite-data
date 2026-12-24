import Dependencies
import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to show the places in sections: first the ones at 500 m or \
    less, then the ones up to 1 km, and so on.

    Use the picker to change the starting point, and see how the places change their section.

    To accomplish this, `roundedUp(to:)` turns the distance of each place into the limit of its \
    section, and the `sectionBy` of SQLiteData groups the places by that number. Do not use a text \
    for this: the section "1 km" would go before "500 m".
    """

struct PlacesByDistance: FetchKeyRequest {
    static let limits = [500.0, 1_000, 2_000]

    let center: Coordinate

    // The SQL around Plaça de Catalunya. The distance is
    // ST_Distance("places"."location", MakePoint(2.17, 41.387, 4326), 1), and the limit is
    // (SELECT CASE WHEN "value" <= 500.0 THEN 500.0 WHEN "value" <= 1000.0 THEN 1000.0
    //   WHEN "value" <= 2000.0 THEN 2000.0 END FROM (SELECT distance AS "value"))
    //
    // SELECT "places"."id" AS "id", "places"."name" AS "name", distance AS "distance", limit
    // FROM "places"
    // ORDER BY limit ASC NULLS LAST, distance
    func fetch(_ db: Database) throws -> ResultsSectionCollection<NearbyPlace, Double?> {
        let center = Geometry<SpatiaLiteQueries.Point>(center)
        return try Place
            .order { $0.location.distance(to: center) }
            .select {
                NearbyPlace.Columns(
                    id: $0.id,
                    name: $0.name,
                    distance: $0.location.distance(to: center)
                )
            }
            .fetchAll(
                db,
                sectionBy: {
                    $0.location.distance(to: center).roundedUp(to: Self.limits).asc(nulls: .last)
                }
            )
    }
}

struct SectionsView: View {
    @State private var center = Center.catalunya
    @Fetch private var sections = PlacesByDistance.Value()

    var body: some View {
        Form {
            Section {
                AboutView(readMe: readMe)
            }
            Section {
                Picker("From", selection: $center) {
                    ForEach(Center.allCases, id: \.self) { center in
                        Text(center.rawValue)
                    }
                }
            }
            ForEach(sections) { section in
                Section(section.name.map { "Up to \(Int($0)) m" } ?? "Farther") {
                    ForEach(section) { place in
                        LabeledContent(place.name, value: "\(Int(place.distance.rounded())) m")
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Places in sections")
        .task(id: center) { await centerChanged() }
    }

    private func centerChanged() async {
        await withErrorReporting {
            _ = try await $sections.load(
                PlacesByDistance(center: center.coordinate),
                animation: .default
            )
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
