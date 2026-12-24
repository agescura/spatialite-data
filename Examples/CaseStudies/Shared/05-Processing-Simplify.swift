import Dependencies
import Foundation
import MapKit
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to make a recorded route smaller, and how much detail that \
    costs.

    The route has 601 points, as if a GPS had saved one every few seconds. Use the picker to \
    choose how far the simplified line can be from the recorded one. With 10 meters, 20 points are \
    enough. The map draws the recorded route in gray and the simplified one in blue. The \
    simplified route is also shorter, because it does not follow the trembling of the GPS.

    To accomplish this, `simplify(tolerance:)` removes points from the projected route, and \
    `hausdorffDistance(to:)` measures how far the two lines are at the worst place. \
    `compressed()` is different: it keeps every point, but in half the space. `byteCount()` asks \
    the database for the size of a geometry, and does not load it.
    """

@Table
struct Recording: Identifiable, Equatable {
    let id: Int
    var path: Geometry<LineString>
}

extension Recording {
    static func createTable(_ db: Database) throws {
        try #sql(
            """
            CREATE TABLE "recordings" (
                "id" INTEGER PRIMARY KEY NOT NULL
            )
            """
        )
        .execute(db)
        _ = try Recording.addGeometryColumn(\.path).fetchOne(db)
        try Recording.insert { Recording(id: 1, path: Geometry(walk)) }.execute(db)
    }

    // From Plaça de Catalunya to Park Güell, with a tremble of a few meters.
    private static var walk: [Coordinate] {
        (0...600).map { step in
            let progress = Double(step) / 600
            let tremble = Double(step)
            return Coordinate(
                latitude: 41.3870 + 0.0275 * progress + 0.0012 * sin(2.5 * .pi * progress)
                    + 0.00003 * sin(1.7 * tremble),
                longitude: 2.1700 - 0.0173 * progress + 0.0025 * sin(3 * .pi * progress)
                    + 0.00004 * cos(2.3 * tremble)
            )
        }
    }
}

@Selection
struct SimplifiedRecording: Equatable {
    let recorded: Geometry<LineString>
    let recordedLength: Double
    let recordedBytes: Int
    let compressedBytes: Int
    let simplified: Geometry<Curves>?
    let simplifiedLength: Double?
    let simplifiedBytes: Int?
    let deviation: Double?
}

extension Recording {
    // The SQL for a tolerance of 10 meters:
    //
    // SELECT "recordings"."path" AS "recorded",
    //   ST_Length("recordings"."path", 1) AS "recordedLength",
    //   length("recordings"."path") AS "recordedBytes",
    //   length(CompressGeometry("recordings"."path")) AS "compressedBytes",
    //   ST_Transform(
    //     ST_SimplifyPreserveTopology(ST_Transform("recordings"."path", 32631), 10.0), 4326
    //   ) AS "simplified",
    //   ST_Length(ST_Transform(
    //     ST_SimplifyPreserveTopology(ST_Transform("recordings"."path", 32631), 10.0), 4326
    //   ), 1) AS "simplifiedLength",
    //   length(CompressGeometry(ST_Transform(
    //     ST_SimplifyPreserveTopology(ST_Transform("recordings"."path", 32631), 10.0), 4326
    //   ))) AS "simplifiedBytes",
    //   CASE WHEN ST_Intersects(
    //     ST_Transform("recordings"."path", 32631),
    //     ST_SimplifyPreserveTopology(ST_Transform("recordings"."path", 32631), 10.0)
    //   ) IN (0, 1) THEN ST_HausdorffDistance(
    //     ST_Transform("recordings"."path", 32631),
    //     ST_SimplifyPreserveTopology(ST_Transform("recordings"."path", 32631), 10.0)
    //   ) END AS "deviation"
    // FROM "recordings"
    static func simplified(tolerance meters: Double) -> Select<SimplifiedRecording, Recording, ()> {
        let utm = SRID.utm(around: Center.catalunya.coordinate)
        return Recording.select {
            let projected = $0.path.transform(to: utm)
            let simplified = projected.simplify(tolerance: meters)
            return SimplifiedRecording.Columns(
                recorded: $0.path,
                recordedLength: $0.path.length(),
                recordedBytes: $0.path.byteCount(),
                compressedBytes: $0.path.compressed().byteCount(),
                simplified: simplified.transformToWGS84().asGeometry(),
                simplifiedLength: simplified.transformToWGS84().length(),
                simplifiedBytes: #sql("length(\(simplified.transformToWGS84().compressed()))"),
                deviation: projected.hausdorffDistance(to: simplified)
            )
        }
    }
}

struct SimplifyView: View {
    @State private var tolerance = 10.0
    @FetchOne private var recording: SimplifiedRecording?

    private var query: Select<SimplifiedRecording, Recording, ()> {
        Recording.simplified(tolerance: tolerance)
    }

    var body: some View {
        Form {
            Section {
                AboutView(readMe: readMe)
            }
            Section {
                Picker("Tolerance", selection: $tolerance) {
                    ForEach([1.0, 5, 10, 25], id: \.self) { tolerance in
                        Text(meters(tolerance))
                    }
                }
            }
            if let recording {
                Section("Recorded") {
                    LabeledContent("Points", value: "\(recording.recorded.coordinates.count)")
                    LabeledContent("Length", value: meters(recording.recordedLength))
                    LabeledContent("Size", value: bytes(recording.recordedBytes))
                    LabeledContent("Compressed", value: bytes(recording.compressedBytes))
                }
                if let simplified = recording.simplified {
                    Section("Simplified") {
                        LabeledContent("Points", value: "\(simplified.coordinates.joined().count)")
                        LabeledContent("Length", value: meters(recording.simplifiedLength ?? 0))
                        LabeledContent("Compressed", value: bytes(recording.simplifiedBytes ?? 0))
                        LabeledContent("Largest deviation", value: meters(recording.deviation ?? 0))
                        Map(initialPosition: .region(.walk), interactionModes: []) {
                            MapPolyline(
                                coordinates: MapCoordinates(recording.recorded.coordinates).coordinates
                            )
                            .stroke(.gray, lineWidth: 6)
                            ForEach(simplified.lines, id: \.self) { line in
                                MapPolyline(coordinates: line.coordinates)
                                    .stroke(.blue, lineWidth: 2)
                            }
                        }
                        .frame(height: .mapHeight)
                        .listRowInsets(EdgeInsets())
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Simplify")
        .task(id: query.query) { await queryChanged() }
    }

    private func meters(_ length: Double) -> String {
        "\(length.formatted(.number.precision(.fractionLength(0...1)))) m"
    }

    private func bytes(_ count: Int) -> String {
        "\(count.formatted()) bytes"
    }

    private func queryChanged() async {
        await withErrorReporting {
            _ = try await $recording.load(query, animation: .default)
        }
    }
}

extension MKCoordinateRegion {
    fileprivate static let walk = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 41.401, longitude: 2.163),
        span: MKCoordinateSpan(latitudeDelta: 0.035, longitudeDelta: 0.035)
    )
}

#Preview(
    traits: .dependencies {
        try $0.bootstrapDatabase()
    }
) {
    NavigationStack {
        SimplifyView()
    }
}
