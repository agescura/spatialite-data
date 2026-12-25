import Dependencies
import MapKit
import SpatiaLiteData
import SpatiaLiteMapKit
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to search in the part of the world where the longitude goes from \
    180° to -180°.

    The ports are in Fiji and around it, at both sides of the 180° meridian, and the line is a ferry. \
    Use the picker to choose a search. The map shows in blue the ports that it finds. Savusavu and \
    Taveuni are 73 kilometers from each other, but their longitudes are 179.3° and -180.0°.

    To accomplish this, `.box(southWest:northEast:)` takes a west that is greater than the east, and \
    then it crosses the meridian: from 178° to -178.5° there are 3.5 degrees, and not 356.5. \
    `.around(_:meters:)` is what is close to a geometry, and `.circle(center:meters:)` what is close \
    to a point. They are always rectangles, to look in the spatial index. The longitudes in the \
    database go from -180° to 180°.
    """

@Table
struct Port: Identifiable, Equatable {
    let id: Int
    var name = ""
    var location: Geometry<SpatiaLiteQueries.Point>
}

extension Port {
    static func createTable(_ db: Database) throws {
        try #sql(
            """
            CREATE TABLE "ports" (
                "id" INTEGER PRIMARY KEY NOT NULL,
                "name" TEXT NOT NULL DEFAULT ''
            )
            """
        )
        .execute(db)
        _ = try Port.addGeometryColumn(\.location).fetchOne(db)
        _ = try Port.createSpatialIndex(\.location).fetchOne(db)
        try Port.insert {
            Port(id: 1, name: "Suva", location: point(-18.135, 178.425))
            Port(id: 2, name: "Levuka", location: point(-17.683, 178.835))
            Port(id: 3, name: "Savusavu", location: point(-16.778, 179.331))
            Port(id: 4, name: "Labasa", location: point(-16.433, 179.363))
            Port(id: 5, name: "Taveuni", location: point(-16.780, -179.985))
            Port(id: 6, name: "Vanua Balavu", location: point(-17.240, -178.975))
            Port(id: 7, name: "Lakeba", location: point(-18.215, -178.800))
            Port(id: 8, name: "Nadi", location: point(-17.755, 177.420))
            Port(id: 9, name: "Apia", location: point(-13.830, -171.765))
            Port(id: 10, name: "Port Vila", location: point(-17.740, 168.315))
        }
        .execute(db)
    }

    private static func point(_ latitude: Double, _ longitude: Double) -> Geometry<SpatiaLiteQueries.Point> {
        Geometry(Coordinate(latitude: latitude, longitude: longitude))
    }

    static let ferry = Geometry<LineString>([
        Coordinate(latitude: -18.135, longitude: 178.425),
        Coordinate(latitude: -17.750, longitude: 178.950),
        Coordinate(latitude: -17.300, longitude: 179.600),
        Coordinate(latitude: -17.100, longitude: -179.950),
        Coordinate(latitude: -17.050, longitude: -179.500),
        Coordinate(latitude: -17.240, longitude: -178.975),
    ])
}

enum PortSearch: String, CaseIterable {
    case box = "From 178° to -178.5°"
    case ferry = "Around the ferry"
    case taveuni = "Around Taveuni"

    var frame: SearchFrame {
        switch self {
        case .box:
            .box(
                southWest: Coordinate(latitude: -18.5, longitude: 178),
                northEast: Coordinate(latitude: -16, longitude: -178.5)
            )
        case .ferry:
            .around(Port.ferry, meters: 20_000)
        case .taveuni:
            .circle(center: Coordinate(latitude: -16.780, longitude: -179.985), meters: 100_000)
        }
    }
}

extension Port {
    // The SQL for the box, which is a rectangle at each side of the meridian:
    //
    // SELECT "ports"."id", "ports"."name", "ports"."location"
    // FROM "ports"
    // WHERE (("ports"."rowid" IN (
    //   SELECT "pkid" FROM (SELECT BuildMbr(178.0, -18.5, 180.0, -16.0, 4326) AS "frame"
    //     UNION ALL SELECT BuildMbr(-180.0, -18.5, -178.5, -16.0, 4326) AS "frame")
    //   CROSS JOIN "idx_ports_location"
    //   WHERE "xmin" <= MbrMaxX("frame") + 1e-12 AND "xmax" >= MbrMinX("frame") - 1e-12
    //   AND "ymin" <= MbrMaxY("frame") + 1e-12 AND "ymax" >= MbrMinY("frame") - 1e-12
    // ) AND "ports"."rowid" IS NOT NULL))
    // ORDER BY "ports"."id"
    static func found(by search: PortSearch) -> SelectOf<Port> {
        Port
            .where { $0.location.spatialIndexIntersects(search.frame) }
            .order(by: \.id)
    }
}

struct Meridian180View: View {
    @State private var search = PortSearch.box
    @FetchAll(Port.order(by: \.id)) private var ports
    @FetchAll(Port.none) private var found: [Port]

    var body: some View {
        Form {
            Section {
                AboutView(readMe: readMe)
            }
            Section {
                Picker("Search", selection: $search) {
                    ForEach(PortSearch.allCases, id: \.self) { search in
                        Text(search.rawValue)
                    }
                }
                map
            }
            Section("Found") {
                ForEach(found) { port in
                    LabeledContent(port.name, value: longitude(of: port))
                }
            }
            Section("Not found") {
                ForEach(notFound) { port in
                    LabeledContent(port.name, value: longitude(of: port))
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("The 180° meridian")
        .task(id: search) { await searchChanged() }
    }

    private var notFound: [Port] {
        ports.filter { !found.contains($0) }
    }

    @ViewBuilder
    private var map: some View {
        // The region of a line that crosses the meridian is around the meridian too.
        if let region = MKCoordinateRegion(containing: Port.ferry, margin: 0.6) {
            Map(initialPosition: .region(region), interactionModes: []) {
                MapPolyline(Port.ferry)
                    .stroke(.orange, lineWidth: 3)
                // Each color has its own loop: a map does not draw a place again if only its color changes.
                places(notFound, color: .gray)
                places(found, color: .blue)
            }
            .frame(height: .mapHeight)
            .listRowInsets(EdgeInsets())
        }
    }

    private func places(_ ports: [Port], color: Color) -> some MapContent {
        ForEach(ports) { port in
            Annotation(port.name, coordinate: CLLocationCoordinate2D(port.location.coordinates)) {
                Circle()
                    .fill(color)
                    .stroke(.white, lineWidth: 1)
                    .frame(width: 12, height: 12)
            }
        }
    }

    private func longitude(of port: Port) -> String {
        "\(port.location.coordinates.longitude.formatted(.number.precision(.fractionLength(1))))°"
    }

    private func searchChanged() async {
        await withErrorReporting {
            _ = try await $found.load(Port.found(by: search), animation: .default)
        }
    }
}

#Preview(
    traits: .dependencies {
        try $0.bootstrapDatabase()
    }
) {
    NavigationStack {
        Meridian180View()
    }
}
