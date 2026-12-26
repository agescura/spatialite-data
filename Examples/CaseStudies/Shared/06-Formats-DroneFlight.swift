import Dependencies
import Foundation
import MapKit
import SpatiaLiteMapKit
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to store several areas, or several points, with their elevation in \
    one geometry.

    Use the picker to choose how high a drone flies. The blue line is its way between the buildings, \
    which are invented. The roofs and the antennas that are as high as the drone, in a building that is \
    less than 20 meters from its way, are in red. A building can have a low roof and a high one, and \
    some buildings have no antennas. The elevations are above the sea, and the street is at 30 meters.

    To accomplish this, one column stores a `MultiPolygonZ`, which is all the roofs of a building, and \
    another one a `MultiPointZ`, which is its antennas. `distance(to:)` measures the meters between the \
    way and the closest roof, without a projection: it works between two geometries of any shape. It \
    measures on the map, so the elevation does not change it. `parts` gives each roof and each antenna, \
    to draw them one by one.
    """

@Table
struct Building: Identifiable, Equatable {
    let id: Int
    var name = ""
    var roofs: Geometry<MultiPolygonZ>
    var antennas: Geometry<MultiPointZ>?
}

extension Building {
    static func createTable(_ db: Database) throws {
        try #sql(
            """
            CREATE TABLE "buildings" (
                "id" INTEGER PRIMARY KEY NOT NULL,
                "name" TEXT NOT NULL DEFAULT ''
            )
            """
        )
        .execute(db)
        _ = try Building.addGeometryColumn(\.roofs).fetchOne(db)
        _ = try Building.addGeometryColumn(\.antennas).fetchOne(db)
        try Building.insert {
            Building(
                id: 1,
                name: "School",
                roofs: Geometry([roof(across: 1.1...1.9, up: 2.5...2.87, from: 48, to: 48)])
            )
            Building(
                id: 2,
                name: "Market",
                // Its two roofs go up to the same place in the middle.
                roofs: Geometry([
                    roof(across: 2.1...2.9, up: 2.1...2.5, from: 46, to: 58),
                    roof(across: 2.1...2.9, up: 2.5...2.95, from: 58, to: 46),
                ])
            )
            Building(
                id: 3,
                name: "Hotel",
                roofs: Geometry([
                    roof(across: 2.1...2.9, up: 3.1...3.4, from: 52, to: 52),
                    roof(across: 2.1...2.4, up: 3.5...3.9, from: 78, to: 78),
                ]),
                antennas: Geometry([point(2.2, 3.7, elevation: 84), point(2.3, 3.6, elevation: 82)])
            )
            Building(
                id: 4,
                name: "Radio station",
                roofs: Geometry([roof(across: 3.08...3.5, up: 4.1...4.9, from: 55, to: 55)]),
                antennas: Geometry([point(3.3, 4.5, elevation: 95)])
            )
            Building(
                id: 5,
                name: "Hospital",
                roofs: Geometry([
                    roof(across: 4.3...4.9, up: 3.2...3.5, from: 62, to: 62),
                    roof(across: 4.3...4.9, up: 3.5...3.8, from: 66, to: 70),
                ]),
                antennas: Geometry([point(4.6, 3.4, elevation: 104)])
            )
        }
        .execute(db)
    }

    /// It goes along a street, and turns to the left.
    static let flight = Geometry<LineString>(
        [point(1, 3, elevation: 0), point(3, 3, elevation: 0), point(3, 5, elevation: 0)].map(\.coordinate)
    )

    // In the blocks of "Find a route", where every street is one more than the one before.
    private static func point(_ across: Double, _ up: Double, elevation: Double) -> ElevatedCoordinate {
        ElevatedCoordinate(
            Coordinate(
                latitude: 41.38955 + 0.0009 * across + 0.0009 * up,
                longitude: 2.1684 + 0.001175 * across - 0.00118 * up
            ),
            elevation: elevation
        )
    }

    private static func roof(
        across: ClosedRange<Double>, up: ClosedRange<Double>, from low: Double, to high: Double
    ) -> [[ElevatedCoordinate]] {
        [
            [
                point(across.lowerBound, up.lowerBound, elevation: low),
                point(across.upperBound, up.lowerBound, elevation: low),
                point(across.upperBound, up.upperBound, elevation: high),
                point(across.lowerBound, up.upperBound, elevation: high),
                point(across.lowerBound, up.lowerBound, elevation: low),
            ]
        ]
    }
}

@Selection
struct Obstacle: Identifiable, Equatable {
    let id: Building.ID
    let name: String
    let roofs: Geometry<MultiPolygonZ>
    let antennas: Geometry<MultiPointZ>?
    let meters: Double
    let highest: Double
}

extension Obstacle {
    static let safeMeters = 20.0

    func isInTheWay(at elevation: Double) -> Bool {
        meters < Self.safeMeters && highest >= elevation
    }
}

extension Building {
    // The SQL, where `distance` is all that it takes to find the closest places of the way and the roofs
    // in meters, because SpatiaLite looks for them in degrees:
    //
    // SELECT "buildings"."id" AS "id", "buildings"."name" AS "name",
    //   "buildings"."roofs" AS "roofs", "buildings"."antennas" AS "antennas", distance AS "meters",
    //   max(ST_MaxZ("buildings"."roofs"), ifnull(ST_MaxZ("buildings"."antennas"), 0)) AS "highest"
    // FROM "buildings"
    // ORDER BY "buildings"."id"
    static func obstacles(along flight: Geometry<LineString>) -> Select<Obstacle, Building, ()> {
        Building
            .order(by: \.id)
            .select {
                Obstacle.Columns(
                    id: $0.id,
                    name: $0.name,
                    roofs: $0.roofs,
                    antennas: $0.antennas,
                    meters: $0.roofs.distance(to: flight),
                    highest: #sql("max(ST_MaxZ(\($0.roofs)), ifnull(ST_MaxZ(\($0.antennas)), 0))")
                )
            }
    }
}

extension Geometry where Shape == PolygonZ {
    var highest: Double {
        coordinates.joined().map(\.elevation).max() ?? 0
    }
}

struct DroneFlightView: View {
    @State private var elevation = 60.0
    @FetchAll(Building.obstacles(along: Building.flight)) private var buildings

    var body: some View {
        Form {
            Section {
                AboutView(readMe: readMe)
            }
            Section {
                Picker("Elevation of the drone", selection: $elevation) {
                    ForEach([45.0, 50, 60, 90, 100], id: \.self) { elevation in
                        Text(meters(elevation))
                    }
                }
                map
            }
            Section(buildings.contains { $0.isInTheWay(at: elevation) } ? "It cannot fly" : "It can fly") {
                ForEach(buildings) { building in
                    LabeledContent(
                        building.name,
                        value: "\(meters(building.meters)) away, up to \(meters(building.highest))"
                    )
                    .foregroundStyle(building.isInTheWay(at: elevation) ? .red : .primary)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Drone flight")
    }

    private var map: some View {
        Map(initialPosition: .region(.flight), interactionModes: []) {
            ForEach(buildings) { building in
                let isInTheWay = building.isInTheWay(at: elevation)
                ForEach(building.roofs.parts, id: \.self) { roof in
                    let color = isInTheWay && roof.highest >= elevation ? Color.red : .gray
                    MapPolygon(roof)
                        .foregroundStyle(color.opacity(0.4))
                        .stroke(color, lineWidth: 1)
                }
                ForEach(building.antennas?.parts ?? [], id: \.self) { antenna in
                    let isAsHigh = isInTheWay && antenna.coordinates.elevation >= elevation
                    Annotation("", coordinate: CLLocationCoordinate2D(antenna.coordinates.coordinate)) {
                        Circle()
                            .fill(isAsHigh ? .red : .gray)
                            .stroke(.white, lineWidth: 1)
                            .frame(width: 10, height: 10)
                    }
                }
            }
            MapPolyline(Building.flight)
                .stroke(.blue, lineWidth: 4)
        }
        .frame(height: .mapHeight)
        .listRowInsets(EdgeInsets())
    }

    private func meters(_ length: Double) -> String {
        "\(length.formatted(.number.precision(.fractionLength(0)))) m"
    }
}

extension MKCoordinateRegion {
    fileprivate static let flight = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 41.3950, longitude: 2.1677),
        span: MKCoordinateSpan(latitudeDelta: 0.005, longitudeDelta: 0.007)
    )
}

#Preview(
    traits: .dependencies {
        try $0.bootstrapDatabase()
    }
) {
    NavigationStack {
        DroneFlightView()
    }
}
