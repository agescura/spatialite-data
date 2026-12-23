import Dependencies
import Foundation
import MapKit
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to find a route in a network of streets, without a server.

    The network has 49 corners of the Eixample. Use the pickers to choose where the walk starts \
    and ends, and the list shows the streets to take. The fastest route is not always the \
    shortest: Consell de Cent and Girona have no cars, so there are no traffic lights to wait \
    for. The orange points are the corners that you can reach in the time of the last picker.

    To accomplish this, `CreateRouting` builds a routing table from the table of streets. A \
    query with `NodeFrom` and `NodeTo` gives the route and its streets, and one with `NodeFrom` \
    and `Cost` gives every corner that is not farther. Both are written with `#sql`, because \
    this package has no routing. `isNearest(_:to:within:)` finds the corner where the walk starts.
    """

@Table
struct Corner: Identifiable, Equatable {
    let id: Int
    var location: Geometry<SpatiaLiteQueries.Point>
}

@Table
struct Street: Identifiable, Equatable {
    let id: Int
    var name = ""
    var startID: Corner.ID
    var endID: Corner.ID
    var minutes: Double
    var path: Geometry<LineString>
}

extension Corner {
    static func createTable(_ db: Database) throws {
        try #sql(
            """
            CREATE TABLE "corners" (
                "id" INTEGER PRIMARY KEY NOT NULL
            )
            """
        )
        .execute(db)
        _ = try Corner.addGeometryColumn(\.location).fetchOne(db)
        _ = try Corner.createSpatialIndex(\.location).fetchOne(db)
        try Corner.insert { StreetGrid.corners }.execute(db)
    }
}

extension Street {
    static func createTable(_ db: Database) throws {
        try #sql(
            """
            CREATE TABLE "streets" (
                "id" INTEGER PRIMARY KEY NOT NULL,
                "name" TEXT NOT NULL DEFAULT '',
                "startID" INTEGER NOT NULL REFERENCES "corners"("id"),
                "endID" INTEGER NOT NULL REFERENCES "corners"("id"),
                "minutes" REAL NOT NULL
            )
            """
        )
        .execute(db)
        _ = try Street.addGeometryColumn(\.path).fetchOne(db)
        try Street.insert { StreetGrid.streets }.execute(db)
        _ = try createNetwork.fetchOne(db)
    }

    // The last two arguments are for the A* algorithm and for walking the streets in both directions.
    // Without the first one, the network does not keep the position of the corners, and the search
    // for reachable corners gives impossible coordinates.
    static var createNetwork: SQLQueryExpression<Bool> {
        #sql(
            """
            SELECT CreateRouting(\
            'streets_data', 'streets_network', 'streets', 'startID', 'endID', \
            'path', 'minutes', 'name', 1, 1)
            """
        )
    }
}

@Selection
struct WalkingRoute: Equatable {
    let minutes: Double
    let path: Geometry<LineString>
}

@Selection
struct WalkingStep: Identifiable, Equatable {
    let id: Int
    let street: String
    let minutes: Double
}

@Selection
struct ReachableCorner: Identifiable, Equatable {
    let id: Corner.ID
    let minutes: Double
    let location: Geometry<SpatiaLiteQueries.Point>
}

extension Corner {
    static func nearest(to coordinate: Coordinate) -> Select<Int, Corner, ()> {
        Corner
            .where { $0.location.isNearest(1, to: coordinate, within: 200) }
            .select(\.id)
    }
}

extension Street {
    // The SQL, where '…' is the search for the nearest corner:
    //
    // WITH "route" AS MATERIALIZED (
    //   SELECT * FROM "streets_network"
    //   WHERE "NodeFrom" = (…) AND "NodeTo" = (…)
    // )
    // SELECT "Cost", CastToXY("Geometry") FROM "route" WHERE "Role" = 'Route'
    static func route(from start: Coordinate, to end: Coordinate) -> SQLQueryExpression<WalkingRoute> {
        #sql(
            """
            \(routeRows(from: start, to: end))
            SELECT "Cost", CastToXY("Geometry") FROM "route" WHERE "Role" = 'Route'
            """
        )
    }

    // The SQL is the same as above, but it reads the other rows of the route:
    //
    // SELECT "RouteRow", "Name", "Cost" FROM "route" WHERE "Role" = 'Link' ORDER BY "RouteRow"
    static func steps(from start: Coordinate, to end: Coordinate) -> SQLQueryExpression<WalkingStep> {
        #sql(
            """
            \(routeRows(from: start, to: end))
            SELECT "RouteRow", "Name", "Cost" FROM "route" WHERE "Role" = 'Link' ORDER BY "RouteRow"
            """
        )
    }

    // The SQL for 5 minutes:
    //
    // SELECT "NodeTo", "Cost", "Geometry"
    // FROM "streets_network"
    // WHERE "NodeFrom" = (…) AND "Cost" <= 5.0
    static func corners(
        within minutes: Double,
        of start: Coordinate
    ) -> SQLQueryExpression<ReachableCorner> {
        #sql(
            """
            SELECT "NodeTo", "Cost", "Geometry"
            FROM "streets_network"
            WHERE "NodeFrom" = (\(Corner.nearest(to: start))) AND "Cost" <= \(minutes)
            """
        )
    }

    // The routing table only takes the conditions that it knows. With any other one, even a LIMIT,
    // it gives no rows. That is why the rows are read first and filtered later.
    private static func routeRows(from start: Coordinate, to end: Coordinate) -> QueryFragment {
        """
        WITH "route" AS MATERIALIZED (
          SELECT * FROM "streets_network"
          WHERE "NodeFrom" = (\(Corner.nearest(to: start))) AND "NodeTo" = (\(Corner.nearest(to: end)))
        )
        """
    }
}

enum WalkPlace: String, CaseIterable {
    case casaBatllo = "Casa Batlló"
    case pedrera = "La Pedrera"
    case conservatori = "Conservatori"
    case tetuan = "Plaça de Tetuan"

    var coordinate: Coordinate {
        switch self {
        case .casaBatllo: Coordinate(latitude: 41.3917, longitude: 2.1650)
        case .pedrera: Coordinate(latitude: 41.3953, longitude: 2.1619)
        case .conservatori: Coordinate(latitude: 41.3958, longitude: 2.1672)
        case .tetuan: Coordinate(latitude: 41.3949, longitude: 2.1755)
        }
    }
}

struct WalkingDirections: FetchKeyRequest {
    var start = WalkPlace.casaBatllo
    var end = WalkPlace.tetuan
    var minutes = 5.0

    struct Value {
        var route: WalkingRoute?
        var steps: [WalkingStep] = []
        var reachable: [ReachableCorner] = []
    }

    func fetch(_ db: Database) throws -> Value {
        try Value(
            route: Street.route(from: start.coordinate, to: end.coordinate).fetchOne(db),
            steps: Street.steps(from: start.coordinate, to: end.coordinate).fetchAll(db),
            reachable: Street.corners(within: minutes, of: start.coordinate).fetchAll(db)
        )
    }
}

struct WalkingLeg: Equatable {
    var street: String
    var minutes: Double
}

extension [WalkingStep] {
    // There is one step for each block, so the blocks of the same street go together.
    var legs: [WalkingLeg] {
        reduce(into: []) { legs, step in
            if legs.last?.street == step.street {
                legs[legs.count - 1].minutes += step.minutes
            } else {
                legs.append(WalkingLeg(street: step.street, minutes: step.minutes))
            }
        }
    }
}

struct RoutingView: View {
    @State private var request = WalkingDirections()
    @FetchAll(Street.order(by: \.id)) private var streets
    @Fetch(WalkingDirections()) private var directions = WalkingDirections.Value()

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
                Picker("Reachable in", selection: $request.minutes) {
                    ForEach([5.0, 10, 15], id: \.self) { minutes in
                        Text(text(minutes))
                    }
                }
            }
            Section("Route") {
                if let route = directions.route {
                    ForEach(Array(directions.steps.legs.enumerated()), id: \.offset) { _, leg in
                        LabeledContent(leg.street, value: text(leg.minutes))
                    }
                    LabeledContent("Total", value: text(route.minutes))
                        .bold()
                } else {
                    Text("You are already there")
                        .foregroundStyle(.secondary)
                }
                Map(initialPosition: .region(.eixample), interactionModes: []) {
                    ForEach(streets) { street in
                        MapPolyline(coordinates: MapCoordinates(street.path.coordinates).coordinates)
                            .stroke(.gray, lineWidth: 1)
                    }
                    if let route = directions.route {
                        MapPolyline(coordinates: MapCoordinates(route.path.coordinates).coordinates)
                            .stroke(.blue, lineWidth: 5)
                    }
                    ForEach(directions.reachable) { corner in
                        Annotation("", coordinate: CLLocationCoordinate2D(corner.location.coordinates)) {
                            Circle()
                                .fill(.orange)
                                .frame(width: 8, height: 8)
                        }
                    }
                }
                .frame(height: .mapHeight)
                .listRowInsets(EdgeInsets())
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Find a route")
        .task(id: request) { await requestChanged() }
    }

    private var places: some View {
        ForEach(WalkPlace.allCases, id: \.self) { place in
            Text(place.rawValue)
        }
    }

    private func text(_ minutes: Double) -> String {
        "\(minutes.formatted(.number.precision(.fractionLength(0...1)))) min"
    }

    private func requestChanged() async {
        await withErrorReporting {
            _ = try await $directions.load(request, animation: .default)
        }
    }
}

// Seven streets in each direction, with the minutes to walk one block.
private enum StreetGrid {
    static let across = [
        ("Gran Via", 3.0),
        ("Diputació", 2.5),
        ("Consell de Cent", 2),
        ("Aragó", 3),
        ("València", 2.5),
        ("Mallorca", 2.5),
        ("Provença", 2.5),
    ]

    static let up = [
        ("Passeig de Gràcia", 2.5),
        ("Pau Claris", 2.5),
        ("Roger de Llúria", 2.5),
        ("Bruc", 2.5),
        ("Girona", 2),
        ("Bailèn", 2.5),
        ("Passeig de Sant Joan", 2.5),
    ]

    static var corners: [Corner] {
        across.indices.flatMap { row in
            up.indices.map { column in
                Corner(id: id(column, row), location: Geometry(coordinate(column, row)))
            }
        }
    }

    static var streets: [Street] {
        var streets: [Street] = []
        for (row, (name, minutes)) in across.enumerated() {
            for column in up.indices.dropLast() {
                streets.append(
                    Street(
                        id: streets.count + 1,
                        name: name,
                        startID: id(column, row),
                        endID: id(column + 1, row),
                        minutes: minutes,
                        path: Geometry([coordinate(column, row), coordinate(column + 1, row)])
                    )
                )
            }
        }
        for (column, (name, minutes)) in up.enumerated() {
            for row in across.indices.dropLast() {
                streets.append(
                    Street(
                        id: streets.count + 1,
                        name: name,
                        startID: id(column, row),
                        endID: id(column, row + 1),
                        minutes: minutes,
                        path: Geometry([coordinate(column, row), coordinate(column, row + 1)])
                    )
                )
            }
        }
        return streets
    }

    private static func id(_ column: Int, _ row: Int) -> Corner.ID {
        row * up.count + column + 1
    }

    private static func coordinate(_ column: Int, _ row: Int) -> Coordinate {
        Coordinate(
            latitude: 41.38955 + 0.0009 * Double(column) + 0.0009 * Double(row),
            longitude: 2.1684 + 0.001175 * Double(column) - 0.00118 * Double(row)
        )
    }
}

extension MKCoordinateRegion {
    fileprivate static let eixample = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 41.39495, longitude: 2.1684),
        span: MKCoordinateSpan(latitudeDelta: 0.013, longitudeDelta: 0.013)
    )
}

#Preview(
    traits: .dependencies {
        try $0.bootstrapDatabase()
    }
) {
    NavigationStack {
        RoutingView()
    }
}
