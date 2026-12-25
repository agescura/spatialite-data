import SpatiaLiteQueries
import SQLiteData
import Testing

@testable import CaseStudies

struct KMLTests {
    private typealias Collection = Geometry<GeometryCollection>

    private let place = Coordinate(latitude: 41.387, longitude: 2.17)

    @Test func readsATrack() throws {
        let parsed = try parse(.track)
        #expect(
            parsed.geometry?.coordinates == [
                .lineString([
                    place,
                    Coordinate(latitude: 41.3806, longitude: 2.1735),
                    Coordinate(latitude: 41.3758, longitude: 2.1777),
                ])
            ]
        )
    }

    @Test func readsWhatIsInsideAFolder() throws {
        let parsed = try parse(.folder)
        #expect(parsed.geometry?.coordinates.map(\.name) == ["Point", "Area"])
        #expect(parsed.geometry?.coordinates.map(\.pointCount) == [1, 4])
    }

    // In GML the latitude goes first.
    @Test func readsTheCoordinatesOfAPublicService() throws {
        #expect(try parse(.service).geometry?.coordinates == [.point(place)])
    }

    @Test func aFileThatIsCutHasNothing() throws {
        #expect(try parse(.broken) == ParsedXML())
    }

    @Test(arguments: [XMLSample.track, .folder, .service])
    func readsAgainWhatItWrites(sample: XMLSample) throws {
        let parsed = try parse(sample)
        try withDatabase { db in
            let kml = try ParsedXML.reading(Collection.fromKML(try #require(parsed.kml))).fetchOne(db)
            let gml = """
                <file xmlns:gml="http://www.opengis.net/gml/3.2">\(try #require(parsed.gml))</file>
                """
            #expect(kml?.geometry == parsed.geometry)
            #expect(try ParsedXML.reading(Collection.fromGML(gml)).fetchOne(db)?.geometry == parsed.geometry)
        }
    }

    @Test func thePlacesCanBeReadAgain() throws {
        try withDatabase { db in
            let file = Place.kmlFile(try Place.placemarks.fetchAll(db))
            let places = try Place.order(by: \.id).fetchAll(db)
            #expect(file.contains("<name>Plaça de Catalunya</name>"))
            #expect(
                try ParsedXML.reading(Collection.fromKML(file)).fetchOne(db)?.geometry?.coordinates
                    == places.map { .point($0.location.coordinates) }
            )
        }
    }

    @Test func generatesTheSQLInTheComment() {
        #expect(
            Place.placemarks.query.debugDescription == """
                SELECT AsKml("places"."name", '', "places"."location", 6)
                FROM "places"
                ORDER BY "places"."id"
                """
        )
    }

    private func parse(_ sample: XMLSample) throws -> ParsedXML {
        try withDatabase { db in
            try #require(try ParsedXML.reading(sample.geometry).fetchOne(db))
        }
    }
}
