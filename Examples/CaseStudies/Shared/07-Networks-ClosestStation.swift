import Dependencies
import Foundation
import MapKit
import SpatiaLiteMapKit
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to divide a city between its metro stations, along the streets.

    Every corner has the color of the station that takes the least time on foot. Use the picker to \
    see the closest station in a straight line instead: some of the corners change their color, \
    because the walk goes around the blocks. The list says how many corners each station has, and \
    how long the longest walk is.

    To accomplish this, the statement has a search of the same network for each station, \
    `reachable(from:within:)`, and a `UNION` puts them together. `row_number()` keeps the best \
    station of each corner. It is much faster than to look for a route from every corner to every \
    station.
    """

@Table
struct Station: Identifiable, Equatable {
    let id: Int
    var name = ""
    var cornerID: Corner.ID
}

extension Station {
    static func createTable(_ db: Database) throws {
        try #sql(
            """
            CREATE TABLE "stations" (
                "id" INTEGER PRIMARY KEY NOT NULL,
                "name" TEXT NOT NULL DEFAULT '',
                "cornerID" INTEGER NOT NULL REFERENCES "corners"("id")
            )
            """
        )
        .execute(db)
        try Station.insert {
            Station(id: 1, name: "Passeig de Gràcia", cornerID: StreetGrid.id(0, 3))
            Station(id: 2, name: "Diagonal", cornerID: StreetGrid.id(0, 6))
            Station(id: 3, name: "Girona", cornerID: StreetGrid.id(4, 2))
            Station(id: 4, name: "Verdaguer", cornerID: StreetGrid.id(6, 6))
            Station(id: 5, name: "Tetuan", cornerID: StreetGrid.id(6, 0))
        }
        .execute(db)
    }
}

@Selection
struct ServedCorner: Identifiable, Equatable {
    let id: Corner.ID
    let location: Geometry<SpatiaLiteQueries.Point>
    let stationID: Station.ID
    let minutes: Double
    let stationInAStraightLineID: Station.ID
}

private enum Entrance: AliasName {}

extension ServedCorner {
    // The SQL for two stations at the corners 22 and 43, where `minutes` is the query of "Where do we
    // meet?", from the corner of each one:
    //
    // WITH "walks" AS (
    //   SELECT 1 AS "stationID", * FROM (minutes) UNION ALL SELECT 2 AS "stationID", * FROM (minutes)
    // ), "stationsOfEachCorner" AS (
    //   SELECT *, row_number() OVER (PARTITION BY "cornerID" ORDER BY "minutes", "stationID") AS "position"
    //   FROM "walks"
    // )
    // SELECT "corners"."id", "corners"."location", "stationID", "minutes", (
    //   SELECT "stations"."id" FROM "stations"
    //   JOIN "corners" AS "entrances" ON ("stations"."cornerID") = ("entrances"."id")
    //   ORDER BY ST_Distance("entrances"."location", "corners"."location", 1), "stations"."id"
    //   LIMIT 1
    // )
    // FROM "corners"
    // JOIN "stationsOfEachCorner" ON "cornerID" = "corners"."id" AND "position" = 1
    // ORDER BY "corners"."id"
    static func all(for stations: [Station]) -> SQLQueryExpression<ServedCorner> {
        let walks = stations.map { station -> QueryFragment in
            """
            SELECT \(station.id) AS "stationID", * FROM (\(Street.minutes(from: station.cornerID)))
            """
        }
        let closestInAStraightLine = Station
            .join(Corner.as(Entrance.self).all) { $0.cornerID.eq($1.id) }
            .order { stations, entrances in
                (entrances.location.distance(to: Corner.columns.location), stations.id)
            }
            .limit(1)
            .select { stations, _ in stations.id }
        return #sql(
            """
            WITH "walks" AS (\(walks.joined(separator: " UNION ALL "))), "stationsOfEachCorner" AS (
                SELECT *, row_number() OVER (
                    PARTITION BY "cornerID" ORDER BY "minutes", "stationID"
                ) AS "position"
                FROM "walks"
            )
            SELECT \(Corner.id), \(Corner.location), "stationID", "minutes", (\(closestInAStraightLine))
            FROM \(Corner.self)
            JOIN "stationsOfEachCorner" ON "cornerID" = \(Corner.id) AND "position" = 1
            ORDER BY \(Corner.id)
            """
        )
    }
}

struct ServedCorners: FetchKeyRequest {
    struct Value: Equatable, Sendable {
        var stations: [Station] = []
        var corners: [ServedCorner] = []
    }

    func fetch(_ db: Database) throws -> Value {
        let stations = try Station.order(by: \.id).fetchAll(db)
        guard !stations.isEmpty else { return Value() }
        return Value(stations: stations, corners: try ServedCorner.all(for: stations).fetchAll(db))
    }
}

struct ClosestStationView: View {
    enum Way: String, CaseIterable {
        case onFoot = "On foot"
        case straightLine = "In a straight line"
    }

    @State private var way = Way.onFoot
    @FetchAll(Street.order(by: \.id)) private var streets
    @Fetch(ServedCorners()) private var served = ServedCorners.Value()

    private var corners: [Station.ID: [ServedCorner]] {
        Dictionary(grouping: served.corners, by: stationID)
    }

    var body: some View {
        Form {
            Section {
                AboutView(readMe: readMe)
            }
            Section {
                Picker("Closest station", selection: $way) {
                    ForEach(Way.allCases, id: \.self) { way in
                        Text(way.rawValue)
                    }
                }
                Map(initialPosition: .region(.eixample), interactionModes: []) {
                    ForEach(streets) { street in
                        MapPolyline(street.path)
                            .stroke(.gray, lineWidth: 1)
                    }
                    ForEach(served.corners) { corner in
                        Annotation("", coordinate: CLLocationCoordinate2D(corner.location.coordinates)) {
                            symbol(of: corner)
                        }
                    }
                }
                .frame(height: .mapHeight)
                .listRowInsets(EdgeInsets())
                LabeledContent("Corners with another station", value: "\(differentCorners)")
            }
            Section("Stations") {
                ForEach(served.stations) { station in
                    LabeledContent {
                        Text(summary(of: station))
                    } label: {
                        Label {
                            Text(station.name)
                        } icon: {
                            Image(systemName: "tram.circle.fill")
                                .foregroundStyle(color(of: station.id))
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Closest station")
    }

    @ViewBuilder
    private func symbol(of corner: ServedCorner) -> some View {
        if served.stations.contains(where: { $0.cornerID == corner.id }) {
            Image(systemName: "tram.circle.fill")
                .font(.title2)
                .foregroundStyle(.white, color(of: stationID(of: corner)))
        } else {
            Circle()
                .fill(color(of: stationID(of: corner)))
                .frame(width: 10, height: 10)
        }
    }

    private var differentCorners: Int {
        served.corners.count { $0.stationID != $0.stationInAStraightLineID }
    }

    private func stationID(of corner: ServedCorner) -> Station.ID {
        switch way {
        case .onFoot: corner.stationID
        case .straightLine: corner.stationInAStraightLineID
        }
    }

    private func summary(of station: Station) -> String {
        let corners = corners[station.id] ?? []
        // The minutes are to the station that takes the least time.
        guard way == .onFoot, let longest = corners.map(\.minutes).max() else {
            return "\(corners.count) corners"
        }
        return "\(corners.count) corners, \(longest.formatted(.number.precision(.fractionLength(0...1)))) min"
    }

    private func color(of id: Station.ID) -> Color {
        let colors: [Color] = [.red, .blue, .green, .orange, .purple]
        return colors[id % colors.count]
    }
}

#Preview(
    traits: .dependencies {
        try $0.bootstrapDatabase()
    }
) {
    NavigationStack {
        ClosestStationView()
    }
}
