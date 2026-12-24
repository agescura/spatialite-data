import MapKit
import SpatiaLiteMapKit
import SpatiaLiteQueries
import Testing

struct OverlayTests {
    private let square = [(0.0, 0.0), (0.0, 4.0), (4.0, 4.0), (4.0, 0.0), (0.0, 0.0)].map(Coordinate.init(latitude:longitude:))
    private let hole = [(1.0, 1.0), (1.0, 2.0), (2.0, 2.0), (1.0, 1.0)].map(Coordinate.init(latitude:longitude:))

    @Test func anAreaHasItsHoles() {
        let area = MKPolygon(Geometry<SpatiaLiteQueries.Polygon>([square, hole]))
        #expect(area.pointCount == 5)
        #expect(area.interiorPolygons?.map(\.pointCount) == [4])
        #expect(MKPolygon(Geometry<SpatiaLiteQueries.Polygon>([square])).interiorPolygons?.isEmpty != false)

        let roof = Geometry<PolygonZ>([square, hole].map { ring in ring.map { ElevatedCoordinate($0, elevation: 30) } })
        #expect(MKPolygon(roof).pointCount == 5)
        #expect(MKPolygon(roof).interiorPolygons?.map(\.pointCount) == [4])
    }

    @Test func aLineHasItsPoints() {
        let line = MKPolyline(Geometry<LineString>(square))
        #expect(coordinates(of: line).map(\.longitude) == [0, 4, 4, 0, 0])
        let hike = Geometry<LineStringZ>(square.map { ElevatedCoordinate($0, elevation: 100) })
        #expect(coordinates(of: MKPolyline(hike)).map(\.longitude) == [0, 4, 4, 0, 0])
        #expect(MKPolyline(Geometry<LineString>([])).pointCount == 0)
    }

    @Test(arguments: [[179, -179, -178, 179], [-179, 179, 178, -179], [179, 181, 182, 180]] as [[Double]])
    func aLineThatCrossesThe180MeridianDoesNotGoAroundTheWorld(longitudes: [Double]) {
        let line = MKPolyline(Geometry<LineString>(longitudes.map { Coordinate(latitude: 10, longitude: $0) }))
        #expect(abs(line.boundingMapRect.width / MKMapSize.world.width - 3.0 / 360) < 1e-9)
    }

    // This is the frame of a map of the whole world, and its longitudes are the same meridian.
    @Test func anAreaCanGoAroundTheWorld() {
        let corners = [(-60.0, -180.0), (-60.0, 180.0), (60.0, 180.0), (60.0, -180.0), (-60.0, -180.0)]
        let world = MKPolygon(Geometry<SpatiaLiteQueries.Polygon>([corners.map(Coordinate.init(latitude:longitude:))]))
        #expect(world.boundingMapRect.width == MKMapSize.world.width)
    }

    @Test(arguments: [(41.387, 2.17), (-33.86, 151.21), (0, 0), (84, -179)])
    func thePointsAreTheOnesOfMapKit(latitude: Double, longitude: Double) {
        let coordinate = Coordinate(latitude: latitude, longitude: longitude)
        let point = MKPolyline(Geometry<LineString>([coordinate, coordinate])).points()[0]
        let expected = MKMapPoint(CLLocationCoordinate2D(coordinate))
        #expect(abs(point.x - expected.x) < 1e-3)
        #expect(abs(point.y - expected.y) < 1e-3)
    }

    @Test func aGeometryHasParts() {
        #expect(Geometry<MultiLineString>([square, hole]).parts == [Geometry<LineString>(square), Geometry<LineString>(hole)])
        #expect(Geometry<Surface>([[square, hole], [hole]]).parts.map(\.coordinates) == [[square, hole], [hole]])
        #expect(Geometry<MultiPoint>(square).parts.map(\.coordinates) == square)
    }

    private func coordinates(of line: MKPolyline) -> [Coordinate] {
        (0..<line.pointCount).map { index in
            let coordinate = Coordinate(line.points()[index].coordinate)
            return Coordinate(
                latitude: (coordinate.latitude * 1e6).rounded() / 1e6,
                longitude: (coordinate.longitude * 1e6).rounded() / 1e6
            )
        }
    }
}
