import MapKit
import SpatiaLiteMapKit
import SpatiaLiteQueries
import SQLiteData
import Testing

@testable import CaseStudies

struct ClustersTests {
    @Test func everyPhotoIsInOneGroup() throws {
        let clusters = try clusters(in: .barcelona)
        #expect(clusters.map(\.count).reduce(0, +) == 600)
        #expect(clusters.count < 20)
        #expect(Set(clusters.map(\.id)).count == clusters.count)
    }

    // The photos turn around six places, and the first 90 around Plaça de Catalunya.
    @Test func closerThereAreFewerPhotosInMoreGroups() throws {
        var region = MKCoordinateRegion.barcelona.zoomed(by: 16)
        region.center = CLLocationCoordinate2D(latitude: 41.3870, longitude: 2.1700)
        let clusters = try clusters(in: region)
        #expect(clusters.map(\.count).reduce(0, +) < 90)
        #expect(clusters.count > 10)
        for cluster in clusters {
            let center = try #require(cluster.center).coordinates
            #expect(abs(center.latitude - region.center.latitude) <= region.span.latitudeDelta / 2)
            #expect(abs(center.longitude - region.center.longitude) <= region.span.longitudeDelta / 2)
        }
    }

    @Test func theCellsOnlyChangeWithTheZoom() {
        var region = MKCoordinateRegion.barcelona
        let size = region.cellSize
        #expect((4...8).contains(region.span.longitudeDelta / size))
        #expect(region.zoomed(by: 2).cellSize == size / 2)
        #expect(region.zoomed(by: 0.5).cellSize == size * 2)
        region.center.longitude += 1
        region.span.longitudeDelta *= 1.000_1
        #expect(region.cellSize == size)
    }

    @Test func generatesTheSQLInTheComment() {
        let frame = SearchFrame.box(
            southWest: Coordinate(latitude: 41.38, longitude: 2.16),
            northEast: Coordinate(latitude: 41.39, longitude: 2.18)
        )
        #expect(
            Photo.clusters(in: frame, cell: 0.005).query.debugDescription == """
                SELECT coalesce(min("photos"."id"), 0) AS "id", count("photos"."id") AS "count", \
                ST_Centroid(CastToMultiPoint(ST_Collect("photos"."location"))) AS "center"
                FROM "photos"
                WHERE (("photos"."rowid" IN (\
                SELECT "pkid" FROM (SELECT BuildMbr(2.16, 41.38, 2.18, 41.39, 4326) AS "frame") \
                CROSS JOIN "idx_photos_location" \
                WHERE "xmin" <= MbrMaxX("frame") + 1e-12 AND "xmax" >= MbrMinX("frame") - 1e-12 \
                AND "ymin" <= MbrMaxY("frame") + 1e-12 AND "ymax" >= MbrMinY("frame") - 1e-12\
                ) AND "photos"."rowid" IS NOT NULL))
                GROUP BY SnapToGrid("photos"."location", 0.005)
                """
        )
    }

    private func clusters(in region: MKCoordinateRegion) throws -> [PhotoCluster] {
        try withDatabase { db in
            try Photo.clusters(in: .region(region), cell: region.cellSize).fetchAll(db)
        }
    }
}
