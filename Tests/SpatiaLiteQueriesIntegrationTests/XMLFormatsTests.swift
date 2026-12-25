import Foundation
import GRDB
import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData
import Testing

private enum UTM31N: StoredReference, MetricReference {
    static let srid: SRID = 25831
}

// Its first axis goes to the north.
private enum LAEAEurope: StoredReference, MetricReference {
    static let srid: SRID = 3035
}

@Suite struct XMLFormatsTests {
    private let database: any DatabaseWriter
    private let here = Coordinate(latitude: 41.387, longitude: 2.17)
    private let there = Coordinate(latitude: 41.39, longitude: 2.18)

    init() throws {
        var configuration = Configuration()
        configuration.installSpatiaLite()
        database = try DatabaseQueue(configuration: configuration)
        try database.write { try $0.initializeSpatialMetadata(.wgs84, and: [25831, 3035]) }
    }

    @Test func writesTheSameAsThePlainSQL() throws {
        let line = "GeomFromText('LINESTRING Z(2.17 41.387 12, 2.18 41.39 14)', 4326)"
        let path = Geometry<LineStringZ>([ElevatedCoordinate(here, elevation: 12), ElevatedCoordinate(there, elevation: 14)])
        let track = Geometry<LineStringM>([MeasuredCoordinate(here, measure: 1), MeasuredCoordinate(there, measure: 2)])
        #expect(try text(path.kml()) == plain("AsKml(\(line), 6)"))
        #expect(try text(path.kml()) == "<LineString><coordinates>2.17,41.387,12 2.18,41.39,14</coordinates></LineString>")
        #expect(try text(track.kml(precision: 1)) == "<LineString><coordinates>2.2,41.4 2.2,41.4</coordinates></LineString>")
        #expect(try text(path.kmlPlacemark(name: "A & B")) == plain("AsKml('A & B', '', \(line), 6)"))
        #expect(
            try text(Geometry<Point>(here).kmlPlacemark(name: "A & B", description: "<b>")) == """
                <Placemark><name>A &amp; B</name><description>&lt;b&gt;</description>\
                <Point><coordinates>2.17,41.387</coordinates></Point></Placemark>
                """
        )
        #expect(
            try text(Geometry<Point>(here).gml()) == """
                <gml:Point srsName="urn:ogc:def:crs:EPSG::4326"><gml:pos srsDimension="2">41.387 2.17</gml:pos></gml:Point>
                """
        )
        #expect(try text(path.gml()) == plain("AsGml(3, \(line), 6)").replacingOccurrences(of: "EPSG:", with: "EPSG::"))
        let missing = SQLQueryExpression<Geometry<Point>?>("NULL")
        #expect(try text(missing.kml()) == nil)
        #expect(try text(missing.kmlPlacemark(name: "A")) == nil)
        #expect(try text(missing.gml()) == nil)
    }

    @Test func readsWhatItWrites() throws {
        let hole = [here, there, Coordinate(latitude: 41.395, longitude: 2.17), here]
        let members: [GeometryMember] = [
            .point(here), .lineString([here, there]),
            .polygon([[(41, 2), (41, 3), (42, 3), (42, 2), (41, 2)].map { Coordinate(latitude: $0, longitude: $1) }, hole]),
        ]
        let high = [here, there].map { ElevatedCoordinate($0, elevation: 12.5) }
        for geometry in [Geometry<GeometryCollection>(members), Geometry([.pointZ(high[0]), .lineStringZ(high)])] {
            let kml = try #require(try text(geometry.kml()))
            let gml = try #require(try text(geometry.gml()))
            #expect(try read(Geometry<GeometryCollection>.fromKML(kml)) == geometry)
            #expect(try read(Geometry<GeometryCollection>.fromGML(gml)) == geometry)
        }
    }

    // The ones that SpatiaLite can read.
    @Test(arguments: [
        "<Point><coordinates>2.17,41.387</coordinates></Point>",
        "<Point><coordinates>2.17,41.387,120</coordinates></Point>",
        "<LineString id=\"a\"><coordinates>2,41,5 3,42</coordinates></LineString>",
        """
        <Polygon><outerBoundaryIs><LinearRing><coordinates>0,0 10,0 10,10 0,0</coordinates></LinearRing></outerBoundaryIs>\
        <innerBoundaryIs><LinearRing><coordinates>5,1 6,1 6,2 5,1</coordinates></LinearRing></innerBoundaryIs></Polygon>
        """,
        """
        <MultiGeometry><Point><coordinates>1,1</coordinates></Point>\
        <LineString><coordinates>2,41 3,42</coordinates></LineString></MultiGeometry>
        """,
    ])
    func readsKMLLikeSpatiaLite(kml: String) throws {
        let expected = try database.read {
            try String.fetchOne($0, sql: "SELECT AsText(CastToGeometryCollection(GeomFromKml(?)))", arguments: [kml])
        }
        #expect(expected != nil)
        #expect(try text(Geometry<GeometryCollection>.fromKML(kml).asTextForTests()) == expected)
    }

    // SpatiaLite crashes with the <tessellate>, and does not look inside a Placemark.
    @Test func readsAFileOfGoogleEarth() throws {
        let kml = """
            <?xml version="1.0" encoding="ISO-8859-1"?>
            <kml xmlns="http://www.opengis.net/kml/2.2" xmlns:gx="http://www.google.com/kml/ext/2.2">
            <Document>
                <name>Passejada per Gràcia</name>
                <Style id="line"><LineStyle><color>ff0000ff</color></LineStyle></Style>
                <Placemark>
                    <name><![CDATA[Plaça del Sol]]></name>
                    <LookAt><longitude>2</longitude><latitude>41</latitude></LookAt>
                    <Point><gx:drawOrder>1</gx:drawOrder><coordinates>2.17,41.387,0</coordinates></Point>
                </Placemark>
                <Folder><Placemark>
                    <LineString>
                        <extrude>1</extrude><tessellate>1</tessellate><altitudeMode>absolute</altitudeMode>
                        <coordinates>
                            2.17,41.387,12
                            2.18,41.39,14.5
                        </coordinates>
                    </LineString>
                </Placemark></Folder>
            </Document>
            </kml>
            """
        #expect(
            try read(Geometry<GeometryCollection>.fromKML(kml))?.coordinates == [
                .pointZ(ElevatedCoordinate(here, elevation: 0)),
                .lineStringZ([ElevatedCoordinate(here, elevation: 12), ElevatedCoordinate(there, elevation: 14.5)]),
            ]
        )
        let lines = try database.read {
            try #sql("SELECT \(Geometry<MultiLineString>.fromKML(kml))", as: Geometry<MultiLineString>?.self).fetchOne($0)
        }
        #expect(lines??.coordinates == [[here, there]])
    }

    // SpatiaLite crashes with some of these.
    @Test(arguments: [
        "", "hello", "<Point><coordinates>", "<Point>", "<Point/>", "<Point><coordinates></coordinates></Point>",
        "<Point><coordinates>a,b</coordinates></Point>", "<Point><coordinates>2</coordinates></Point>",
        "<Point><coordinates>1,2 3,4</coordinates></Point>", "<Point><coordinates>1,2,3,4</coordinates></Point>",
        "<kml><Document><name>Nothing</name></Document></kml>", "<Point><pos>1 2</pos></Point></Point>",
        "<LineString><posList srsDimension=\"3\">1 1 2 2</posList></LineString>",
        "<LineString><posList srsDimension=\"0\">1 1 2 2</posList></LineString>",
        "<LineString><posList srsDimension=\"-2\">1 1 2 2</posList></LineString>",
        "<Curve><segments><Arc><posList>0 0 1 1 2 0</posList></Arc></segments></Curve>",
    ])
    func anotherTextIsNothing(xml: String) throws {
        #expect(try read(Geometry<GeometryCollection>.fromKML(xml)) == nil)
        #expect(try read(Geometry<GeometryCollection>.fromGML(xml)) == nil)
    }

    @Test func aLineWithOnePointThrows() throws {
        #expect(throws: (any Error).self) {
            try read(Geometry<GeometryCollection>.fromKML("<LineString><coordinates>2,41</coordinates></LineString>"))
        }
    }

    @Test(arguments: [
        ("urn:ogc:def:crs:EPSG::4326", "41.387 2.17"),
        ("urn:ogc:def:crs:EPSG:6.9:4326", "41.387 2.17"),
        ("http://www.opengis.net/def/crs/EPSG/0/4326", "41.387 2.17"),
        ("urn:ogc:def:crs:OGC:1.3:CRS84", "2.17 41.387"),
        ("EPSG:4326", "2.17 41.387"),
        ("http://www.opengis.net/gml/srs/epsg.xml#4326", "2.17 41.387"),
        (nil, "2.17 41.387"),
    ])
    func theNameOfTheSystemSaysTheOrder(system: String?, position: String) throws {
        let name = system.map { " srsName=\"\($0)\"" } ?? ""
        let gml = "<gml:Point\(name)><gml:pos>\(position)</gml:pos></gml:Point>"
        #expect(try read(Geometry<GeometryCollection>.fromGML(gml))?.coordinates == [.point(here)])
    }

    @Test func theOtherSystemsHaveTheirOrder() throws {
        let kilometer = Coordinate(latitude: 4_581_900, longitude: 430_600)
        func gml(_ system: Int, _ position: String) -> String {
            "<Point srsName=\"urn:ogc:def:crs:EPSG::\(system)\"><pos>\(position)</pos></Point>"
        }
        let (utm, laea) = try database.read { db in
            try (
                #sql(
                    "SELECT \(SpatialGeometry<GeometryCollection, UTM31N>.fromGML(gml(25831, "430600 4581900")))",
                    as: SpatialGeometry<GeometryCollection, UTM31N>?.self
                )
                .fetchOne(db),
                #sql(
                    "SELECT \(SpatialGeometry<GeometryCollection, LAEAEurope>.fromGML(gml(3035, "4581900 430600")))",
                    as: SpatialGeometry<GeometryCollection, LAEAEurope>?.self
                )
                .fetchOne(db)
            )
        }
        #expect(utm??.coordinates == [.point(kilometer)])
        #expect(laea??.coordinates == [.point(kilometer)])
        #expect(try text(SpatialGeometry<Point, UTM31N>(kilometer).gml(precision: 0)) == gml(25831, "430600 4581900").asWritten)
        #expect(try text(SpatialGeometry<Point, LAEAEurope>(kilometer).gml(precision: 0)) == gml(3035, "4581900 430600").asWritten)
        // It is in another system.
        #expect(try read(Geometry<GeometryCollection>.fromGML(gml(25831, "430600 4581900"))) == nil)
    }

    // As the ones of a cadastre, which GeomFromGml does not read.
    @Test func readsTheSurfacesOfAPublicService() throws {
        let gml = """
            <wfs:FeatureCollection xmlns:wfs="http://www.opengis.net/wfs/2.0" xmlns:gml="http://www.opengis.net/gml/3.2">
            <gml:boundedBy><gml:Envelope srsName="urn:ogc:def:crs:EPSG::4326">
                <gml:lowerCorner>41 2</gml:lowerCorner><gml:upperCorner>42 3</gml:upperCorner>
            </gml:Envelope></gml:boundedBy>
            <gml:MultiSurface srsName="urn:ogc:def:crs:EPSG::4326"><gml:surfaceMember><gml:Surface gml:id="a"><gml:patches>
                <gml:PolygonPatch>
                    <gml:interior><gml:LinearRing>
                        <gml:pos>41.4 2.4</gml:pos><gml:pos>41.6 2.4</gml:pos><gml:pos>41.5 2.6</gml:pos><gml:pos>41.4 2.4</gml:pos>
                    </gml:LinearRing></gml:interior>
                    <gml:exterior><gml:LinearRing>
                        <gml:posList srsDimension="2" count="5">41 2 42 2 42 3 41 3 41 2</gml:posList>
                    </gml:LinearRing></gml:exterior>
                </gml:PolygonPatch>
            </gml:patches></gml:Surface></gml:surfaceMember></gml:MultiSurface>
            </wfs:FeatureCollection>
            """
        let areas = try #require(try read(Geometry<GeometryCollection>.fromGML(gml))).coordinates
        #expect(
            areas == [
                .polygon([
                    [(41, 2), (42, 2), (42, 3), (41, 3), (41, 2)].map { Coordinate(latitude: $0, longitude: $1) },
                    [(41.4, 2.4), (41.6, 2.4), (41.5, 2.6), (41.4, 2.4)].map { Coordinate(latitude: $0, longitude: $1) },
                ])
            ]
        )
    }

    private func text(_ expression: some QueryExpression) throws -> String? {
        try database.read { try #sql("SELECT \(expression)", as: String?.self).fetchOne($0) ?? nil }
    }

    private func plain(_ expression: String) throws -> String {
        try #require(try database.read { try String.fetchOne($0, sql: "SELECT \(expression)") })
    }

    private func read(
        _ geometry: SQLQueryExpression<Geometry<GeometryCollection>?>
    ) throws -> Geometry<GeometryCollection>? {
        try database.read { try #sql("SELECT \(geometry)", as: Geometry<GeometryCollection>?.self).fetchOne($0) ?? nil }
    }
}

extension QueryExpression {
    fileprivate func asTextForTests() -> SQLQueryExpression<String?> {
        SQLQueryExpression("AsText(\(self))")
    }
}

extension String {
    fileprivate var asWritten: String {
        replacingOccurrences(of: "Point", with: "gml:Point")
            .replacingOccurrences(of: "<pos>", with: "<gml:pos srsDimension=\"2\">")
            .replacingOccurrences(of: "</pos>", with: "</gml:pos>")
    }
}
