import MapKit
import SpatiaLiteMapKit
import SpatiaLiteQueries
import SwiftUI
import Testing

@MainActor
struct CameraTests {
    private let route = Geometry<LineString>([(41.38, 2.16), (41.40, 2.20)].map(Coordinate.init(latitude:longitude:)))

    @available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
    @Test func theMapShowsTheWholeGeometryWithItsMargin() throws {
        let region = try #require(MKCoordinateRegion(containing: route))
        #expect(MapCameraPosition.showing(route) == .region(region))
        let tight = try #require(MKCoordinateRegion(containing: route, margin: 0))
        #expect(MapCameraPosition.showing(route, margin: 0) == .region(tight))
        #expect(MapCameraPosition.showing(route) != .showing(route, margin: 0))
    }

    @available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
    @Test func withoutAGeometryTheMapShowsItsContent() {
        let nothing: Geometry<Surface>? = nil
        #expect(MapCameraPosition.showing(nothing) == .automatic)
        #expect(MapCameraPosition.showing(Geometry<MultiPoint>([])) == .automatic)
    }

    // A search only starts again if the frame is another one.
    @Test func twoFramesOfTheSameRegionAreTheSame() throws {
        let region = try #require(MKCoordinateRegion(containing: route))
        var moved = region
        moved.center.latitude += 0.001
        #expect(SearchFrame.region(region) == .region(region))
        #expect(SearchFrame.region(region) != .region(moved))
    }
}
