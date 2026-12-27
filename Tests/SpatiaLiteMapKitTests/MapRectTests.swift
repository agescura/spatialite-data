import MapKit
import SpatiaLiteMapKit
import SpatiaLiteQueries
import Testing

struct MapRectTests {
    private let route = [(41.38, 2.16), (41.40, 2.20), (41.39, 2.17)].map(Coordinate.init(latitude:longitude:))

    @Test func theRectangleIsTheOneOfTheLine() throws {
        let rect = try #require(MKMapRect(containing: Geometry<LineString>(route)))
        let line = MKPolyline(Geometry<LineString>(route)).boundingMapRect
        #expect(abs(rect.minX - line.minX) < 1e-3)
        #expect(abs(rect.minY - line.minY) < 1e-3)
        #expect(abs(rect.maxX - line.maxX) < 1e-3)
        #expect(abs(rect.maxY - line.maxY) < 1e-3)
    }

    @Test func aPointHasWhatIsAroundIt() throws {
        let rect = try #require(MKMapRect(containing: Geometry<Point>(route[0])))
        #expect(abs(rect.width / MKMapSize.world.width - 0.005 / 360) < 1e-9)
        #expect(rect.height > 0)
        #expect(rect.contains(MKMapPoint(CLLocationCoordinate2D(route[0]))))
    }

    @Test func anEmptyGeometryHasNoRectangle() {
        #expect(MKMapRect(containing: Geometry<MultiPoint>([])) == nil)
    }

    @Test func aRouteCanCrossThe180Meridian() throws {
        let ferry = Geometry<LineString>([179, -179].map { Coordinate(latitude: -17, longitude: $0) })
        let rect = try #require(MKMapRect(containing: ferry))
        #expect(abs(rect.width / MKMapSize.world.width - 2.0 / 360) < 1e-9)
        #expect(rect.spans180thMeridian)
    }

    // This is the extent of all the rows of a table. There is no map at the poles.
    @Test func anAreaCanBeAsBigAsTheWorld() throws {
        let corners = [(-90.0, -180.0), (-90.0, 180.0), (90.0, 180.0), (90.0, -180.0), (-90.0, -180.0)]
        let world = Geometry<SpatiaLiteQueries.Polygon>([corners.map(Coordinate.init(latitude:longitude:))])
        let rect = try #require(MKMapRect(containing: world))
        #expect(abs(rect.width - MKMapSize.world.width) < 1)
        #expect(rect.height.isFinite && rect.height > 0)
        #expect(rect.minY >= -1 && rect.maxY <= MKMapSize.world.height + 1)
    }

    // MapKit has the same position for all that is beyond 85°, and none beyond the poles.
    @Test(arguments: [[90], [89.999], [86, 88], [85], [84.999], [-85], [-89.9], [-90, -89.5], [-90]] as [[Double]])
    func thePolesAreAtTheEdgeOfTheMap(latitudes: [Double]) throws {
        let trip = Geometry<MultiPoint>(latitudes.map { Coordinate(latitude: $0, longitude: 10) })
        let rect = try #require(MKMapRect(containing: trip))
        #expect(rect.height > 0)
        #expect(rect.width > 0)
        #expect(MKMapRect.world.contains(rect))
        // At 85° a degree is some 11 times as high as wide.
        #expect(rect.height < rect.width * 13)
        let distance = latitudes[0] > 0 ? rect.minY : MKMapSize.world.height - rect.maxY
        #expect(distance < MKMapSize.world.height * 0.002)
    }

    @Test func aRouteToThePoleKeepsItsOtherEnd() throws {
        let trip = Geometry<LineString>([Coordinate(latitude: 60, longitude: 10), Coordinate(latitude: 90, longitude: 20)])
        let rect = try #require(MKMapRect(containing: trip))
        let line = MKPolyline(trip).boundingMapRect
        #expect(abs(rect.minY - line.minY) < 1e-3)
        #expect(abs(rect.maxY - line.maxY) < 1e-3)
    }

    #if !os(watchOS)
        @MainActor @Test func aMapViewShowsTheWholeRoute() throws {
            let view = MKMapView(frame: CGRect(x: 0, y: 0, width: 300, height: 400))
            let rect = try #require(MKMapRect(containing: Geometry<LineString>(route)))
            view.setVisibleMapRect(rect, animated: false)
            view.addOverlay(MKMultiPolyline(Geometry<LineString>(route)))
            #expect(view.visibleMapRect.insetBy(dx: -1, dy: -1).contains(rect))
            #expect(view.overlays.count == 1)
        }
    #endif
}
