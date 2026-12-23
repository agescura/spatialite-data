import Dependencies
import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to find the places around you, with a radius in meters.

    Use the pickers to change the starting point and the radius. The list shows the places inside \
    the radius, the closest first.

    To accomplish this, `isWithin(meters:of:)` first asks the spatial index for the places in the \
    area, and then measures the real distance only for those.
    """

@Selection
struct NearbyPlace: Identifiable, Equatable {
    let id: Int
    let name: String
    let distance: Double
}

extension Place {
    // The SQL for 500 meters around Plaça de Catalunya:
    //
    // SELECT "places"."id" AS "id", "places"."name" AS "name",
    //   ST_Distance("places"."location", MakePoint(2.17, 41.387, 4326), 1) AS "distance"
    // FROM "places"
    // WHERE ((("places"."rowid" IN (
    //   SELECT "pkid" FROM (SELECT BuildCircleMbr(2.17, 41.387, 0.006027031974909526, 4326) AS "frame")
    //   CROSS JOIN "idx_places_location"
    //   WHERE "xmin" <= MbrMaxX("frame") + 1e-12 AND "xmax" >= MbrMinX("frame") - 1e-12
    //   AND "ymin" <= MbrMaxY("frame") + 1e-12 AND "ymax" >= MbrMinY("frame") - 1e-12
    // ) AND "places"."rowid" IS NOT NULL)) AND (
    //   PtDistWithin("places"."location", MakePoint(2.17, 41.387, 4326), 500.0, 1)
    // ))
    // ORDER BY ST_Distance("places"."location", MakePoint(2.17, 41.387, 4326), 1)
    static func nearby(
        _ center: Coordinate,
        meters: Double
    ) -> some SelectStatement<NearbyPlace, Place, ()> {
        Place
            .where { $0.location.isWithin(meters: meters, of: center) }
            .order { $0.location.distance(to: Geometry<SpatiaLiteQueries.Point>(center)) }
            .select {
                NearbyPlace.Columns(
                    id: $0.id,
                    name: $0.name,
                    distance: $0.location.distance(to: Geometry<SpatiaLiteQueries.Point>(center))
                )
            }
    }
}

struct NearbyView: View {
    @State private var center = Center.catalunya
    @State private var meters = 500.0
    @FetchAll private var places: [NearbyPlace]

    private var query: some SelectStatement<NearbyPlace, Place, ()> {
        Place.nearby(center.coordinate, meters: meters)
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
                Picker("Radius", selection: $meters) {
                    ForEach([250.0, 500, 1_000], id: \.self) { meters in
                        Text("\(Int(meters)) m")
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
        .navigationTitle("What is near me?")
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
        NearbyView()
    }
}
