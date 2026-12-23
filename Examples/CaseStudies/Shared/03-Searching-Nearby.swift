import Dependencies
import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to find the places around you, with a radius in meters.

    `isWithin(meters:of:)` first asks the spatial index for the places in the area, and then \
    measures the real distance only for those.
    """

@Selection
struct NearbyPlace: Identifiable, Equatable {
    let id: Int
    let name: String
    let distance: Double
}

extension Place {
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

enum Center: String, CaseIterable {
    case catalunya = "Plaça de Catalunya"
    case sagradaFamilia = "Sagrada Família"

    var coordinate: Coordinate {
        switch self {
        case .catalunya: Coordinate(latitude: 41.3870, longitude: 2.1700)
        case .sagradaFamilia: Coordinate(latitude: 41.4036, longitude: 2.1744)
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
