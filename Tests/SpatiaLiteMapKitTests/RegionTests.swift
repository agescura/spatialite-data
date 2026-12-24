import MapKit
import SpatiaLiteMapKit
import SpatiaLiteQueries
import Testing

struct RegionTests {
    @Test func theRegionHasTheWholeRouteAndAMargin() throws {
        let route = Geometry<LineString>([
            Coordinate(latitude: 41.38, longitude: 2.16),
            Coordinate(latitude: 41.40, longitude: 2.20),
            Coordinate(latitude: 41.39, longitude: 2.17),
        ])
        let region = try #require(MKCoordinateRegion(containing: route))
        #expect(isClose(region, latitude: 41.39, longitude: 2.18, height: 0.028, width: 0.056))
        let tight = try #require(MKCoordinateRegion(containing: route, margin: 0))
        #expect(isClose(tight, latitude: 41.39, longitude: 2.18, height: 0.02, width: 0.04))
    }

    @Test func aPointHasWhatIsAroundIt() throws {
        let point = Geometry<Point>(Coordinate(latitude: 41.387, longitude: 2.17))
        let region = try #require(MKCoordinateRegion(containing: point))
        #expect(isClose(region, latitude: 41.387, longitude: 2.17, height: 0.005, width: 0.005))
    }

    @Test func anEmptyGeometryHasNoRegion() {
        #expect(MKCoordinateRegion(containing: Geometry<MultiPoint>([])) == nil)
        #expect(MKCoordinateRegion(containing: Geometry<Surface>([[]])) == nil)
        #expect(MKCoordinateRegion(containing: Geometry<GeometryCollection>([])) == nil)
    }

    @Test func aRouteCanCrossThe180Meridian() throws {
        let positions = [
            Coordinate(latitude: -17, longitude: 179),
            Coordinate(latitude: -16, longitude: -179),
            Coordinate(latitude: -18, longitude: -177),
        ]
        let route = try #require(MKCoordinateRegion(containing: Geometry<LineString>(positions), margin: 0))
        #expect(isClose(route, latitude: -17, longitude: -179, height: 2, width: 4))
        let islands = try #require(MKCoordinateRegion(containing: Geometry<MultiPoint>(positions), margin: 0))
        #expect(isClose(islands, latitude: -17, longitude: -179, height: 2, width: 4))
    }

    // The first ones are New York and Tokyo, and the way through the Pacific is shorter. With London it is not.
    @Test(
        arguments: [
            ([-74, 140], -147, 146),
            ([-74, 140, 0], 33, 214),
            ([170, -170, -60, 60], 180, 240),
            ([-170, 170, 190, -190], 180, 20),
            ([-180, 180], 180, 0.005),
            ([0, 90, 180, -90], 45, 270),
        ] as [([Double], Double, Double)]
    )
    func farPlacesHaveTheNarrowestRegion(longitudes: [Double], center: Double, width: Double) throws {
        let places = Geometry<MultiPoint>(longitudes.map { Coordinate(latitude: 40, longitude: $0) })
        let region = try #require(MKCoordinateRegion(containing: places, margin: 0))
        #expect(isClose(region, latitude: 40, longitude: center, height: 0.005, width: width))
    }

    // This is the extent of all the rows of a table.
    @Test func anAreaCanBeAsWideAsTheWorld() throws {
        func rectangle(_ south: Double, _ west: Double, _ north: Double, _ east: Double) -> Geometry<SpatiaLiteQueries.Polygon> {
            let corners = [(south, west), (south, east), (north, east), (north, west), (south, west)]
            return Geometry([corners.map { Coordinate(latitude: $0.0, longitude: $0.1) }])
        }
        let wide = try #require(MKCoordinateRegion(containing: rectangle(-10, -100, 50, 150), margin: 0))
        #expect(isClose(wide, latitude: 20, longitude: 25, height: 60, width: 250))
        let world = try #require(MKCoordinateRegion(containing: rectangle(-90, -180, 90, 180)))
        #expect(isClose(world, latitude: 0, longitude: 0, height: 180, width: 360))
        let fiji = try #require(MKCoordinateRegion(containing: rectangle(-20, 177, -16, 181), margin: 0))
        #expect(isClose(fiji, latitude: -18, longitude: 179, height: 4, width: 4))
    }

    @Test func theSearchFrameIsWhatTheMapShows() {
        func sql(_ frame: SearchFrame) -> String {
            "\(frame)"
        }
        let region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 41.5, longitude: 2.25),
            span: MKCoordinateSpan(latitudeDelta: 1, longitudeDelta: 0.5)
        )
        #expect(
            sql(.region(region)) == sql(
                .box(
                    southWest: Coordinate(latitude: 41, longitude: 2),
                    northEast: Coordinate(latitude: 42, longitude: 2.5)
                )
            )
        )
        var fiji = region
        fiji.center.longitude = 180
        #expect(
            sql(.region(fiji)) == sql(
                .box(
                    southWest: Coordinate(latitude: 41, longitude: 179.75),
                    northEast: Coordinate(latitude: 42, longitude: -179.75)
                )
            )
        )
    }

    private func isClose(
        _ region: MKCoordinateRegion,
        latitude: Double,
        longitude: Double,
        height: Double,
        width: Double
    ) -> Bool {
        abs(region.center.latitude - latitude) < 1e-9
            && abs(region.center.longitude - longitude) < 1e-9
            && abs(region.span.latitudeDelta - height) < 1e-9
            && abs(region.span.longitudeDelta - width) < 1e-9
    }
}
