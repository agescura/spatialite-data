import Dependencies
import Foundation
import MapKit
import SpatiaLiteMapKit
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to sort places by the time that it takes to walk to them, and \
    not only by how far they are in a straight line.

    Use the pickers to choose where you are and the order of the list. From Casa Batlló, the \
    pharmacy of Diputació is the closest one in a straight line, but the one of Mallorca takes less \
    time: the streets have no diagonals, and some of them have more traffic lights to wait for.

    To accomplish this, each pharmacy has the corner where it is, and there is a search of the \
    network in every row: `route(from:to:)` takes the corner from the column. Nobody needs a route \
    to the corner where they already are, so there is none, and a `CASE` gives 0 minutes. \
    `distance(to:)` is the straight line.
    """

@Table
struct Pharmacy: Identifiable, Equatable {
    let id: Int
    var name = ""
    var cornerID: Corner.ID
    var location: Geometry<SpatiaLiteQueries.Point>
}

extension Pharmacy {
    static func createTable(_ db: Database) throws {
        try #sql(
            """
            CREATE TABLE "pharmacies" (
                "id" INTEGER PRIMARY KEY NOT NULL,
                "name" TEXT NOT NULL DEFAULT '',
                "cornerID" INTEGER NOT NULL REFERENCES "corners"("id")
            )
            """
        )
        .execute(db)
        _ = try Pharmacy.addGeometryColumn(\.location).fetchOne(db)
        try Pharmacy.insert {
            Pharmacy(id: 1, name: "Diputació", column: 1, row: 1)
            Pharmacy(id: 2, name: "Mallorca", column: 0, row: 5)
            Pharmacy(id: 3, name: "Gran Via", column: 1, row: 0)
            Pharmacy(id: 4, name: "Provença", column: 0, row: 6)
            Pharmacy(id: 5, name: "Tetuan", column: 6, row: 0)
        }
        .execute(db)
    }

    private init(id: Int, name: String, column: Int, row: Int) {
        let corner = StreetGrid.coordinate(column, row)
        self.init(
            id: id,
            name: name,
            cornerID: StreetGrid.id(column, row),
            // A few meters from the middle of the street.
            location: Geometry(Coordinate(latitude: corner.latitude + 0.0001, longitude: corner.longitude))
        )
    }
}

@Selection
struct PharmacyOnFoot: Identifiable, Equatable {
    let id: Pharmacy.ID
    let name: String
    let location: Geometry<SpatiaLiteQueries.Point>
    let meters: Double
    /// It is `nil` if no street goes there.
    let minutes: Double?
}

enum PharmacyOrder: String, CaseIterable {
    case onFoot = "On foot"
    case straightLine = "In a straight line"
}

extension Pharmacy {
    // The SQL, where `here` is the place, `corner` is the search for its nearest corner, and `route` is
    // the one of "Find a route", from that corner to "pharmacies"."cornerID":
    //
    // SELECT "pharmacies"."id" AS "id", "pharmacies"."name" AS "name", "pharmacies"."location" AS "location",
    //   ST_Distance("pharmacies"."location", here, 1) AS "meters",
    //   CASE WHEN "pharmacies"."cornerID" = (corner) THEN 0.0 ELSE (SELECT "Cost" FROM (route)) END AS "minutes"
    // FROM "pharmacies"
    // ORDER BY "minutes" NULLS LAST, "meters"
    static func sorted(
        by order: PharmacyOrder, from here: Coordinate
    ) -> Select<PharmacyOnFoot, Pharmacy, ()> {
        let corner = Corner.nearest(to: here)
        return Pharmacy
            .order { _ in
                switch order {
                case .onFoot: #sql(#""minutes" NULLS LAST, "meters""#)
                case .straightLine: #sql(#""meters""#)
                }
            }
            .select {
                let route = Street.network.route(from: corner, to: $0.cornerID)
                return PharmacyOnFoot.Columns(
                    id: $0.id,
                    name: $0.name,
                    location: $0.location,
                    meters: $0.location.distance(to: Geometry<SpatiaLiteQueries.Point>(here)),
                    minutes: #sql(
                        """
                        CASE WHEN \($0.cornerID) = (\(corner)) THEN 0.0 \
                        ELSE (SELECT "Cost" FROM (\(route))) END
                        """
                    )
                )
            }
    }
}

struct ClosestOnFootView: View {
    @State private var place = WalkPlace.casaBatllo
    @State private var order = PharmacyOrder.onFoot
    @FetchAll(Street.order(by: \.id)) private var streets
    @FetchAll private var pharmacies: [PharmacyOnFoot]

    private var query: Select<PharmacyOnFoot, Pharmacy, ()> {
        Pharmacy.sorted(by: order, from: place.coordinate)
    }

    var body: some View {
        Form {
            Section {
                AboutView(readMe: readMe)
            }
            Section {
                Picker("From", selection: $place) {
                    ForEach(WalkPlace.allCases, id: \.self) { place in
                        Text(place.rawValue)
                    }
                }
                Picker("Closest", selection: $order) {
                    ForEach(PharmacyOrder.allCases, id: \.self) { order in
                        Text(order.rawValue)
                    }
                }
            }
            Section("Pharmacies") {
                ForEach(Array(pharmacies.enumerated()), id: \.element.id) { index, pharmacy in
                    LabeledContent("\(index + 1). \(pharmacy.name)") {
                        Text("\(minutes(pharmacy.minutes)), \(meters(pharmacy.meters))")
                    }
                }
                Map(initialPosition: .region(.eixample), interactionModes: []) {
                    ForEach(streets) { street in
                        MapPolyline(street.path)
                            .stroke(.gray, lineWidth: 1)
                    }
                    Annotation("", coordinate: CLLocationCoordinate2D(place.coordinate)) {
                        Image(systemName: "figure.walk.circle.fill")
                            .font(.title2)
                            .foregroundStyle(.white, .blue)
                    }
                    ForEach(Array(pharmacies.enumerated()), id: \.element.id) { index, pharmacy in
                        Annotation("", coordinate: CLLocationCoordinate2D(pharmacy.location.coordinates)) {
                            Image(systemName: "\(index + 1).circle.fill")
                                .font(.title3)
                                .foregroundStyle(.white, .green)
                        }
                    }
                }
                .frame(height: .mapHeight)
                .listRowInsets(EdgeInsets())
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Closest on foot")
        .task(id: query.query) { await queryChanged() }
    }

    private func minutes(_ minutes: Double?) -> String {
        guard let minutes else { return "No route" }
        return "\(minutes.formatted(.number.precision(.fractionLength(0...1)))) min"
    }

    private func meters(_ meters: Double) -> String {
        "\(meters.formatted(.number.precision(.fractionLength(0)))) m"
    }

    private func queryChanged() async {
        await withErrorReporting {
            _ = try await $pharmacies.load(query, animation: .default)
        }
    }
}

#Preview(
    traits: .dependencies {
        try $0.bootstrapDatabase()
    }
) {
    NavigationStack {
        ClosestOnFootView()
    }
}
