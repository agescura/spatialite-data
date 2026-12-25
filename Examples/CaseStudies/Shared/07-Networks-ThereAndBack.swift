import Dependencies
import Foundation
import MapKit
import SpatiaLiteMapKit
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to have several networks of the same streets, and how to respect \
    the direction of the traffic.

    Use the pickers to choose the places, and how to go. On foot, the way back takes the same time. \
    A car has to go around some blocks, because most of the streets go only one way, so the way back \
    is another one. The directions of this map are invented.

    To accomplish this, the table has the minutes on foot and by car, and two calls to \
    `network(_:from:to:path:cost:name:isTwoWay:)` make a network of each. In the one for cars, \
    `isTwoWay` is `false`: a street with two directions has another row for the way back. \
    `offset(meters:)` draws each way on the right side of its street, so one does not hide the other.
    """

@Table
struct Road: Identifiable, Equatable {
    let id: Int
    var name = ""
    var startID: Corner.ID
    var endID: Corner.ID
    var walkingMinutes: Double
    var drivingMinutes: Double
    var path: Geometry<LineString>
}

extension Road {
    static let walking = network(
        "walking", from: \.startID, to: \.endID, path: \.path, cost: \.walkingMinutes, name: \.name
    )
    static let driving = network(
        "driving", from: \.startID, to: \.endID, path: \.path, cost: \.drivingMinutes, name: \.name,
        isTwoWay: false
    )

    static func createTable(_ db: Database) throws {
        try #sql(
            """
            CREATE TABLE "roads" (
                "id" INTEGER PRIMARY KEY NOT NULL,
                "name" TEXT NOT NULL DEFAULT '',
                "startID" INTEGER NOT NULL REFERENCES "corners"("id"),
                "endID" INTEGER NOT NULL REFERENCES "corners"("id"),
                "walkingMinutes" REAL NOT NULL,
                "drivingMinutes" REAL NOT NULL
            )
            """
        )
        .execute(db)
        _ = try Road.addGeometryColumn(\.path).fetchOne(db)
        try Road.insert { roads }.execute(db)
        _ = try walking.create().fetchOne(db)
        _ = try driving.create().fetchOne(db)
    }

    // The streets of "Find a route", with the directions of the traffic. A car also goes slowly where
    // people walk.
    private static var roads: [Road] {
        let bothWays: Set = ["Gran Via", "Passeig de Gràcia", "Passeig de Sant Joan"]
        let theOtherWay: Set = ["Consell de Cent", "València", "Provença", "Pau Claris", "Bruc", "Bailèn"]
        let slow: Set = ["Consell de Cent", "Girona"]
        var roads: [Road] = []
        for street in StreetGrid.streets {
            let road = Road(
                id: roads.count + 1,
                name: street.name,
                startID: street.startID,
                endID: street.endID,
                walkingMinutes: street.minutes,
                drivingMinutes: slow.contains(street.name) ? 2 : 0.5,
                path: street.path
            )
            if !theOtherWay.contains(street.name) {
                roads.append(road)
            }
            if theOtherWay.contains(street.name) || bothWays.contains(street.name) {
                roads.append(road.reversed(id: roads.count + 1))
            }
        }
        return roads
    }

    private func reversed(id: Int) -> Road {
        Road(
            id: id,
            name: name,
            startID: endID,
            endID: startID,
            walkingMinutes: walkingMinutes,
            drivingMinutes: drivingMinutes,
            path: Geometry(path.coordinates.reversed())
        )
    }
}

enum Transport: String, CaseIterable {
    case car = "By car"
    case onFoot = "On foot"

    var network: RoutingNetwork<Corner.ID, WGS84> {
        switch self {
        case .car: Road.driving
        case .onFoot: Road.walking
        }
    }
}

@Selection
struct OneWay: Identifiable, Equatable {
    /// 1 is the way there, and 2 is the way back.
    let id: Int
    let minutes: Double
    let path: Geometry<Curves>?
}

extension OneWay {
    static let metersFromTheMiddle = 12.0

    // The SQL, where `route` is the one of "Find a route" in the network of the transport, there and
    // back, and `line` is all that it takes to have its path in UTM, if it has a length:
    //
    // WITH "ways"("id", "minutes", "path") AS (
    //   SELECT 1, * FROM (route) UNION ALL SELECT 2, * FROM (route)
    // )
    // SELECT "id", "minutes", ST_Transform(ST_OffsetCurve(line, -12.0), 4326) FROM "ways" ORDER BY "id"
    static func thereAndBack(
        from start: Coordinate, to end: Coordinate, by transport: Transport
    ) -> SQLQueryExpression<OneWay> {
        let start = Corner.nearest(to: start)
        let end = Corner.nearest(to: end)
        let zone = SRID.utm(around: Center.catalunya.coordinate)
        let path = #sql(#""path""#, as: Geometry<LineString>.self)
            .transform(to: zone)
            .offset(meters: -metersFromTheMiddle)
            .transformToWGS84()
        return #sql(
            """
            WITH "ways"("id", "minutes", "path") AS (
                SELECT 1, * FROM (\(transport.network.route(from: start, to: end)))
                UNION ALL SELECT 2, * FROM (\(transport.network.route(from: end, to: start)))
            )
            SELECT "id", "minutes", \(path) FROM "ways" ORDER BY "id"
            """
        )
    }
}

struct ThereAndBack: FetchKeyRequest {
    var start = WalkPlace.casaBatllo
    var end = WalkPlace.conservatori
    var transport = Transport.car

    struct Value {
        var there: OneWay?
        var back: OneWay?
        var streetsThere: [WalkingLeg] = []
        var streetsBack: [WalkingLeg] = []
    }

    func fetch(_ db: Database) throws -> Value {
        let ways = try OneWay
            .thereAndBack(from: start.coordinate, to: end.coordinate, by: transport)
            .fetchAll(db)
        func streets(from start: WalkPlace, to end: WalkPlace) throws -> [WalkingLeg] {
            try transport.network
                .steps(from: Corner.nearest(to: start.coordinate), to: Corner.nearest(to: end.coordinate))
                .fetchAll(db)
                .legs
        }
        return Value(
            there: ways.first { $0.id == 1 },
            back: ways.first { $0.id == 2 },
            streetsThere: try streets(from: start, to: end),
            streetsBack: try streets(from: end, to: start)
        )
    }
}

struct ThereAndBackView: View {
    @State private var request = ThereAndBack()
    @FetchAll(Street.order(by: \.id)) private var streets
    @Fetch(ThereAndBack()) private var ways = ThereAndBack.Value()

    var body: some View {
        Form {
            Section {
                AboutView(readMe: readMe)
            }
            Section {
                Picker("From", selection: $request.start) {
                    places
                }
                Picker("To", selection: $request.end) {
                    places
                }
                Picker("How", selection: $request.transport) {
                    ForEach(Transport.allCases, id: \.self) { transport in
                        Text(transport.rawValue)
                    }
                }
                Map(initialPosition: .region(.eixample), interactionModes: []) {
                    ForEach(streets) { street in
                        MapPolyline(street.path)
                            .stroke(.gray, lineWidth: 1)
                    }
                    ForEach(ways.there?.path?.parts ?? [], id: \.self) { line in
                        MapPolyline(line)
                            .stroke(.blue, lineWidth: 4)
                    }
                    ForEach(ways.back?.path?.parts ?? [], id: \.self) { line in
                        MapPolyline(line)
                            .stroke(.orange, lineWidth: 4)
                    }
                    marker("a.circle.fill", at: request.start)
                    marker("b.circle.fill", at: request.end)
                }
                .frame(height: .mapHeight)
                .listRowInsets(EdgeInsets())
            }
            section("There", color: .blue, way: ways.there, streets: ways.streetsThere)
            section("Back", color: .orange, way: ways.back, streets: ways.streetsBack)
        }
        .formStyle(.grouped)
        .navigationTitle("There and back")
        .task(id: request) { await requestChanged() }
    }

    private var places: some View {
        ForEach(WalkPlace.allCases, id: \.self) { place in
            Text(place.rawValue)
        }
    }

    private func marker(_ name: String, at place: WalkPlace) -> some MapContent {
        Annotation("", coordinate: CLLocationCoordinate2D(place.coordinate)) {
            Image(systemName: name)
                .font(.title2)
                .foregroundStyle(.white, .black)
        }
    }

    private func section(_ title: String, color: Color, way: OneWay?, streets: [WalkingLeg]) -> some View {
        Section(title) {
            if let way {
                ForEach(Array(streets.enumerated()), id: \.offset) { _, street in
                    LabeledContent(street.street, value: text(street.minutes))
                }
                LabeledContent("Total", value: text(way.minutes))
                    .bold()
                    .foregroundStyle(color)
            } else {
                Text("You are already there")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func text(_ minutes: Double) -> String {
        "\(minutes.formatted(.number.precision(.fractionLength(0...1)))) min"
    }

    private func requestChanged() async {
        await withErrorReporting {
            _ = try await $ways.load(request, animation: .default)
        }
    }
}

#Preview(
    traits: .dependencies {
        try $0.bootstrapDatabase()
    }
) {
    NavigationStack {
        ThereAndBackView()
    }
}
