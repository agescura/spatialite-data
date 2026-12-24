import SpatiaLiteQueries
import Testing

enum ETRS89UTM31N: StoredReference {
    static let srid: SRID = 25831
}

struct WKBTests {
    @Test func encodesAPointAsLittleEndianWKB() {
        let point = Geometry<Point>(Coordinate(latitude: 2, longitude: 1))

        #expect(point.wkb == [
            0x01, 0x01, 0x00, 0x00, 0x00,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xF0, 0x3F,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x40,
        ])
    }

    @Test func decodesABigEndianPoint() throws {
        let bytes: [UInt8] = [
            0x00, 0x00, 0x00, 0x00, 0x01,
            0x3F, 0xF0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            0x40, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        ]

        let point = try Geometry<Point>(wkb: bytes)

        #expect(point.coordinates == Coordinate(latitude: 2, longitude: 1))
    }

    @Test func roundTripsEveryShape() throws {
        let a = Coordinate(latitude: 41.3870, longitude: 2.1650)
        let b = Coordinate(latitude: 41.3900, longitude: 2.1660)
        let c = Coordinate(latitude: 41.3930, longitude: 2.1700)

        let line = Geometry<LineString>([a, b, c])
        let polygon = Geometry<Polygon>([[a, b, c, a]])
        let lines = Geometry<MultiLineString>([[a, b], [b, c]])

        #expect(try Geometry<LineString>(wkb: line.wkb) == line)
        #expect(try Geometry<Polygon>(wkb: polygon.wkb) == polygon)
        #expect(try Geometry<MultiLineString>(wkb: lines.wkb) == lines)
    }

    @Test func closesTheRingsThatAreOpen() {
        let open = [
            Coordinate(latitude: 0, longitude: 0),
            Coordinate(latitude: 0, longitude: 1),
            Coordinate(latitude: 1, longitude: 1),
        ]
        let closed = open + [open[0]]
        let highOpen = open.map { ElevatedCoordinate($0, elevation: 12) }
        let highClosed = closed.map { ElevatedCoordinate($0, elevation: 12) }

        #expect(Geometry<Polygon>([closed, open]).wkb == Geometry<Polygon>([closed, closed]).wkb)
        #expect(Geometry<Polygon>([open]).queryBinding == Geometry<Polygon>([closed]).queryBinding)
        #expect(Geometry<MultiPolygon>([[open]]).wkb == Geometry<MultiPolygon>([[closed]]).wkb)
        #expect(Geometry<Surface>([[open]]).wkb == Geometry<Surface>([[closed]]).wkb)
        #expect(Geometry<PolygonZ>([highOpen]).wkb == Geometry<PolygonZ>([highClosed]).wkb)
        #expect(
            Geometry<GeometryCollection>([.polygon([open])]).wkb
                == Geometry<GeometryCollection>([.polygon([closed])]).wkb
        )
        #expect(
            Geometry<Polygon>([open]).geoJSONString()
                == #"{"type":"Polygon","coordinates":[[[0,0],[1,0],[1,1],[0,0]]]}"#
        )
        #expect(Geometry<MultiPolygon>([[open]]).geoJSONString() == Geometry<MultiPolygon>([[closed]]).geoJSONString())
        #expect(Geometry<PolygonZ>([highOpen]).geoJSONString() == Geometry<PolygonZ>([highClosed]).geoJSONString())
    }

    @Test func decodesTheNativeSpatiaLiteBlob() throws {
        let lines = try Geometry<MultiLineString>(spatiaLiteBlob: spatiaLiteLine(srid: 4326))

        #expect(lines.coordinates == [[
            Coordinate(latitude: 2, longitude: 1),
            Coordinate(latitude: 4, longitude: 3),
        ]])
    }

    @Test func rejectsABlobInAnotherReferenceSystem() {
        #expect(throws: GeometryDecodingError.unexpectedSRID(25831)) {
            try Geometry<MultiLineString>(spatiaLiteBlob: spatiaLiteLine(srid: 25831))
        }
    }

    @Test func decodesABlobInTheReferenceSystemOfItsColumn() throws {
        let lines = try SpatialGeometry<MultiLineString, ETRS89UTM31N>(spatiaLiteBlob: spatiaLiteLine(srid: 25831))

        #expect(lines.coordinates == [[
            Coordinate(latitude: 2, longitude: 1),
            Coordinate(latitude: 4, longitude: 3),
        ]])
        #expect(throws: GeometryDecodingError.unexpectedSRID(4326)) {
            try SpatialGeometry<MultiLineString, ETRS89UTM31N>(spatiaLiteBlob: spatiaLiteLine(srid: 4326))
        }
    }

    @Test func bindsTheNativeSpatiaLiteBlob() {
        let lines = [[Coordinate(latitude: 2, longitude: 1), Coordinate(latitude: 4, longitude: 3)]]

        #expect(Geometry<MultiLineString>(lines).queryBinding == .blob(spatiaLiteLine(srid: 4326)))
        #expect(
            SpatialGeometry<MultiLineString, ETRS89UTM31N>(lines).queryBinding == .blob(spatiaLiteLine(srid: 25831))
        )
    }

    @Test func doesNotMistakeWKBForASpatiaLiteBlob() {
        let point = Geometry<Point>(Coordinate(latitude: 0, longitude: 0))

        #expect(throws: GeometryDecodingError.unexpectedMarker(0x01)) {
            try Geometry<Point>(spatiaLiteBlob: point.wkb)
        }
    }

    @Test func shapeFamiliesReadBothTheSingleAndTheMultiVariant() throws {
        let a = Coordinate(latitude: 0, longitude: 0)
        let b = Coordinate(latitude: 1, longitude: 1)
        let c = Coordinate(latitude: 0, longitude: 1)

        #expect(try Geometry<Curves>(wkb: Geometry<LineString>([a, b]).wkb).coordinates == [[a, b]])
        #expect(try Geometry<Curves>(wkb: Geometry<MultiLineString>([[a, b], [b, c]]).wkb).coordinates == [[a, b], [b, c]])
        #expect(try Geometry<Surface>(wkb: Geometry<Polygon>([[a, b, c, a]]).wkb).coordinates == [[[a, b, c, a]]])
        #expect(try Geometry<Surface>(wkb: Geometry<MultiPolygon>([[[a, b, c, a]]]).wkb).coordinates == [[[a, b, c, a]]])
        #expect(try Geometry<MultiPoint>(wkb: Geometry<MultiPoint>([a, b]).wkb).coordinates == [a, b])
    }

    @Test func rejectsAGeometryOfAnotherShape() {
        let point = Geometry<Point>(Coordinate(latitude: 0, longitude: 0))

        #expect(throws: GeometryDecodingError.unexpectedType(expected: LineString._wkbType, found: Point._wkbType)) {
            try Geometry<LineString>(wkb: point.wkb)
        }
    }

    @Test func rejectsTruncatedBytes() {
        let point = Geometry<Point>(Coordinate(latitude: 0, longitude: 0))

        #expect(throws: GeometryDecodingError.truncated) {
            try Geometry<Point>(wkb: Array(point.wkb.dropLast()))
        }
    }

    @Test func rejectsACountLargerThanTheBytes() {
        let line = Geometry<LineString>([
            Coordinate(latitude: 0, longitude: 0),
            Coordinate(latitude: 1, longitude: 1),
        ])
        var bytes = line.wkb
        bytes.replaceSubrange(5..<9, with: [0xFF, 0xFF, 0xFF, 0xFF])

        #expect(throws: GeometryDecodingError.truncated) {
            try Geometry<LineString>(wkb: bytes)
        }
    }

    @Test func writesGeoJSONLikeSpatiaLite() {
        let a = Coordinate(latitude: 41.387, longitude: 2.17)
        let b = Coordinate(latitude: -0.0000001, longitude: 2.1234567)

        #expect(Geometry<Point>(a).geoJSONString() == #"{"type":"Point","coordinates":[2.17,41.387]}"#)
        #expect(Geometry<MultiLineString>([[a, b]]).geoJSONString(precision: 4) == #"{"type":"MultiLineString","coordinates":[[[2.17,41.387],[2.1235,0]]]}"#)
        #expect(Geometry<Surface>([[[a, b, a]]]).geoJSONString(precision: 2) == #"{"type":"MultiPolygon","coordinates":[[[[2.17,41.39],[2.12,0],[2.17,41.39]]]]}"#)
    }

    @Test func roundTripsLinesWithElevation() throws {
        let lines = Geometry<MultiLineStringZ>([[
            ElevatedCoordinate(Coordinate(latitude: 41.387, longitude: 2.17), elevation: 12),
            ElevatedCoordinate(Coordinate(latitude: 41.39, longitude: 2.171), elevation: 14.5),
        ]])

        #expect(Array(lines.wkb.prefix(5)) == [0x01, 0xED, 0x03, 0x00, 0x00])
        #expect(try Geometry<MultiLineStringZ>(wkb: lines.wkb) == lines)
        #expect(lines.geoJSONString(precision: 7) == #"{"type":"MultiLineString","coordinates":[[[2.17,41.387,12],[2.171,41.39,14.5]]]}"#)
    }

    @Test func measuresSurfacesInSquareMeters() {
        let southWest = Coordinate(latitude: 41.38, longitude: 2.16)
        let northEast = Coordinate(latitude: 41.39, longitude: 2.17)
        let box = [
            southWest,
            Coordinate(latitude: southWest.latitude, longitude: northEast.longitude),
            northEast,
            Coordinate(latitude: northEast.latitude, longitude: southWest.longitude),
            southWest,
        ]
        let square = Geometry<Surface>([[box]])

        #expect(abs(square.squareMeters - 927_900) < 1_000)
    }

    @Test func picksTheUTMZoneAroundACoordinate() {
        #expect(SRID.utm(around: Coordinate(latitude: 41.39, longitude: 2.17)).rawValue == 32631)
        #expect(SRID.utm(around: Coordinate(latitude: -33.87, longitude: 151.21)).rawValue == 32756)
        #expect(SRID.utm(around: Coordinate(latitude: 0, longitude: 180)).rawValue == 32660)
        #expect(SRID.utm(around: Coordinate(latitude: 0, longitude: 1e300)).rawValue == 32660)
        #expect(SRID.utm(around: Coordinate(latitude: 0, longitude: -1e300)).rawValue == 32601)
        for value in [Double.nan, .infinity, -.infinity] {
            #expect(SRID.utm(around: Coordinate(latitude: 0, longitude: value)).rawValue == -1)
            #expect(SRID.utm(around: Coordinate(latitude: value, longitude: 0)).rawValue == -1)
        }
    }
}

private func spatiaLiteLine(srid: UInt32) -> [UInt8] {
    var blob: [UInt8] = [0x00, 0x01]
    blob += le(srid)
    blob += [1.0, 2.0, 3.0, 4.0].flatMap(le)
    blob += [0x7C]
    blob += le(MultiLineString._wkbType)
    blob += le(UInt32(1))
    blob += [0x69]
    blob += le(LineString._wkbType)
    blob += le(UInt32(2))
    blob += [1.0, 2.0, 3.0, 4.0].flatMap(le)
    blob += [0xFE]
    return blob
}

private func le(_ value: UInt32) -> [UInt8] {
    withUnsafeBytes(of: value.littleEndian, Array.init)
}

private func le(_ value: Double) -> [UInt8] {
    withUnsafeBytes(of: value.bitPattern.littleEndian, Array.init)
}
