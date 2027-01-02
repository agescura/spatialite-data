import CoreTransferable
import Dependencies
import MapKit
import SpatiaLiteMapKit
import SpatiaLiteQueries
import SQLiteData
import SwiftUI
import UniformTypeIdentifiers

private let readMe = """
    This case study demonstrates how to share a hike with other people and with other apps, \
    without saying where you live.

    Use the pickers to choose a hike and how much of it to hide. The map shows in gray what nobody \
    else will see. The file has the elevation and the time of each point, for a watch or a web of \
    routes. The short text only has the way: it is what the services of routes use, and it fits in \
    a link.

    To accomplish this, `portion(from:to:)` cuts the same meters from the start and from the end, \
    and calculates the elevation and the time of the new ends. The cut is made in the database, so \
    what is hidden is never in the file. `NamedGeometry.gpx(_:)` writes the file, and \
    `encodedPolyline()` the short text.
    """

@Selection
struct SharedHike: Equatable {
    let name: String
    /// It is `nil` if the hike is shorter than what has to be hidden.
    let path: Geometry<LineStringZM>?
    let meters: Double?
}

extension SharedHike {
    var gpx: String? {
        path.map { NamedGeometry<MultiLineStringZM>.gpx([NamedGeometry(name: name, geometry: Geometry([$0.coordinates]))]) }
    }

    var encodedPolyline: String? {
        path.map { Geometry<LineString>($0.coordinates.map(\.coordinate)).encodedPolyline() }
    }
}

extension TimedHike {
    // The SQL to hide 200 meters, where `line` is ST_Transform("timedHikes"."path", 32631), and `part` is
    // Line_Substring(line, 200.0 / ST_Length(line), 1 - 200.0 / ST_Length(line)), if it could be projected:
    //
    // SELECT "timedHikes"."name" AS "name",
    //   CASE WHEN ST_Length(line) > 2 * 200.0 THEN ST_Transform(part, 4326) END AS "path",
    //   CASE WHEN ST_Length(line) > 2 * 200.0 THEN ST_Length(part) END AS "meters"
    // FROM "timedHikes"
    // WHERE (("timedHikes"."id") = (1))
    static func shared(id: TimedHike.ID, hiding meters: Double) -> Select<SharedHike, TimedHike, ()> {
        let zone = SRID.utm(around: Center.catalunya.coordinate)
        return TimedHike
            .where { $0.id.eq(id) }
            .select {
                let line = $0.path.transform(to: zone)
                let part = line.portion(
                    from: #sql("\(meters) / \(line.length())", as: Double?.self),
                    to: #sql("1 - \(meters) / \(line.length())", as: Double?.self)
                )
                return SharedHike.Columns(
                    name: $0.name,
                    path: #sql("CASE WHEN \(line.length()) > 2 * \(meters) THEN \(part.transformToWGS84()) END"),
                    meters: #sql("CASE WHEN \(line.length()) > 2 * \(meters) THEN \(part.length()) END")
                )
            }
    }
}

struct HikeToShare: FetchKeyRequest {
    var id: TimedHike.ID = 1
    var hiddenMeters = 200.0

    struct Value: Equatable, Sendable {
        var hike: TimedHike?
        var shared: SharedHike?
    }

    func fetch(_ db: Database) throws -> Value {
        try Value(
            hike: TimedHike.find(id).fetchOne(db),
            shared: TimedHike.shared(id: id, hiding: hiddenMeters).fetchOne(db)
        )
    }
}

struct SharingView: View {
    @State private var request = HikeToShare()
    @FetchAll(TimedHike.order(by: \.id)) private var hikes
    @Fetch(HikeToShare()) private var value = HikeToShare.Value()

    var body: some View {
        Form {
            Section {
                AboutView(readMe: readMe)
            }
            Section {
                Picker("Hike", selection: $request.id) {
                    ForEach(hikes) { hike in
                        Text(hike.name)
                    }
                }
                Picker("Hide from each end", selection: $request.hiddenMeters) {
                    ForEach([0.0, 200, 500, 1_000], id: \.self) { meters in
                        Text(meters, format: .meters)
                    }
                }
                Map(initialPosition: .region(.montjuic), interactionModes: []) {
                    MapGeometry(value.hike?.path)
                        .stroke(.gray, lineWidth: 3)
                    MapGeometry(value.shared?.path)
                        .stroke(.blue, lineWidth: 5)
                }
                .mapRow()
            }
            if let shared = value.shared, let gpx = shared.gpx, let encodedPolyline = shared.encodedPolyline {
                Section {
                    LabeledContent("What others see", value: shared.meters ?? 0, format: .meters)
                    // An Apple TV has nobody to share with.
                    #if !os(tvOS)
                        ShareLink("Share the file", item: GPXFile(text: gpx), preview: SharePreview(shared.name))
                        ShareLink("Share the short text", item: encodedPolyline)
                    #endif
                }
                Section("The short text") {
                    CodeText(encodedPolyline)
                }
                Section("The file") {
                    CodeText(gpx)
                }
            } else {
                Section {
                    Text("There is nothing left to share")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Share a hike")
        .task(id: request) { await requestChanged() }
    }

    private func requestChanged() async {
        await withErrorReporting {
            _ = try await $value.load(request, animation: .default)
        }
    }
}

nonisolated struct GPXFile: Transferable {
    let text: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: UTType(filenameExtension: "gpx", conformingTo: .xml) ?? .xml) { file in
            Data(file.text.utf8)
        }
        .suggestedFileName("Hike.gpx")
    }
}

#Preview(
    traits: .dependencies {
        try $0.bootstrapDatabase()
    }
) {
    NavigationStack {
        SharingView()
    }
}
