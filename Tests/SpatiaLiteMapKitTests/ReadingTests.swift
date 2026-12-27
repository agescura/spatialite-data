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

    // For a database, this area goes around the world. The documentation says that it has to be cut.
    @Test func anAreaAcrossThe180MeridianHasItsTwoSides() {
        let world = MKMapSize.world.width
        func area(from west: Double, to east: Double) -> MKPolygon {
            let corners = [(west, 0.5), (east, 0.5), (east, 0.51), (west, 0.51)]
            return MKPolygon(points: corners.map { MKMapPoint(x: $0.0 * world, y: $0.1 * world) }, count: 4)
        }
        let drawn = Geometry<SpatiaLiteQueries.Polygon>(area(from: 0.99, to: 1.01))
        #expect(isClose(drawn.coordinates[0].map(\.longitude), [176.4, -176.4, -176.4, 176.4]))
        let cut = Geometry<MultiPolygon>(MKMultiPolygon([area(from: 0.99, to: 1), area(from: 0, to: 0.01)]))
        #expect(isClose(cut.coordinates[0][0].map(\.longitude), [176.4, 180, 180, 176.4]))
        #expect(isClose(cut.coordinates[1][0].map(\.longitude), [-180, -176.4, -176.4, -180]))
    }

    // MapKit has no latitudes beyond 85°. The documentation says to read a GeoJSON with fromGeoJSON.
    @Test func theLatitudesBeyond85AreAt85() throws {
        let trip = [84.9, 85, 86, 90, -90].map { Coordinate(latitude: $0, longitude: 10) }
        let read = Geometry<LineString>(MKPolyline(Geometry<LineString>(trip)))
        #expect(isClose(read.coordinates.map(\.latitude), [84.9, 85, 85, 85, -85]))
        let text = #"{"type": "Polygon", "coordinates": [[[0, -70], [90, -70], [90, -90], [0, -90], [0, -70]]]}"#
        let shape = try #require(try MKGeoJSONDecoder().decode(Data(text.utf8)).first as? MKPolygon)
        let antarctica = Geometry<SpatiaLiteQueries.Polygon>(shape)
        #expect(isClose(antarctica.coordinates[0].map(\.latitude), [-70, -70, -85, -85, -70]))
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
        isClose(line.map(\.latitude), other.map(\.latitude)) && isClose(line.map(\.longitude), other.map(\.longitude))
    }

    private func isClose(_ numbers: [Double], _ others: [Double]) -> Bool {
        numbers.count == others.count && zip(numbers, others).allSatisfy { abs($0 - $1) < 1e-9 }
    }
}
