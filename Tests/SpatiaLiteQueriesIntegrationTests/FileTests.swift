import Foundation
import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData
import Testing

private let gpx = """
    <?xml version="1.0" encoding="UTF-8"?>
    <gpx version="1.1" creator="A watch" xmlns="http://www.topografix.com/GPX/1/1" \
    xmlns:gpxtpx="http://www.garmin.com/xmlschemas/TrackPointExtension/v1">
      <metadata><name>The file</name><desc>All of it</desc><time>2026-12-26T08:00:00Z</time></metadata>
      <wpt lat="41.4137" lon="2.153"><ele>152.5</ele><time>2026-12-26T09:00:00Z</time><name> Font </name>\
    <link href="https://example.com"><text>Link</text></link></wpt>
      <rte><name>Plan</name><desc><![CDATA[<b>Easy</b> & short]]></desc>
        <rtept lat="41.38" lon="2.16"><name>Start</name></rtept><rtept lat="41.39" lon="2.17"/>
      </rte>
      <trk><name>Walk</name><extensions><name>Garmin</name></extensions>
        <trkseg>
          <trkpt lat="41.387" lon="2.17"><ele>12</ele><time>2026-12-26T10:00:00Z</time>\
    <extensions><gpxtpx:TrackPointExtension><gpxtpx:ele>99</gpxtpx:ele><gpxtpx:time>x</gpxtpx:time></gpxtpx:TrackPointExtension></extensions></trkpt>
          <trkpt lat="41.39" lon="2.18"><ele>14.5</ele><time>2026-12-26T11:01:00.5+01:00</time></trkpt>
        </trkseg>
        <trkseg><trkpt lat="41.39" lon="2.18"><ele>14</ele><time>2026-12-26T10:02:00Z</time></trkpt></trkseg>
        <trkseg/>
        <trkseg>
          <trkpt lat="41.391" lon="2.18"><time>2026-12-26T10:10:00Z</time></trkpt>
          <trkpt lat="41.392" lon="2.181"><ele>16</ele><time>2026-12-26T10:11:00</time></trkpt>
        </trkseg>
      </trk>
      <trk><trkseg><trkpt lat="1" lon="2"/><trkpt lat="1" lon="3"/></trkseg></trk>
    </gpx>
    """

private let kml = """
    <kml xmlns="http://www.opengis.net/kml/2.2" xmlns:gx="http://www.google.com/kml/ext/2.2"><Document><name>File</name>
      <Placemark><name>Font</name><description><![CDATA[<i>Cold</i> water]]></description>
        <TimeStamp><when>2026-12-26T07:00:00Z</when></TimeStamp><Point><coordinates>2.153,41.4137</coordinates></Point></Placemark>
      <Folder><name>Folder</name><Placemark><gx:MultiTrack>
        <gx:Track><when>2026-12-26T10:00:00Z</when><when>2026-12-26T10:01:00Z</when>
          <gx:coord>2.17 41.387 12</gx:coord><gx:coord>2.18 41.39 14.5</gx:coord></gx:Track>
        <gx:Track><when>2026-12-26T10:05:00Z</when><gx:coord>2.18 41.39 14</gx:coord></gx:Track>
        <gx:Track><when>2026-12-26T10:10:00Z</when>
          <gx:coord>2.18 41.391 15</gx:coord><gx:coord>2.181 41.392 16</gx:coord></gx:Track>
      </gx:MultiTrack><name>Walk</name></Placemark></Folder>
      <Placemark><name>Nowhere</name></Placemark>
    </Document></kml>
    """

struct FileTests {
    let database: any DatabaseWriter

    init() throws {
        var configuration = Configuration()
        configuration.installSpatiaLite()
        database = try DatabaseQueue(configuration: configuration)
    }

    // 2026-12-26 at 10:00 in Greenwich.
    private let ten = "CAST(strftime('%s', '2026-12-26 10:00:00') AS INTEGER)"

    private func plain(_ shape: String, _ text: String) -> String {
        "AsText(GeomFromText(replace(replace(replace(replace(\(shape), 't0', \(ten)), 't1', \(ten) + 60), 't2', \(ten) + 600), 't3', \(ten) + 660), 4326)) AS \(text)"
    }

