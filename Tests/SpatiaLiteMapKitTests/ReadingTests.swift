import MapKit
import SpatiaLiteMapKit
import SpatiaLiteQueries
import Testing

struct ReadingTests {
    private let square = [(0.0, 0.0), (0.0, 4.0), (4.0, 4.0), (4.0, 0.0), (0.0, 0.0)].map(Coordinate.init(latitude:longitude:))
    private let hole = [(1.0, 1.0), (1.0, 2.0), (2.0, 2.0), (1.0, 1.0)].map(Coordinate.init(latitude:longitude:))

    @Test func aLineComesBack() {
        #expect(isClose(Geometry<LineString>(MKPolyline(Geometry<LineString>(square))).coordinates, square))
        #expect(Geometry<LineString>(MKPolyline()).coordinates.isEmpty)
        let lines = Geometry<MultiLineString>(MKMultiPolyline(Geometry<MultiLineString>([square, hole])))
        #expect(lines.coordinates.count == 2)
        #expect(isClose(lines.coordinates[0], square))
        #expect(isClose(lines.coordinates[1], hole))
    }

    @Test func anAreaComesBackWithItsHoles() {
        let area = Geometry<SpatiaLiteQueries.Polygon>(MKPolygon(Geometry<SpatiaLiteQueries.Polygon>([square, hole])))
        #expect(area.coordinates.count == 2)
        #expect(isClose(area.coordinates[0], square))
        #expect(isClose(area.coordinates[1], hole))
        let areas = Geometry<MultiPolygon>(MKMultiPolygon(Geometry<MultiPolygon>([[hole], [square, hole]])))
        #expect(areas.coordinates.map(\.count) == [1, 2])
        #expect(isClose(areas.coordinates[1][0], square))
    }

    // The overlay goes on beyond the edge of the map, but there are no longitudes there.
    @Test(arguments: [[179, -179, -178], [-179, 179, 178]] as [[Double]])
    func aLineComesBackAcrossThe180Meridian(longitudes: [Double]) {
        let ferry = longitudes.map { Coordinate(latitude: 10, longitude: $0) }
        #expect(isClose(Geometry<LineString>(MKPolyline(Geometry<LineString>(ferry))).coordinates, ferry))
    }

    @Test func theDecoderOfMapKitGivesGeometries() throws {
        let text = """
            {"type": "GeometryCollection", "geometries": [
              {"type": "MultiLineString", "coordinates": [[[2.16, 41.38], [2.17, 41.39]], [[2.18, 41.4], [2.19, 41.41]]]},
              {"type": "MultiPolygon", "coordinates": [
                [[[0, 0], [4, 0], [4, 4], [0, 4], [0, 0]], [[1, 1], [1, 2], [2, 2], [1, 1]]]
              ]}
            ]}
            """
        let shapes = try MKGeoJSONDecoder().decode(Data(text.utf8))
        let lines = try #require(shapes.lazy.compactMap { $0 as? MKMultiPolyline }.first)
        let areas = try #require(shapes.lazy.compactMap { $0 as? MKMultiPolygon }.first)
        let track = Geometry<MultiLineString>(lines)
        #expect(track.coordinates.map(\.count) == [2, 2])
        #expect(isClose(track.coordinates[0], [(41.38, 2.16), (41.39, 2.17)].map(Coordinate.init(latitude:longitude:))))
        #expect(Geometry<MultiPolygon>(areas).coordinates.map { $0.map(\.count) } == [[5, 4]])
    }

    private func isClose(_ line: [Coordinate], _ other: [Coordinate]) -> Bool {
        line.count == other.count
            && zip(line, other).allSatisfy {
                abs($0.latitude - $1.latitude) < 1e-9 && abs($0.longitude - $1.longitude) < 1e-9
            }
    }
}
