import Dependencies
import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to find the places closest to a point, when you know how many \
    you want but not how far away they are.

    Use the pickers to change the starting point and the number of places. The list shows them, the \
    closest first.

    To accomplish this, `nearest(_:to:within:by:)` asks the spatial index for the places inside a \
    radius, 5 km here, and gives the closest ones. After a `where`, it gives the closest ones that \
    pass the filter.
    """

@Selection
struct NearestPlace: Identifiable, Equatable {
    let id: Int
    let name: String
    let distance: Double
}

extension Place {
    // The SQL for the 3 places closest to Plaça de Catalunya:
    //
    // SELECT "places"."id" AS "id", "places"."name" AS "name",
    //   ST_Distance("places"."location", MakePoint(2.17, 41.387, 4326), 1) AS "distance"
    // FROM "places"
    // WHERE ((("places"."rowid" IN (
    //   SELECT "pkid" FROM (SELECT BuildCircleMbr(2.17, 41.387, 0.06027032455902142, 4326) AS "frame")
    //   CROSS JOIN "idx_places_location"
    //   WHERE "xmin" <= MbrMaxX("frame") + 1e-12 AND "xmax" >= MbrMinX("frame") - 1e-12
    //   AND "ymin" <= MbrMaxY("frame") + 1e-12 AND "ymax" >= MbrMinY("frame") - 1e-12
    // ) AND "places"."rowid" IS NOT NULL)) AND (
    //   PtDistWithin("places"."location", MakePoint(2.17, 41.387, 4326), 5000.0, 1)
    // ))
    // ORDER BY ST_Distance("places"."location", MakePoint(2.17, 41.387, 4326), 1)
    // LIMIT 3
    static func nearest(
        _ limit: Int,
        to center: Coordinate
    ) -> some SelectStatement<NearestPlace, Place, ()> {
        Place
            .nearest(limit, to: center, within: 5_000, by: \.location)
            .select {
                NearestPlace.Columns(
                    id: $0.id,
                    name: $0.name,
                    distance: $0.location.distance(to: Geometry<SpatiaLiteQueries.Point>(center))
                )
            }
    }
}

struct NearestView: View {
    @State private var center = Center.catalunya
    @State private var limit = 3
    @FetchAll private var places: [NearestPlace]

    private var query: some SelectStatement<NearestPlace, Place, ()> {
        Place.nearest(limit, to: center.coordinate)
    }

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
                Picker("How many", selection: $limit) {
                    ForEach([1, 3, 5], id: \.self) { limit in
                        Text("\(limit)")
                    }
                }
            }
            Section("Places") {
                ForEach(places) { place in
                    LabeledContent(place.name, value: "\(Int(place.distance.rounded())) m")
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Nearest")
        .task(id: query.query) { await queryChanged() }
    }

    private func queryChanged() async {
        await withErrorReporting {
            _ = try await $places.load(query, animation: .default)
        }
    }
}

#Preview(
    traits: .dependencies {
        try $0.bootstrapDatabase()
    }
) {
    NavigationStack {
        NearestView()
    }
}
