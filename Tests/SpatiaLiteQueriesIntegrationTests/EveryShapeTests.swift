import Foundation
import GRDB
import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData
import Testing

private func place(_ longitude: Double, _ latitude: Double) -> Coordinate {
    Coordinate(latitude: latitude, longitude: longitude)
}

private func high(_ longitude: Double, _ latitude: Double, _ elevation: Double) -> ElevatedCoordinate {
    ElevatedCoordinate(place(longitude, latitude), elevation: elevation)
}

private func measured(_ longitude: Double, _ latitude: Double, _ measure: Double) -> MeasuredCoordinate {
    MeasuredCoordinate(place(longitude, latitude), measure: measure)
}

private func both(_ longitude: Double, _ latitude: Double, _ elevation: Double, _ measure: Double) -> ElevatedMeasuredCoordinate {
    ElevatedMeasuredCoordinate(place(longitude, latitude), elevation: elevation, measure: measure)
}

/// SpatiaLite says how each shape has to be, from its text.
@Suite struct EveryShapeTests {
    private let database: any DatabaseWriter

    init() throws {
        var configuration = Configuration()
        configuration.installSpatiaLite()
        database = try DatabaseQueue(configuration: configuration)
        try database.write { try $0.initializeSpatialMetadata(.wgs84) }
    }

    private func expectTheSame<Shape: GeometryShape>(
        _ geometry: Geometry<Shape>, _ text: String, positions: Int, sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let plain = try #require(
            try database.read { db in
                try Row.fetchOne(
                    db,
                    sql: "SELECT g AS blob, AsBinary(g) AS wkb FROM (SELECT GeomFromText(?, 4326) AS g)",
                    arguments: [text]
                )
            },
            sourceLocation: sourceLocation
        )
        let blob = [UInt8](plain["blob"] as Data)
        #expect(geometry.queryBinding == .blob(blob), "The bytes of a column", sourceLocation: sourceLocation)
        #expect(try Geometry<Shape>(spatiaLiteBlob: blob) == geometry, sourceLocation: sourceLocation)
        #expect(geometry.wkb == [UInt8](plain["wkb"] as Data), "The WKB", sourceLocation: sourceLocation)
        #expect(try Geometry<Shape>(wkb: geometry.wkb) == geometry, sourceLocation: sourceLocation)