    @Test func readsAGPXFile() throws {
        let flat = gpx.replacing("<ele>152.5</ele>", with: "").replacing("<ele>12</ele>", with: "")
        let withoutFractions = gpx.replacing("11:01:00.5+01", with: "11:01:00+01")
        try expectSameRows(
            Select(
                Geometry<GeometryCollection>.fromGPX(flat).wkt(),
                Geometry<MultiLineString>.fromGPX(gpx).wkt(),
                Geometry<MultiLineStringM>.fromGPX(withoutFractions).wkt(),
                Geometry<MultiLineStringZM>.fromGPX(withoutFractions).wkt()
            ),
            """
            SELECT
                \(plain("'GEOMETRYCOLLECTION(POINT(2.153 41.4137), LINESTRING(2.16 41.38, 2.17 41.39), LINESTRING(2.17 41.387, 2.18 41.39), LINESTRING(2.18 41.391, 2.181 41.392), LINESTRING(2 1, 3 1))'", "everything")),
                \(plain("'MULTILINESTRING((2.16 41.38, 2.17 41.39), (2.17 41.387, 2.18 41.39), (2.18 41.391, 2.181 41.392), (2 1, 3 1))'", "lines")),
                \(plain("'MULTILINESTRING M((2.17 41.387 t0, 2.18 41.39 t1), (2.18 41.391 t2, 2.181 41.392 t3))'", "times")),
                \(plain("'MULTILINESTRING ZM((2.17 41.387 12 t0, 2.18 41.39 14.5 t1))'", "both"))
            """,
            in: database
        )
    }

    @Test func readsTheTracksOfAKMLFile() throws {
        try expectSameRows(
            Select(
                Geometry<MultiLineString>.fromKML(kml).wkt(),
                Geometry<MultiLineStringM>.fromKML(kml).wkt(),
                Geometry<MultiLineStringZM>.fromKML(kml).wkt()
            ),
            """
            SELECT
                \(plain("'MULTILINESTRING((2.17 41.387, 2.18 41.39), (2.18 41.391, 2.181 41.392))'", "lines")),
                \(plain("'MULTILINESTRING M((2.17 41.387 t0, 2.18 41.39 t1))'", "times")),
                \(plain("'MULTILINESTRING ZM((2.17 41.387 12 t0, 2.18 41.39 14.5 t1))'", "both"))
            """,
            in: database
        )
    }

    @Test func readsTheNamesOfAGPXFile() throws {
        let all = try #require(NamedGeometry<GeometryCollection>.fromGPX(gpx))
        #expect(all.map(\.name) == ["Font", "Plan", "Walk", nil])
        #expect(all.map(\.description) == [nil, "<b>Easy</b> & short", nil, nil])
        #expect(all.map(\.geometry.coordinates.count) == [1, 1, 2, 1])
        let font = Coordinate(latitude: 41.4137, longitude: 2.153)
        #expect(all[0].geometry.coordinates == [.pointZ(ElevatedCoordinate(font, elevation: 152.5))])

        #expect(NamedGeometry<MultiLineString>.fromGPX(gpx)?.map(\.name) == ["Plan", "Walk", nil])
        let timed = try #require(NamedGeometry<MultiLineStringZM>.fromGPX(gpx))
        #expect(timed.map(\.name) == ["Walk"])
        // The half second and the hour of the other zone.
        let ten = try #require(ISO8601DateFormatter().date(from: "2026-12-26T10:00:00Z")).timeIntervalSince1970
        #expect(timed[0].geometry.coordinates.map { $0.map(\.measure) } == [[ten, ten + 60.5]])
    }

    @Test func readsTheNamesOfAKMLFile() throws {
        let all = try #require(NamedGeometry<GeometryCollection>.fromKML(kml))
        #expect(all.map(\.name) == ["Font", "Walk"])
        #expect(all.map(\.description) == ["<i>Cold</i> water", nil])
        #expect(all.map(\.geometry.coordinates.count) == [1, 2])
        #expect(NamedGeometry<MultiLineStringM>.fromKML(kml)?.map(\.name) == ["Walk"])
    }

    @Test(arguments: [
        "", "hello", "<gpx>", #"<gpx><wpt lat="a" lon="2"/></gpx>"#, #"<gpx><wpt lat="41"/></gpx>"#,
        #"<gpx><wpt lat="41" lon="2"><ele>high</ele></wpt></gpx>"#,
        // What is not in its place must not stop the app.
        #"<gpx><wpt lat="41" lon="2"><trkseg/><ele>5</ele></wpt></gpx>"#, #"<gpx><wpt lat="41" lon="2"><trkseg/></wpt></gpx>"#,
        #"<gpx><trk><trkseg><trkpt lat="41" lon="2"><trkseg/><time>x</time></trkpt></trkseg></trk></gpx>"#,
    ])
    func aGPXFileThatIsNotRightHasNothing(text: String) throws {
        #expect(NamedGeometry<GeometryCollection>.fromGPX(text) == nil)
        let geometry = try database.read { try Select(Geometry<GeometryCollection>.fromGPX(text)).fetchOne($0) }
        #expect(geometry == .some(nil))
    }

