import Dependencies
import Foundation
import MapKit
import SpatiaLiteMapKit
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to import the tracks of a GPX file, which is what a watch or a web \
    of routes gives you, into a table.

    Use the picker to choose a file, and the button to import its tracks. The map shows every line \
    that is in the file. The one that is planned for Sunday has no times, because nobody has been \
    there yet, so it is on the map but not in the list. The way up to the castle has two parts, \
    because the watch was paused. The last file is cut in the middle, so nothing is read.

    To accomplish this, `NamedGeometry.fromGPX(_:)` reads each track with its name, so each one is a \
    row, and `NamedGeometry.fromKML(_:)` does the same with a file of Google Earth. The shape says what \
    to read: a `MultiLineStringZM` is what has the elevation and the time of every point. \
    `Geometry.fromGPX(_:)` reads the whole file as one geometry inside a query, here a \
    `MultiLineString` with all the lines.
    """

@Table
struct ImportedTrack: Identifiable, Equatable {
    let id: Int
    var name = ""
    var path: Geometry<MultiLineStringZM>
}

extension ImportedTrack {
    static func createTable(_ db: Database) throws {
        try #sql(
            """
            CREATE TABLE "importedTracks" (
                "id" INTEGER PRIMARY KEY NOT NULL,
                "name" TEXT NOT NULL DEFAULT ''
            )
            """
        )
        .execute(db)
        _ = try ImportedTrack.addGeometryColumn(\.path).fetchOne(db)
    }

    // The SQL for a file with one track, where '…' are the bytes of its lines:
    //
    // INSERT INTO "importedTracks" ("id", "name", "path")
    // VALUES (NULL, 'Down from the castle', GeomFromWKB('…', 4326))
    static func importing(_ tracks: [NamedGeometry<MultiLineStringZM>]) -> InsertOf<ImportedTrack> {
        ImportedTrack.insert {
            tracks.map { ImportedTrack.Draft(name: $0.name ?? "Without a name", path: $0.geometry) }
        }
    }
}

@Selection
struct TrackSummary: Identifiable, Equatable {
    let id: ImportedTrack.ID
    let name: String
    /// The seconds since 1970, as in the file.
    let start: Double
    let end: Double
    let meters: Double
    let ascent: Double
}

extension ImportedTrack {
    // The SQL, where `ascent` adds up the UphillHeight of each part of the track:
    //
    // SELECT "importedTracks"."id" AS "id", "importedTracks"."name" AS "name",
    //   ST_MinM("importedTracks"."path") AS "start", ST_MaxM("importedTracks"."path") AS "end",
    //   ST_Length("importedTracks"."path", 1) AS "meters", ascent AS "ascent"
    // FROM "importedTracks"
    // ORDER BY "importedTracks"."id" DESC
    static var summaries: Select<TrackSummary, ImportedTrack, ()> {
        ImportedTrack
            .order { $0.id.desc() }
            .select {
                TrackSummary.Columns(
                    id: $0.id,
                    name: $0.name,
                    start: $0.path.minMeasure(),
                    end: $0.path.maxMeasure(),
                    meters: $0.path.length(),
                    ascent: $0.path.ascent()
                )
            }
    }
}

enum TrackFile: String, CaseIterable {
    case watch = "From a watch (GPX)"
    case googleEarth = "From Google Earth (KML)"
    case broken = "A file that is cut"

    /// What has the elevation and the time of every point, to import it. It is `nil` if the file is not right.
    var tracks: [NamedGeometry<MultiLineStringZM>]? {
        switch self {
        case .watch, .broken: NamedGeometry.fromGPX(text)
        case .googleEarth: NamedGeometry.fromKML(text)
        }
    }

    /// All the lines, to draw them.
    var lines: SQLQueryExpression<Geometry<MultiLineString>?> {
        switch self {
        case .watch, .broken: Geometry<MultiLineString>.fromGPX(text)
        case .googleEarth: Geometry<MultiLineString>.fromKML(text)
        }
    }

    var text: String {
        switch self {
        case .watch:
            """
            <?xml version="1.0" encoding="UTF-8"?>
            <gpx version="1.1" creator="A watch" xmlns="http://www.topografix.com/GPX/1/1">
              <wpt lat="41.3870" lon="2.1700"><name>Plaça de Catalunya</name></wpt>
              <rte>
                <name>Planned for Sunday</name>
                <rtept lat="41.4036" lon="2.1744"/>
                <rtept lat="41.4114" lon="2.1744"/>
                <rtept lat="41.4145" lon="2.1527"/>
              </rte>
              <trk>
                <name>Down to the port</name>
                <trkseg>
                  <trkpt lat="41.3870" lon="2.1700"><ele>18</ele><time>2026-10-03T07:30:00Z</time></trkpt>
                  <trkpt lat="41.3806" lon="2.1735"><ele>8</ele><time>2026-10-03T07:36:00Z</time></trkpt>
                  <trkpt lat="41.3758" lon="2.1777"><ele>3</ele><time>2026-10-03T07:41:00Z</time></trkpt>
                </trkseg>
              </trk>
              <trk>
                <name>Up to the castle</name>
                <trkseg>
                  <trkpt lat="41.3711" lon="2.1519"><ele>45</ele><time>2026-10-04T16:00:00Z</time></trkpt>
                  <trkpt lat="41.3685" lon="2.1535"><ele>80</ele><time>2026-10-04T16:08:00Z</time></trkpt>
                </trkseg>
                <trkseg>
                  <trkpt lat="41.3670" lon="2.1560"><ele>72</ele><time>2026-10-04T16:30:00Z</time></trkpt>
                  <trkpt lat="41.3641" lon="2.1580"><ele>120</ele><time>2026-10-04T16:40:00Z</time></trkpt>
                  <trkpt lat="41.3636" lon="2.1662"><ele>173</ele><time>2026-10-04T16:55:00Z</time></trkpt>
                </trkseg>
              </trk>
            </gpx>
            """
        case .googleEarth:
            """
            <kml xmlns="http://www.opengis.net/kml/2.2" xmlns:gx="http://www.google.com/kml/ext/2.2">
              <Placemark>
                <name>Down from the castle</name>
                <gx:Track>
                  <when>2026-10-04T17:30:00Z</when>
                  <when>2026-10-04T17:42:00Z</when>
                  <when>2026-10-04T17:50:00Z</when>
                  <gx:coord>2.1662 41.3636 173</gx:coord>
                  <gx:coord>2.1700 41.3690 90</gx:coord>
                  <gx:coord>2.1735 41.3737 15</gx:coord>
                </gx:Track>
              </Placemark>
            </kml>
            """
        case .broken:
            """
            <gpx version="1.1" creator="A watch" xmlns="http://www.topografix.com/GPX/1/1">
              <trk>
                <name>Down to the port</name>
                <trkseg>
                  <trkpt lat="41.3870" lon="2.1700"><ele>18</ele><time>2026-10-03T07:30:00Z</time></trkpt>
                  <trkpt lat="41.38
            """
        }
    }
}

@Selection
struct TrackFileLines: Equatable {
    var lines: Geometry<MultiLineString>?
}

extension TrackFile {
    // The SQL, or SELECT NULL if there are no lines:
    //
    // SELECT GeomFromWKB('…', 4326) AS "lines"
    var allLines: some Statement<TrackFileLines> {
        Select(TrackFileLines.Columns(lines: lines))
    }
}

struct GPXView: View {
    @Dependency(\.defaultDatabase) private var database
    @State private var file = TrackFile.watch
    @FetchOne private var contents = TrackFileLines()
    @FetchAll(ImportedTrack.summaries, animation: .default) private var imported

    var body: some View {
        Form {
            Section {
                AboutView(readMe: readMe)
            }
            Section {
                Picker("File", selection: $file) {
                    ForEach(TrackFile.allCases, id: \.self) { file in
                        Text(file.rawValue)
                    }
                }
                Map(initialPosition: .region(.barcelona), interactionModes: []) {
                    ForEach(contents.lines?.parts ?? [], id: \.self) { line in
                        MapPolyline(line)
                            .stroke(.blue, lineWidth: 4)
                    }
                }
                .frame(height: .mapHeight)
                .listRowInsets(EdgeInsets())
            }
            Section("Tracks of the file") {
                if let tracks = file.tracks, !tracks.isEmpty {
                    ForEach(tracks, id: \.self) { track in
                        LabeledContent(track.name ?? "Without a name") {
                            Text("^[\(track.geometry.coordinates.count) part](inflect: true)")
                        }
                    }
                    Button("Import") { importButtonTapped(tracks) }
                } else {
                    Text("Nothing")
                        .foregroundStyle(.secondary)
                }
            }
            if !imported.isEmpty {
                Section("Imported tracks") {
                    ForEach(imported) { track in
                        LabeledContent(track.name, value: text(track))
                    }
                    Button("Delete all", role: .destructive) { deleteAllButtonTapped() }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Import GPX")
        .task(id: file) { await fileChanged() }
    }

    private func text(_ track: TrackSummary) -> String {
        let day = Date(timeIntervalSince1970: track.start).formatted(date: .abbreviated, time: .omitted)
        let minutes = Duration.seconds(track.end - track.start).formatted(.units(allowed: [.minutes]))
        return "\(day), \(minutes), \(Int(track.meters.rounded())) m, \(Int(track.ascent.rounded())) m up"
    }

    private func importButtonTapped(_ tracks: [NamedGeometry<MultiLineStringZM>]) {
        withErrorReporting {
            try database.write { db in
                try ImportedTrack.importing(tracks).execute(db)
            }
        }
    }

    private func deleteAllButtonTapped() {
        withErrorReporting {
            try database.write { db in
                try ImportedTrack.delete().execute(db)
            }
        }
    }

    private func fileChanged() async {
        await withErrorReporting {
            _ = try await $contents.load(file.allLines, animation: .default)
        }
    }
}

#Preview(
    traits: .dependencies {
        try $0.bootstrapDatabase()
    }
) {
    NavigationStack {
        GPXView()
    }
}
