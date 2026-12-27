import MapKit
import SpatiaLiteMapKit
import SpatiaLiteQueries
import SQLiteData
import Testing

@testable import CaseStudies

struct MapChangesTests {
    @Test func theRouteIsOnTheMapOrNot() throws {
        let route = try #require(try withDatabase { try Route.rambla.fetchOne($0) })
        #expect(route.name == "La Rambla and the port")
        let rect = try #require(MKMapRect(containing: route.path))
        #expect(try #require(visible(from: .catalunya)).intersects(rect))
        #expect(!(try #require(visible(from: .sagradaFamilia)).intersects(rect)))
    }

    /// The rectangle of the map that each button of the case shows.
    private func visible(from center: Center) -> MKMapRect? {
        let region = center.region
        let corners = [-1.0, 1].map { side in
            Coordinate(
                latitude: region.center.latitude + side * region.span.latitudeDelta / 2,
                longitude: region.center.longitude + side * region.span.longitudeDelta / 2
            )
        }
        return MKMapRect(containing: Geometry<LineString>(corners))
    }
}