    @Test func anEmptyElevationIsNoElevation() {
        let text = #"<gpx><wpt lat="41" lon="2"><ele/><time/><name>A</name></wpt></gpx>"#
        let place = NamedGeometry<GeometryCollection>(
            name: "A", geometry: Geometry([.point(Coordinate(latitude: 41, longitude: 2))])
        )
        #expect(NamedGeometry<GeometryCollection>.fromGPX(text) == [place])
    }

    // KML leaves an empty element where a position is missing.
    @Test func aTrackCanHaveATimeWithoutAPosition() throws {
        let missing = kml.replacing(
            "<gx:Track><when>2026-12-26T10:00:00Z</when>",
            with: "<gx:Track><when>2026-12-26T09:59:00Z</when><when>2026-12-26T10:00:00Z</when><gx:coord/>"
        )
        #expect(missing != kml)
        #expect(NamedGeometry<MultiLineStringZM>.fromKML(missing) == NamedGeometry<MultiLineStringZM>.fromKML(kml))
        #expect(NamedGeometry<MultiLineStringZM>.fromKML(kml)?.count == 1)
    }

    @Test func aGPXFileWithoutGeometriesIsEmpty() throws {
        let text = "<gpx><metadata><name>Empty</name></metadata><trk><name>Nothing</name><trkseg/></trk></gpx>"
        #expect(NamedGeometry<GeometryCollection>.fromGPX(text) == [])
        let geometry = try database.read { try Select(Geometry<GeometryCollection>.fromGPX(text)).fetchOne($0) }
        #expect(geometry == .some(nil))
    }

    // A service can give any name to the elements around the geometry.
    @Test func aGMLTrackCanHaveALine() throws {
        let gml = """
            <app:Track xmlns:app="a" xmlns:gml="http://www.opengis.net/gml/3.2"><app:name>x</app:name>\
            <gml:LineString><gml:posList>2.17 41.387 2.18 41.39</gml:posList></gml:LineString></app:Track>
            """
        let geometry: Geometry<GeometryCollection>? = try database.read {
            try Select<Geometry<GeometryCollection>?, _, _>(Geometry.fromGML(gml)).fetchOne($0) ?? nil
        }
        #expect(geometry?.coordinates.count == 1)
    }

    @Test func theTimesAreTheOnesOfFoundation() {
        let formatter = ISO8601DateFormatter()
        for index in 0..<2_000 {
            // Some 11 days and a bit, from 1968 to 2028, with the leap years.
            let date = Date(timeIntervalSince1970: Double(index * 950_400 + index * 7_919 - 63_000_000))
            let text = formatter.string(from: date)
            #expect(seconds(of: text) == date.timeIntervalSince1970, "\(text)")
        }
        for text in ["2024-02-29T23:59:59-03:30", "2000-03-01T00:00:00+0530", "1900-03-01T00:00:00Z", "2100-02-28T12:00:00+01:00"] {
            #expect(seconds(of: text) == formatter.date(from: text)?.timeIntervalSince1970, "\(text)")
        }
        #expect(seconds(of: "2026-12-26T10:00:00.25") == seconds(of: "2026-12-26T10:00:00Z")! + 0.25)
        for text in ["2026-12-26", "2026-13-26T10:00:00Z", "2026-12-26T24:00:00Z", "2026-12-26T10:00", "T", "2026-12-26T10:00:00+1"] {
            #expect(seconds(of: text) == nil, "\(text)")
        }
    }

