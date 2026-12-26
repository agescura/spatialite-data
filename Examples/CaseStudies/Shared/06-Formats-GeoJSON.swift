import Dependencies
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to read GeoJSON, whatever geometries it has, and how to \
    write it again.

    Use the picker to choose a text. The first list shows the geometries that were read, and the \
    second one the same geometries in three formats. The elevation of a route is not lost. The \
    last text is a feature: its geometry is read, and its `properties` are not.

    To accomplish this, `fromGeoJSON(_:)` reads the text into a `GeometryCollection`, which can \
    mix points, lines and areas. It also reads a `Feature` and a whole `FeatureCollection`, and it \
    is `nil` if the text is another thing. `geoJSON()` and `wkt()` write the formats in the \
    database, and `geoJSONString()` and `wkb` do it in Swift, without a query.
    """

enum GeoJSONSample: String, CaseIterable {
    case place = "A place"
    case mixed = "A bit of everything"
    case climb = "A route with elevation"
    case feature = "A feature"

    var text: String {
        switch self {
        case .place:
            #"{"type":"Point","coordinates":[2.17,41.387]}"#
        case .mixed:
            """
            {"type":"GeometryCollection","geometries":[\
            {"type":"Point","coordinates":[2.17,41.387]},\
            {"type":"LineString","coordinates":[[2.17,41.387],[2.1735,41.3806],[2.1777,41.3758]]},\
            {"type":"Polygon","coordinates":[[[2.16,41.38],[2.17,41.38],[2.17,41.39],[2.16,41.38]]]}]}
            """
        case .climb:
            #"{"type":"LineString","coordinates":[[2.1527,41.4145,120.5],[2.1534,41.418,182]]}"#
        case .feature:
            """
            {"type":"Feature","properties":{"name":"Plaça de Catalunya"},\
            "geometry":{"type":"Point","coordinates":[2.17,41.387]}}
            """
        }
    }
}

@Selection
struct ParsedGeoJSON: Equatable {
    var geometry: Geometry<GeometryCollection>?
    var geoJSON: String?
    var wkt: String?
}

extension ParsedGeoJSON {
    // The SQL, where '…' is the text:
    //
    // SELECT
    //   CastToGeometryCollection(SetSRID(GeomFromGeoJSON('…'), 4326)) AS "geometry",
    //   AsGeoJSON(CastToGeometryCollection(SetSRID(GeomFromGeoJSON('…'), 4326)), 6) AS "geoJSON",
    //   AsText(CastToGeometryCollection(SetSRID(GeomFromGeoJSON('…'), 4326))) AS "wkt"
    static func reading(_ text: String) -> some Statement<ParsedGeoJSON> {
        let geometry = Geometry<GeometryCollection>.fromGeoJSON(text)
        return Select(
            ParsedGeoJSON.Columns(
                geometry: geometry,
                geoJSON: geometry.geoJSON(),
                wkt: geometry.wkt()
            )
        )
    }
}

struct GeoJSONView: View {
    @State private var sample = GeoJSONSample.mixed
    @FetchOne private var parsed = ParsedGeoJSON()

    var body: some View {
        Form {
            Section {
                AboutView(readMe: readMe)
            }
            Section {
                Picker("Text", selection: $sample) {
                    ForEach(GeoJSONSample.allCases, id: \.self) { sample in
                        Text(sample.rawValue)
                    }
                }
                code(sample.text)
            }
            Section("Read") {
                if let geometry = parsed.geometry {
                    ForEach(Array(geometry.coordinates.enumerated()), id: \.offset) { _, member in
                        LabeledContent(member.name) {
                            Text("^[\(member.pointCount) point](inflect: true)")
                        }
                    }
                } else {
                    Text("Not a geometry")
                        .foregroundStyle(.secondary)
                }
            }
            if let geometry = parsed.geometry, let geoJSON = parsed.geoJSON, let wkt = parsed.wkt {
                Section("GeoJSON") {
                    code(geoJSON)
                }
                Section("WKT") {
                    code(wkt)
                }
                Section("WKB") {
                    LabeledContent("Size", value: "\(geometry.wkb.count) bytes")
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("GeoJSON")
        .task(id: sample) { await sampleChanged() }
    }

    private func code(_ text: String) -> some View {
        Text(text)
            .font(.caption.monospaced())
            #if os(tvOS)
                .focusable()
            #endif
    }

    private func sampleChanged() async {
        await withErrorReporting {
            _ = try await $parsed.load(ParsedGeoJSON.reading(sample.text), animation: .default)
        }
    }
}

extension GeometryMember {
    var name: String {
        switch self {
        case .point: "Point"
        case .pointZ: "Point with elevation"
        case .lineString: "Line"
        case .lineStringZ: "Line with elevation"
        case .polygon: "Area"
        case .polygonZ: "Area with elevation"
        }
    }

    var pointCount: Int {
        switch self {
        case .point, .pointZ: 1
        case .lineString(let line): line.count
        case .lineStringZ(let line): line.count
        case .polygon(let rings): rings.joined().count
        case .polygonZ(let rings): rings.joined().count
        }
    }
}

#Preview(
    traits: .dependencies {
        try $0.bootstrapDatabase()
    }
) {
    NavigationStack {
        GeoJSONView()
    }
}
