import Dependencies
import MapKit
import SpatiaLiteMapKit
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to draw the area where you can walk in some minutes, as the \
    web pages of flats and hotels do.

    Use the picker to choose where you start. The map has the areas of 5, 10 and 15 minutes. They \
    are not circles: they are longer along the streets with no traffic lights. The list says how \
    many streets there are in each area, and the pharmacies.

    To accomplish this, `reachable(from:within:)` gives the minutes to each corner. A street is \
    not all or nothing: with the minutes that are left at a corner, you walk only a part of the \
    next street, and `portion(from:to:)` cuts it there. `buffer(meters:)` makes each part wider, \
    and `union()` makes only one area of all of them.
    """

/// A part of a street that somebody can walk, from one of its two ends.
@Table
struct WalkedPiece {
    let path: Geometry<LineString>?
}

@Selection
struct WalkingArea: Equatable {
    let minutes: Double
    let streets: Geometry<Curves>?
    let area: Geometry<Surface>?
    let metersOfStreets: Double?
    let squareMeters: Double?
}

extension WalkingArea {
    /// A bit more than half of a block, so that the area has no holes between the streets.
    static let metersAround = 75.0

    // The SQL for 5 minutes, where `minutes` is the query of "Where do we meet?", `line` is
    // ST_Transform("streets"."path", 32631), and `Part` is Line_Substring, if it could be projected:
    //
    // WITH "reached" AS (minutes), "parts" AS (
    //   SELECT "streets"."id" AS "streetID",
    //     max(0, min(1, (5.0 - "starts"."minutes") / "streets"."minutes")) AS "fromStart",
    //     max(0, min(1, (5.0 - "ends"."minutes") / "streets"."minutes")) AS "fromEnd"
    //   FROM "streets"
    //   JOIN "reached" AS "starts" ON "starts"."cornerID" = "streets"."startID"
    //   JOIN "reached" AS "ends" ON "ends"."cornerID" = "streets"."endID"
    // ), "walkedPieces" AS (
    //   SELECT ST_Transform(Part(line, 0.0, "fromStart"), 4326) AS "path" … WHERE "fromStart" > 0
    //   UNION ALL
    //   SELECT ST_Transform(Part(line, 1.0 - "fromEnd", 1.0), 4326) AS "path" … WHERE "fromEnd" > 0
    // )
    // SELECT 5.0, ST_Union("path"), ST_Transform(area, 4326),
    //   (SELECT sum(ST_Length(line) * min(1, "fromStart" + "fromEnd")) FROM "parts"), ST_Area(area)
    // FROM "walkedPieces"
    //
    // and `area` is ST_Union(ST_Buffer(ST_Transform("walkedPieces"."path", 32631), 75.0)), for the parts
    // that could be projected.
    static func within(_ minutes: Double, of start: Coordinate) -> SQLQueryExpression<WalkingArea> {
        let zone = SRID.utm(around: Center.catalunya.coordinate)
        let line = Street.columns.path.transform(to: zone)
        let fromStart = #sql(#""parts"."fromStart""#, as: Double.self)
        let fromEnd = #sql(#""parts"."fromEnd""#, as: Double.self)
        let pieces = WalkedPiece.columns.path
        let area = pieces.transform(to: zone).buffer(meters: metersAround).union()
        return #sql(
            """
            WITH "reached" AS (\(Street.minutes(from: Corner.nearest(to: start)))), "parts" AS (
                SELECT \(Street.id) AS "streetID",
                    max(0, min(1, (\(minutes) - "starts"."minutes") / \(Street.columns.minutes))) AS "fromStart",
                    max(0, min(1, (\(minutes) - "ends"."minutes") / \(Street.columns.minutes))) AS "fromEnd"
                FROM \(Street.self)
                JOIN "reached" AS "starts" ON "starts"."cornerID" = \(Street.startID)
                JOIN "reached" AS "ends" ON "ends"."cornerID" = \(Street.endID)
            ), \(WalkedPiece.self) AS (
                SELECT \(line.portion(from: 0.0, to: fromStart).transformToWGS84()) AS "path"
                FROM \(Street.self) JOIN "parts" ON "streetID" = \(Street.id) WHERE \(fromStart) > 0
                UNION ALL
                SELECT \(line.portion(from: 1 - fromEnd, to: 1.0).transformToWGS84())
                FROM \(Street.self) JOIN "parts" ON "streetID" = \(Street.id) WHERE \(fromEnd) > 0
            )
            SELECT \(minutes), \(pieces.union()), \(area.transformToWGS84()), (
                SELECT sum(\(line.length()) * min(1, \(fromStart) + \(fromEnd)))
                FROM \(Street.self) JOIN "parts" ON "streetID" = \(Street.id)
            ), \(area.area())
            FROM \(WalkedPiece.self)
            """
        )
    }
}

struct WalkingAreas: FetchKeyRequest {
    var start = WalkPlace.conservatori

    struct Row: Identifiable, Equatable, Sendable {
        let area: WalkingArea
        let pharmacies: [Pharmacy]

        var id: Double { area.minutes }
    }

    struct Value: Equatable, Sendable {
        var rows: [Row] = []
    }

    func fetch(_ db: Database) throws -> Value {
        var value = Value()
        for minutes in [5.0, 10, 15] {
            guard
                let area = try WalkingArea.within(minutes, of: start.coordinate).fetchOne(db),
                let shape = area.area
            else { continue }
            let pharmacies = try Pharmacy
                .where { $0.location.intersects(shape) }
                .order(by: \.name)
                .fetchAll(db)
            value.rows.append(Row(area: area, pharmacies: pharmacies))
        }
        return value
    }
}

struct WalkingAreaView: View {
    @State private var request = WalkingAreas()
    @Fetch(WalkingAreas()) private var value = WalkingAreas.Value()

    var body: some View {
        Form {
            Section {
                AboutView(readMe: readMe)
            }
            Section {
                Picker("From", selection: $request.start)
                Map(initialPosition: .region(.eixample), interactionModes: []) {
                    // The biggest one is below the others.
                    ForEach(value.rows.reversed()) { row in
                        MapGeometry(row.area.area)
                            .foregroundStyle(color(of: row).opacity(0.3))
                            .stroke(color(of: row))
                    }
                    ForEach(value.rows.last?.pharmacies ?? []) { pharmacy in
                        Marker(pharmacy.name, systemImage: "cross.fill", coordinate: pharmacy.location)
                            .tint(.green)
                    }
                    Marker("You", systemImage: "figure.walk", coordinate: request.start.coordinate.point)
                }
                .mapRow()
            }
            ForEach(value.rows) { row in
                Section {
                    LabeledContent("Streets", value: row.area.metersOfStreets ?? 0, format: .kilometers)
                    LabeledContent("Area", value: row.area.squareMeters ?? 0, format: .hectares)
                    LabeledContent("Pharmacies") {
                        Text(row.pharmacies.isEmpty ? "None" : row.pharmacies.map(\.name).formatted())
                    }
                } header: {
                    Label {
                        Text(row.area.minutes, format: .minutes)
                    } icon: {
                        Image(systemName: "circle.fill")
                            .foregroundStyle(color(of: row))
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("How far can I walk?")
        .task(id: request) { await requestChanged() }
    }

    private func color(of row: WalkingAreas.Row) -> Color {
        switch row.area.minutes {
        case ...5: .blue
        case ...10: .orange
        default: .red
        }
    }

    private func requestChanged() async {
        await withErrorReporting {
            _ = try await $value.load(request, animation: .default)
        }
    }
}

#Preview(
    traits: .dependencies {
        try $0.bootstrapDatabase()
    }
) {
    NavigationStack {
        WalkingAreaView()
    }
}
