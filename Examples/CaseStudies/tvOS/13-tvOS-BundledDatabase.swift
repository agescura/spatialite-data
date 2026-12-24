#if os(tvOS)
    import Dependencies
    import Foundation
    import MapKit
    import SpatiaLiteData
    import SpatiaLiteMapKit
    import SpatiaLiteQueries
    import SQLiteData
    import SwiftUI

    private let readMe = """
        This case study demonstrates how to put a finished spatial database inside the app, and only \
        read it. tvOS can delete the files that an app saves, but not the ones that come with it.

        Use the pickers to choose a place and a radius. The map shows the drinking fountains around \
        it, out of 1,600 that are made up. Nothing is downloaded, and nothing is created the first \
        time you open the app.

        To accomplish this, `DatabaseGenerator` makes the file on the Mac, with its spatial index. The \
        configuration of the connection is read-only and installs SpatiaLite, and there are no \
        migrations. `isWithin(meters:of:)` works like in any other database. The file has only the \
        reference systems of WGS 84: with all of them, it would weigh 6 MB more.
        """

    @Table
    struct Fountain: Identifiable, Equatable {
        let id: Int
        var location: Geometry<SpatiaLiteQueries.Point>
    }

    @Selection
    struct NearbyFountain: Identifiable, Equatable {
        let id: Int
        let location: Geometry<SpatiaLiteQueries.Point>
        let distance: Double
    }

    extension Fountain {
        // The SQL from Plaça de Catalunya with a radius of 500 meters:
        //
        // SELECT "fountains"."id" AS "id", "fountains"."location" AS "location",
        //   ST_Distance("fountains"."location", MakePoint(2.17, 41.387, 4326), 1) AS "distance"
        // FROM "fountains"
        // WHERE ((("fountains"."rowid" IN (
        //   SELECT "pkid" FROM (SELECT BuildCircleMbr(2.17, 41.387, 0.006027031974909526, 4326) AS "frame")
        //   CROSS JOIN "idx_fountains_location"
        //   WHERE "xmin" <= MbrMaxX("frame") + 1e-12 AND "xmax" >= MbrMinX("frame") - 1e-12
        //   AND "ymin" <= MbrMaxY("frame") + 1e-12 AND "ymax" >= MbrMinY("frame") - 1e-12
        // ) AND "fountains"."rowid" IS NOT NULL)) AND (
        //   PtDistWithin("fountains"."location", MakePoint(2.17, 41.387, 4326), 500.0, 1)
        // ))
        // ORDER BY ST_Distance("fountains"."location", MakePoint(2.17, 41.387, 4326), 1)
        static func nearby(
            _ center: Coordinate,
            meters: Double
        ) -> Select<NearbyFountain, Fountain, ()> {
            let point = Geometry<SpatiaLiteQueries.Point>(center)
            return
                Fountain
                .where { $0.location.isWithin(meters: meters, of: center) }
                .order { $0.location.distance(to: point) }
                .select {
                    NearbyFountain.Columns(
                        id: $0.id,
                        location: $0.location,
                        distance: $0.location.distance(to: point)
                    )
                }
        }
    }

    extension DatabaseQueue {
        /// The database that comes with the app.
        static func fountains() throws -> DatabaseQueue {
            guard let file = Bundle.main.url(forResource: "Fountains", withExtension: "db")
            else { throw CocoaError(.fileNoSuchFile) }
            var configuration = Configuration()
            configuration.readonly = true
            configuration.installSpatiaLite()
            return try DatabaseQueue(path: file.path(), configuration: configuration)
        }
    }

    @Observable
    final class BundledDatabaseModel {
        var center = Center.catalunya
        var meters = 500.0

        @ObservationIgnored @FetchAll var fountains: [NearbyFountain]
        @ObservationIgnored private var database: DatabaseQueue?

        var query: Select<NearbyFountain, Fountain, ()> {
            Fountain.nearby(center.coordinate, meters: meters)
        }

        func queryChanged() async {
            await withErrorReporting {
                let database = try database ?? .fountains()
                self.database = database
                _ = try await $fountains.load(query, database: database, animation: .default)
            }
        }
    }

    struct BundledDatabaseView: View {
        @State private var model = BundledDatabaseModel()

        var body: some View {
            HStack {
                Form {
                    Section {
                        AboutView(readMe: readMe)
                    }
                    Section {
                        Picker("Around", selection: $model.center) {
                            ForEach(Center.allCases, id: \.self) { center in
                                Text(center.rawValue)
                            }
                        }
                        Picker("Radius", selection: $model.meters) {
                            ForEach([250.0, 500, 1_000], id: \.self) { meters in
                                Text("\(Int(meters)) m")
                            }
                        }
                    } footer: {
                        if let closest = model.fountains.first {
                            Text(
                                """
                                \(model.fountains.count) fountains. The closest one is \
                                \(Int(closest.distance.rounded())) m away.
                                """
                            )
                        }
                    }
                }
                Map(position: .constant(.region(region)), interactionModes: []) {
                    MapCircle(
                        center: CLLocationCoordinate2D(model.center.coordinate),
                        radius: model.meters
                    )
                    .foregroundStyle(.blue.opacity(0.15))
                    ForEach(model.fountains) { fountain in
                        Annotation(
                            "", coordinate: CLLocationCoordinate2D(fountain.location.coordinates)
                        ) {
                            Image(systemName: "drop.fill")
                                .foregroundStyle(.blue)
                        }
                    }
                }
                .clipShape(.rect(cornerRadius: 24))
            }
            .navigationTitle("A database inside the app")
            .task(id: model.query.query) { await model.queryChanged() }
        }

        private var region: MKCoordinateRegion {
            MKCoordinateRegion(
                center: CLLocationCoordinate2D(model.center.coordinate),
                latitudinalMeters: model.meters * 2.4,
                longitudinalMeters: model.meters * 2.4
            )
        }
    }

    #Preview {
        NavigationStack {
            BundledDatabaseView()
        }
    }
#endif