        // The fragment of a query is the same geometry, and so is what comes back from it.
        let (written, read, json) = try #require(
            try database.read { db in
                try Select(geometry.wkt(), geometry.asGeometry(), geometry.geoJSON()).fetchOne(db)
            },
            sourceLocation: sourceLocation
        )
        let expected = try database.read { try String.fetchOne($0, sql: "SELECT AsText(GeomFromText(?, 4326))", arguments: [text]) }
        #expect(written == expected, sourceLocation: sourceLocation)
        #expect(read == geometry, sourceLocation: sourceLocation)
        #expect(geometry.geoJSONString() == json, "The GeoJSON", sourceLocation: sourceLocation)
        #expect(Shape._positions(geometry.coordinates).count == positions, sourceLocation: sourceLocation)
        // The search looks at all of them.
        let frame = try database.read { db in
            try Row.fetchOne(
                db, sql: "SELECT MbrMinX(g), MbrMaxX(g), MbrMinY(g), MbrMaxY(g) FROM (SELECT GeomFromText(?, 4326) AS g)",
                arguments: [text]
            )
        }
        let (longitudes, latitudes) = (
            Shape._positions(geometry.coordinates).map(\.longitude), Shape._positions(geometry.coordinates).map(\.latitude)
        )
        #expect(
            frame.map { Array($0.databaseValues) } == [longitudes.min(), longitudes.max(), latitudes.min(), latitudes.max()]
                .map { $0?.databaseValue ?? .null },
            sourceLocation: sourceLocation
        )
    }

    @Test func points() throws {
        try expectTheSame(Geometry<Point>(place(2.5, 41)), "POINT(2.5 41)", positions: 1)
        try expectTheSame(Geometry<PointZ>(high(2.5, 41, 12)), "POINTZ(2.5 41 12)", positions: 1)
        try expectTheSame(Geometry<PointM>(measured(2.5, 41, 7)), "POINTM(2.5 41 7)", positions: 1)
        try expectTheSame(Geometry<PointZM>(both(2.5, 41, 12, 7)), "POINTZM(2.5 41 12 7)", positions: 1)
        try expectTheSame(Geometry<MultiPoint>([place(2, 41), place(3, 42)]), "MULTIPOINT(2 41, 3 42)", positions: 2)
        try expectTheSame(Geometry<MultiPointZ>([high(2, 41, 1), high(3, 42, 2)]), "MULTIPOINTZ(2 41 1, 3 42 2)", positions: 2)
    }

    @Test func lines() throws {
        try expectTheSame(Geometry<LineString>([place(2, 41), place(3, 42)]), "LINESTRING(2 41, 3 42)", positions: 2)
        try expectTheSame(Geometry<LineStringZ>([high(2, 41, 1), high(3, 42, 2)]), "LINESTRINGZ(2 41 1, 3 42 2)", positions: 2)
        try expectTheSame(Geometry<LineStringM>([measured(2, 41, 5), measured(3, 42, 6)]), "LINESTRINGM(2 41 5, 3 42 6)", positions: 2)
        try expectTheSame(
            Geometry<LineStringZM>([both(2, 41, 1, 5), both(3, 42, 2, 6)]), "LINESTRINGZM(2 41 1 5, 3 42 2 6)", positions: 2
        )
    }

    @Test func severalLines() throws {
        try expectTheSame(
            Geometry<MultiLineString>([[place(2, 41), place(3, 42)], [place(4, 41), place(5, 42), place(6, 40)]]),
            "MULTILINESTRING((2 41, 3 42), (4 41, 5 42, 6 40))", positions: 5
        )
        try expectTheSame(
            Geometry<MultiLineStringZ>([[high(2, 41, 1), high(3, 42, 2)], [high(4, 41, 3), high(5, 42, 4)]]),
            "MULTILINESTRINGZ((2 41 1, 3 42 2), (4 41 3, 5 42 4))", positions: 4
        )
        try expectTheSame(
            Geometry<MultiLineStringM>([[measured(2, 41, 1), measured(3, 42, 2)], [measured(4, 41, 3), measured(5, 42, 4)]]),
            "MULTILINESTRINGM((2 41 1, 3 42 2), (4 41 3, 5 42 4))", positions: 4
        )
        try expectTheSame(
            Geometry<MultiLineStringZM>([[both(2, 41, 1, 5), both(3, 42, 2, 6)], [both(4, 41, 3, 7), both(5, 42, 4, 8)]]),
            "MULTILINESTRINGZM((2 41 1 5, 3 42 2 6), (4 41 3 7, 5 42 4 8))", positions: 4
        )
    }

    @Test func areas() throws {
        let (outer, hole) = ([(2.0, 41.0), (6, 41), (6, 45), (2, 41)], [(4.0, 42.0), (5, 42), (5, 43), (4, 42)])
        let rings = [outer, hole].map { $0.map { place($0, $1) } }
        let highRings = [outer, hole].map { $0.map { high($0, $1, 9) } }
        let text = "((2 41, 6 41, 6 45, 2 41), (4 42, 5 42, 5 43, 4 42))"
        let highText = "((2 41 9, 6 41 9, 6 45 9, 2 41 9), (4 42 9, 5 42 9, 5 43 9, 4 42 9))"
        try expectTheSame(Geometry<Polygon>(rings), "POLYGON\(text)", positions: 8)
        try expectTheSame(Geometry<PolygonZ>(highRings), "POLYGONZ\(highText)", positions: 8)
        try expectTheSame(Geometry<MultiPolygon>([rings, [rings[1]]]), "MULTIPOLYGON(\(text), ((4 42, 5 42, 5 43, 4 42)))", positions: 12)
        try expectTheSame(Geometry<MultiPolygonZ>([highRings]), "MULTIPOLYGONZ(\(highText))", positions: 8)
    }

    @Test func aMixOfThem() throws {
        let ring = [(2.0, 41.0), (6, 41), (6, 45), (2, 41)]
        try expectTheSame(
            Geometry<GeometryCollection>([
                .point(place(2, 41)), .lineString([place(2, 41), place(3, 42)]), .polygon([ring.map { place($0, $1) }]),
            ]),
            "GEOMETRYCOLLECTION(POINT(2 41), LINESTRING(2 41, 3 42), POLYGON((2 41, 6 41, 6 45, 2 41)))", positions: 7
        )
    }

    // What the functions give, which a column cannot have.
    @Test func theResultsOfTheFunctions() throws {
        let lines = [[place(2, 41), place(3, 42)]]
        #expect(Geometry<Curves>(lines).geoJSONString() == Geometry<MultiLineString>(lines).geoJSONString())
        let path = Geometry<LineStringZ>([high(2, 41, 1), high(3, 42, 2)])
        let union: Geometry<CurvesZ>? = try database.read {
            try Select<Geometry<CurvesZ>?, _, _>(path.union().asGeometry()).fetchOne($0) ?? nil
        }
        let curves = try #require(union)
        #expect(curves.coordinates == [path.coordinates])
        #expect(curves.geoJSONString() == Geometry<MultiLineStringZ>([path.coordinates]).geoJSONString())
        #expect(try Geometry<CurvesZ>(wkb: curves.wkb) == curves)
    }

    @Test func anotherShapeOrAnotherSystemIsAnError() throws {
        let line = Geometry<LineString>([place(2, 41), place(3, 42)])
        #expect(throws: GeometryDecodingError.self) { try Geometry<Point>(wkb: line.wkb) }
        let blob = try database.read { try Data.fetchOne($0, sql: "SELECT MakePoint(430600, 4581900, 32631)") }
        #expect(throws: GeometryDecodingError.unexpectedSRID(32631)) { try Geometry<Point>(spatiaLiteBlob: [UInt8](try #require(blob))) }
        // A collection does not have measures.
        let wkb = try database.read { try Data.fetchOne($0, sql: "SELECT AsBinary(GeomFromText('GEOMETRYCOLLECTIONM(POINTM(1 2 3))'))") }
        #expect(throws: GeometryDecodingError.self) { try Geometry<GeometryCollection>(wkb: [UInt8](try #require(wkb))) }
    }

    @Test func theErrorsSayWhatIsWrong() {
        let errors: [any LocalizedError] = [
            GeometryEncodingError.empty, GeometryEncodingError.lineWithOnePoint, GeometryEncodingError.ringWithTooFewPoints,
            GeometryEncodingError.notFinite, GeometryEncodingError.latitudeOutOfRange,
            SpatialSchemaError(function: "AddGeometryColumn", table: "photos", column: "location"), RoutingNetworkError(table: "streets"),
        ]
        #expect(Set(errors.compactMap(\.errorDescription)).count == errors.count)
        #expect(errors.allSatisfy { $0.localizedDescription == $0.errorDescription })
    }
}