    @Test func writesAGPXFile() throws {
        let all = try #require(NamedGeometry<GeometryCollection>.fromGPX(gpx))
        let text = NamedGeometry.gpx(all, creator: "Me & \"you\"")
        #expect(
            text == """
                <?xml version="1.0" encoding="UTF-8"?>
                <gpx version="1.1" creator="Me &amp; &quot;you&quot;" xmlns="http://www.topografix.com/GPX/1/1">
                <wpt lat="41.4137" lon="2.153"><ele>152.5</ele><name>Font</name></wpt>
                <trk><name>Plan</name><desc>&lt;b&gt;Easy&lt;/b&gt; &amp; short</desc><trkseg>
                <trkpt lat="41.38" lon="2.16"></trkpt>
                <trkpt lat="41.39" lon="2.17"></trkpt>
                </trkseg></trk>
                <trk><name>Walk</name><trkseg>
                <trkpt lat="41.387" lon="2.17"><ele>12</ele></trkpt>
                <trkpt lat="41.39" lon="2.18"><ele>14.5</ele></trkpt>
                </trkseg><trkseg>
                <trkpt lat="41.391" lon="2.18"></trkpt>
                <trkpt lat="41.392" lon="2.181"></trkpt>
                </trkseg></trk>
                <trk><trkseg>
                <trkpt lat="1" lon="2"></trkpt>
                <trkpt lat="1" lon="3"></trkpt>
                </trkseg></trk>
                </gpx>

                """
        )
        #expect(NamedGeometry.fromGPX(text) == all)
    }

    @Test func aGPXFileKeepsTheTimeAndTheElevation() throws {
        let hikes = try #require(NamedGeometry<MultiLineStringZM>.fromGPX(gpx))
        let text = NamedGeometry.gpx(hikes)
        #expect(text.contains("<trkpt lat=\"41.387\" lon=\"2.17\"><ele>12</ele><time>2026-12-26T10:00:00Z</time></trkpt>"))
        #expect(text.contains("<time>2026-12-26T10:01:00.5Z</time>"))
        #expect(NamedGeometry.fromGPX(text) == hikes)

        let timed = try #require(NamedGeometry<MultiLineStringM>.fromGPX(gpx))
        #expect(NamedGeometry.fromGPX(NamedGeometry.gpx(timed)) == timed)
        let lines = try #require(NamedGeometry<MultiLineString>.fromGPX(gpx))
        #expect(NamedGeometry.fromGPX(NamedGeometry.gpx(lines)) == lines)
    }

    @Test func aGPXFileCanHaveADescriptionWithoutAName() throws {
        let place = NamedGeometry<GeometryCollection>(
            description: "Cold water", geometry: Geometry([.point(Coordinate(latitude: 1, longitude: 2))])
        )
        #expect(NamedGeometry.fromGPX(NamedGeometry.gpx([place])) == [place])
    }

    // The places go before the tracks, and there is no area in GPX.
    @Test func aGPXFileHasItsPlacesFirst() throws {
        let (a, b, c) = (
            Coordinate(latitude: 1, longitude: 2), Coordinate(latitude: 1.1234567, longitude: 2), Coordinate(latitude: 1, longitude: 3)
        )
        let walk = NamedGeometry<GeometryCollection>(
            name: "Line\nand\u{1} emoji 🥾", geometry: Geometry([.lineString([a, b]), .polygon([[a, b, c]]), .point(b), .point(c)])
        )
        let area = NamedGeometry<GeometryCollection>(name: "Area", geometry: Geometry([.polygon([[a, b, c]])]))
        let text = NamedGeometry.gpx([area, walk], precision: 5)

        let read = try #require(NamedGeometry<GeometryCollection>.fromGPX(text))
        let rounded = Coordinate(latitude: 1.12346, longitude: 2)
        #expect(read.map(\.geometry.coordinates) == [[.point(rounded)], [.point(c)], [.lineString([a, rounded])]])
        #expect(read.map(\.name) == Array(repeating: "Line\nand emoji 🥾", count: 3))
        #expect(NamedGeometry<GeometryCollection>.fromGPX(NamedGeometry<GeometryCollection>.gpx([])) == [])
    }

    @Test func theTimesOfAGPXFileAreTheOnesOfFoundation() throws {
        let formatter = ISO8601DateFormatter()
        func written(_ seconds: Double) -> String? {
            let position = MeasuredCoordinate(Coordinate(latitude: 41, longitude: 2), measure: seconds)
            let text = NamedGeometry<MultiLineStringM>.gpx([NamedGeometry(geometry: Geometry([[position, position]]))])
            return text.split(separator: "<time>").dropFirst().first?.split(separator: "</time>").first.map(String.init)
        }
        for index in 0..<2_000 {
            // Some 220 days and a bit, from 1583 to 2788, with the leap years and the years without a leap day.
            let seconds = Double(index * 19_008_000 + index * 7_919 - 12_212_553_600)
            #expect(written(seconds) == formatter.string(from: Date(timeIntervalSince1970: seconds)))
        }
        for (seconds, text) in [
            (0.25, "1970-01-01T00:00:00.25Z"), (-0.001, "1969-12-31T23:59:59.999Z"), (0.0004, "1970-01-01T00:00:00Z"),
            (951_782_400, "2000-02-29T00:00:00Z"), (-62_167_219_200, "0000-01-01T00:00:00Z"),
        ] {
            #expect(written(seconds) == text)
        }
        // The measure is another thing, and not a time.
        for seconds in [1e300, -1e300, .infinity, .nan, 253_402_300_799] { #expect(written(seconds) == nil) }
    }

    private func seconds(of time: String) -> Double? {
        let point = "lat=\"41\" lon=\"2\"><time>\(time)</time></trkpt>"
        let text = "<gpx><trk><trkseg><trkpt \(point)<trkpt \(point)</trkseg></trk></gpx>"
        return NamedGeometry<MultiLineStringM>.fromGPX(text)?.first?.geometry.coordinates[0][0].measure
    }
}
