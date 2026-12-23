import Dependencies
import SpatiaLiteQueries
import SQLiteData
import Testing

@testable import CaseStudies

struct GeoJSONTests {
    @Test func readsAMixOfGeometries() throws {
        let geometry = try #require(try parse(GeoJSONSample.mixed.text).geometry)
        #expect(geometry.coordinates.map(\.name) == ["Point", "Line", "Area"])
        #expect(geometry.coordinates.map(\.pointCount) == [1, 3, 4])
        #expect(geometry.coordinates.first == .point(Coordinate(latitude: 41.387, longitude: 2.17)))
    }

    @Test func keepsTheElevation() throws {
        let geometry = try #require(try parse(GeoJSONSample.climb.text).geometry)
        #expect(
            geometry.coordinates == [
                .lineStringZ([
                    ElevatedCoordinate(Coordinate(latitude: 41.4145, longitude: 2.1527), elevation: 120.5),
                    ElevatedCoordinate(Coordinate(latitude: 41.418, longitude: 2.1534), elevation: 182),
                ])
            ]
        )
    }

    @Test(arguments: [GeoJSONSample.place, .mixed, .climb])
    func comesBackTheSame(sample: GeoJSONSample) throws {
        let parsed = try parse(sample.text)
        let geometry = try #require(parsed.geometry)
        #expect(parsed.geoJSON == geometry.geoJSONString())
        #expect(try parse(geometry.geoJSONString()) == parsed)
        #expect(try Geometry<GeometryCollection>(wkb: geometry.wkb) == geometry)
    }

    @Test func aCollectionIsWrittenAsItWasRead() throws {
        #expect(try parse(GeoJSONSample.mixed.text).geoJSON == GeoJSONSample.mixed.text)
    }

    @Test(arguments: [GeoJSONSample.feature.text, "", "Plaça de Catalunya"])
    func whatIsNotAGeometryIsNil(text: String) throws {
        #expect(try parse(text) == ParsedGeoJSON())
    }

    @Test func generatesTheSQLInTheComment() {
        #expect(
            ParsedGeoJSON.reading("…").query.debugDescription == """
                SELECT CastToGeometryCollection(SetSRID(GeomFromGeoJSON('…'), 4326)) AS "geometry", \
                AsGeoJSON(CastToGeometryCollection(SetSRID(GeomFromGeoJSON('…'), 4326)), 6) AS "geoJSON", \
                AsText(CastToGeometryCollection(SetSRID(GeomFromGeoJSON('…'), 4326))) AS "wkt"
                """
        )
    }

    private func parse(_ text: String) throws -> ParsedGeoJSON {
        try withDependencies {
            try $0.bootstrapDatabase()
        } operation: {
            @Dependency(\.defaultDatabase) var database
            return try #require(
                try database.read { db in try ParsedGeoJSON.reading(text).fetchOne(db) }
            )
        }
    }
}
