import Dependencies
import MapKit
import SpatiaLiteData
import SpatiaLiteMapKit
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to show many points on a map: one circle for each group, with \
    the number of photos in it.

    Tap a circle to go closer, and it divides into smaller groups. The buttons change the zoom too. \
    On iPhone, iPad, Mac and Vision Pro you can also move the map.

    To accomplish this, `gridCell(degrees:)` gives the cell of each photo in a grid that covers the \
    world, and `group(by:)` makes one row of all the photos in the same cell. The circle is at \
    their `collect().centroid()`. The database reads only the photos that the map shows, and the \
    map draws a few circles instead of 600 photos. The cells become half as big when the map shows \
    half as much, so they stay the same while you move the map.
    """

@Selection
struct PhotoCluster: Identifiable, Equatable {
    let id: Photo.ID
    let count: Int
    let center: Geometry<SpatiaLiteQueries.Point>?
}

extension Photo {
    // The SQL for a map between 41.38 and 41.39 degrees north, and 2.16 and 2.18 degrees east, with
    // cells of 0.005 degrees:
    //
    // SELECT coalesce(min("photos"."id"), 0) AS "id", count("photos"."id") AS "count",
    //   ST_Centroid(CastToMultiPoint(ST_Collect("photos"."location"))) AS "center"
    // FROM "photos"
    // WHERE (("photos"."rowid" IN (
    //   SELECT "pkid" FROM (SELECT BuildMbr(2.16, 41.38, 2.18, 41.39, 4326) AS "frame")
    //   CROSS JOIN "idx_photos_location"
    //   WHERE "xmin" <= MbrMaxX("frame") + 1e-12 AND "xmax" >= MbrMinX("frame") - 1e-12
    //   AND "ymin" <= MbrMaxY("frame") + 1e-12 AND "ymax" >= MbrMinY("frame") - 1e-12
    // ) AND "photos"."rowid" IS NOT NULL))
    // GROUP BY SnapToGrid("photos"."location", 0.005)
    static func clusters(
        in frame: SearchFrame,
        cell degrees: Double
    ) -> Select<PhotoCluster, Photo, ()> {
        Photo
            .where { $0.location.spatialIndexIntersects(frame) }
            .group { $0.location.gridCell(degrees: degrees) }
            .select {
                PhotoCluster.Columns(
                    id: $0.id.min() ?? 0,
                    count: $0.count(),
                    center: $0.location.collect().centroid().asGeometry()
                )
            }
    }
}

extension MKCoordinateRegion {
    /// Some five cells fit in the width of the map.
    var cellSize: Double {
        360 / exp2((log2(360 / span.longitudeDelta) + 2.5).rounded())
    }

    func zoomed(by factor: Double) -> MKCoordinateRegion {
        MKCoordinateRegion(
            center: center,
            span: MKCoordinateSpan(
                latitudeDelta: span.latitudeDelta / factor,
                longitudeDelta: span.longitudeDelta / factor
            )
        )
    }
}

struct ClustersView: View {
    @State private var position = MapCameraPosition.region(.barcelona)
    @State private var region = MKCoordinateRegion.barcelona
    @FetchAll private var clusters: [PhotoCluster]

    private var interactionModes: MapInteractionModes {
        #if os(tvOS) || os(watchOS)
            []
        #else
            .all
        #endif
    }

    private var query: Select<PhotoCluster, Photo, ()> {
        Photo.clusters(in: .region(region), cell: region.cellSize)
    }

    var body: some View {
        Form {
            Section {
                AboutView(readMe: readMe)
            }
            Section {
                Map(position: $position, interactionModes: interactionModes) {
                    ForEach(clusters) { cluster in
                        if let center = cluster.center {
                            Annotation("", coordinate: CLLocationCoordinate2D(center.coordinates)) {
                                circle(cluster)
                            }
                        }
                    }
                }
                .onMapCameraChange { region = $0.region }
                .frame(height: .mapHeight)
                .listRowInsets(EdgeInsets())
                Button("Zoom in", systemImage: "plus.magnifyingglass") {
                    move(to: region.zoomed(by: 2))
                }
                Button("Zoom out", systemImage: "minus.magnifyingglass") {
                    move(to: region.zoomed(by: 0.5))
                }
            } footer: {
                Text("\(clusters.map(\.count).reduce(0, +)) photos in \(clusters.count) groups")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Groups on a map")
        .task(id: query.query) { await queryChanged() }
    }

    private func circle(_ cluster: PhotoCluster) -> some View {
        Button {
            guard let center = cluster.center else { return }
            var closer = region.zoomed(by: 2)
            closer.center = CLLocationCoordinate2D(center.coordinates)
            move(to: closer)
        } label: {
            Text("\(cluster.count)")
                .font(.caption.bold())
                .foregroundStyle(.white)
                .frame(minWidth: 30, minHeight: 30)
                .background(.blue, in: .circle)
        }
        .buttonStyle(.plain)
    }

    private func move(to region: MKCoordinateRegion) {
        withAnimation { position = .region(region) }
    }

    private func queryChanged() async {
        await withErrorReporting {
            _ = try await $clusters.load(query, animation: .default)
        }
    }
}

#Preview(
    traits: .dependencies {
        try $0.bootstrapDatabase()
    }
) {
    NavigationStack {
        ClustersView()
    }
}
