import Dependencies
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to read files of Google Earth and of public services, and how \
    to write the places of the app for them.

    Use the picker to choose a file. The first list shows the geometries that are in it, wherever \
    they are, and the next ones the same geometries in KML and in GML. The last file is cut in the \
    middle, so nothing is read. At the end are the places of the app, as a file that Google Earth \
    opens.

    To accomplish this, `fromKML(_:)` and `fromGML(_:)` read a file into a `GeometryCollection`, \
    which can mix points, lines and areas. It is `nil` if the text is not right. `kml()` and \
    `gml()` write a geometry, and `kmlPlacemark(name:description:)` also gives it a name.
    """

enum XMLSample: String, CaseIterable {
    case track = "A track in KML"
    case folder = "A folder in KML"
    case service = "A public service in GML"
    case broken = "A file that is cut"

    var text: String {
        switch self {
        case .track:
            """
            <kml xmlns="http://www.opengis.net/kml/2.2"><Placemark><name>La Rambla</name>\
            <LineString><tessellate>1</tessellate>\
            <coordinates>2.17,41.387 2.1735,41.3806 2.1777,41.3758</coordinates>\
            </LineString></Placemark></kml>
            """
        case .folder:
            """
            <kml xmlns="http://www.opengis.net/kml/2.2"><Document><Folder>\
            <Placemark><Point><coordinates>2.17,41.387</coordinates></Point></Placemark>\
            <Placemark><Polygon><outerBoundaryIs><LinearRing><coordinates>\
            2.16,41.38 2.17,41.38 2.17,41.39 2.16,41.38\
            </coordinates></LinearRing></outerBoundaryIs></Polygon></Placemark>\
            </Folder></Document></kml>
            """
        case .service:
            """
            <gml:Point xmlns:gml="http://www.opengis.net/gml/3.2" \
            srsName="urn:ogc:def:crs:EPSG::4326"><gml:pos>41.387 2.17</gml:pos></gml:Point>
            """
        case .broken:
            """
            <kml xmlns="http://www.opengis.net/kml/2.2"><Placemark><Point><coordinates>2.17,41
            """
        }
    }

    var geometry: SQLQueryExpression<Geometry<GeometryCollection>?> {
        switch self {
        case .track, .folder, .broken: Geometry<GeometryCollection>.fromKML(text)
        case .service: Geometry<GeometryCollection>.fromGML(text)
        }
    }
}

@Selection
struct ParsedXML: Equatable {
    var geometry: Geometry<GeometryCollection>?
    var kml: String?
    var gml: String?
}

extension ParsedXML {
    static func reading(_ geometry: SQLQueryExpression<Geometry<GeometryCollection>?>) -> some Statement<ParsedXML> {
        Select(ParsedXML.Columns(geometry: geometry, kml: geometry.kml(), gml: geometry.gml()))
    }
}

extension Place {
    // The SQL:
    //
    // SELECT AsKml("places"."name", '', "places"."location", 6)
    // FROM "places"
    // ORDER BY "places"."id"
    static var placemarks: Select<String, Place, ()> {
        Place.order(by: \.id).select { $0.location.kmlPlacemark(name: $0.name) }
    }

    static func kmlFile(_ placemarks: [String]) -> String {
        """
        <kml xmlns="http://www.opengis.net/kml/2.2"><Document>\(placemarks.joined())</Document></kml>
        """
    }
}

struct KMLView: View {
    @State private var sample = XMLSample.folder
    @FetchOne private var parsed = ParsedXML()
    @FetchAll(Place.placemarks) private var placemarks

    var body: some View {
        Form {
            Section {
                AboutView(readMe: readMe)
            }
            Section {
                Picker("File", selection: $sample) {
                    ForEach(XMLSample.allCases, id: \.self) { sample in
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
                    Text("Nothing")
                        .foregroundStyle(.secondary)
                }
            }
            if let kml = parsed.kml, let gml = parsed.gml {
                Section("KML") {
                    code(kml)
                }
                Section("GML") {
                    code(gml)
                }
            }
            Section("The places of the app") {
                code(Place.kmlFile(placemarks))
            }
        }
        .formStyle(.grouped)
        .navigationTitle("KML and GML")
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
            _ = try await $parsed.load(ParsedXML.reading(sample.geometry), animation: .default)
        }
    }
}

#Preview(
    traits: .dependencies {
        try $0.bootstrapDatabase()
    }
) {
    NavigationStack {
        KMLView()
    }
}
