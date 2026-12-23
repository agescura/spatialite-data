import Dependencies
import Foundation
import MapKit
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to make a heat map, which needs SpatiaLite functions that \
    this package does not have.

    The map covers 600 photos with hexagons, and each one is darker the more photos were taken \
    inside. Use the picker to change the size of the hexagons: small ones show the exact places, \
    and big ones show the neighborhoods. The photos are always 600, because each one is in one \
    hexagon only.

    To accomplish this, `#sql` calls `ST_ConvexHull`, the area to cover, and `ST_HexagonalGrid`. \
    The functions that the package has are interpolated in the same query: `contains(_:)` finds \
    the photos of each hexagon, and `pointOnSurface()` is a place inside for the number. A column \
    with a wrong name does not compile, even here.
    """

@Table
struct Photo: Identifiable, Equatable {
    let id: Int
    var location: Geometry<SpatiaLiteQueries.Point>
}

extension Photo {
    static func createTable(_ db: Database) throws {
        try #sql(
            """
            CREATE TABLE "photos" (
                "id" INTEGER PRIMARY KEY NOT NULL
            )
            """
        )
        .execute(db)
        _ = try Photo.addGeometryColumn(\.location).fetchOne(db)
        try Photo.insert {
            for (index, location) in locations.enumerated() {
                Photo(id: index + 1, location: Geometry(location))
            }
        }
        .execute(db)
    }

    // The photos turn around each place, up to 450 meters away.
    private static var locations: [Coordinate] {
        let places = [
            (Coordinate(latitude: 41.3870, longitude: 2.1700), 90),
            (Coordinate(latitude: 41.3817, longitude: 2.1716), 60),
            (Coordinate(latitude: 41.3840, longitude: 2.1762), 80),
            (Coordinate(latitude: 41.3917, longitude: 2.1650), 70),
            (Coordinate(latitude: 41.4036, longitude: 2.1744), 160),
            (Coordinate(latitude: 41.4145, longitude: 2.1527), 140),
        ]
        return places.flatMap { place, count in
            (0..<count).map { index in
                let distance = 450 * ((Double(index) + 0.5) / Double(count)).squareRoot()
                let angle = Double(index) * 2.39996
                return Coordinate(
                    latitude: place.latitude + distance * sin(angle) / 111_000,
                    longitude: place.longitude + distance * cos(angle) / 83_500
                )
            }
        }
    }
}

@Selection
struct Hexagon: Identifiable, Equatable {
    let id: Int
    let boundary: Geometry<SpatiaLiteQueries.Polygon>
    let center: Geometry<SpatiaLiteQueries.Point>
    let photosCount: Int
}

extension Photo {
    // The SQL for hexagons with sides of 250 meters:
    //
    // WITH "grid" AS (
    //   SELECT ST_HexagonalGrid(ST_ConvexHull(
    //     CastToMultiPoint(ST_Collect(ST_Transform("photos"."location", 32631)))
    //   ), 250.0) AS "cells"
    //   FROM "photos"
    // ),
    // "numbers" AS (
    //   SELECT 1 AS "id"
    //   UNION ALL
    //   SELECT "id" + 1 FROM "numbers", "grid" WHERE "id" < ST_NumGeometries("cells")
    // ),
    // "hexagons" AS MATERIALIZED (
    //   SELECT "id", ST_Transform(ST_GeometryN("cells", "id"), 4326) AS "boundary"
    //   FROM "numbers", "grid"
    // )
    // SELECT
    //   "hexagons"."id",
    //   "hexagons"."boundary",
    //   ST_PointOnSurface("hexagons"."boundary"),
    //   count(*)
    // FROM "hexagons"
    // JOIN "photos" ON ST_Contains("hexagons"."boundary", "photos"."location") = 1
    // GROUP BY "hexagons"."id"
    static func hexagons(side meters: Double) -> SQLQueryExpression<Hexagon> {
        let photos = Photo.columns.location
            .transform(to: SRID.utm(around: Center.catalunya.coordinate))
            .collect()
        let boundary = #sql(
            """
            "hexagons"."boundary"
            """,
            as: Geometry<SpatiaLiteQueries.Polygon>.self
        )
        return #sql(
            """
            WITH "grid" AS (
              SELECT ST_HexagonalGrid(ST_ConvexHull(\(photos)), \(meters)) AS "cells"
              FROM \(Photo.self)
            ),
            "numbers" AS (
              SELECT 1 AS "id"
              UNION ALL
              SELECT "id" + 1 FROM "numbers", "grid" WHERE "id" < ST_NumGeometries("cells")
            ),
            "hexagons" AS MATERIALIZED (
              SELECT "id", ST_Transform(ST_GeometryN("cells", "id"), 4326) AS "boundary"
              FROM "numbers", "grid"
            )
            SELECT
              "hexagons"."id",
              \(boundary),
              \(boundary.pointOnSurface()),
              count(*)
            FROM "hexagons"
            JOIN \(Photo.self) ON \(boundary.contains(Photo.columns.location))
            GROUP BY "hexagons"."id"
            """,
            as: Hexagon.self
        )
    }
}

struct HexagonGridView: View {
    @State private var side = 250.0
    @FetchAll private var hexagons: [Hexagon]

    private var query: SQLQueryExpression<Hexagon> {
        Photo.hexagons(side: side)
    }

    private var maximum: Int {
        hexagons.map(\.photosCount).max() ?? 0
    }

    var body: some View {
        Form {
            Section {
                AboutView(readMe: readMe)
            }
            Section {
                Picker("Side of each hexagon", selection: $side) {
                    ForEach([150.0, 250, 500], id: \.self) { side in
                        Text("\(side.formatted()) m")
                    }
                }
            }
            Section {
                LabeledContent("Photos", value: "\(hexagons.map(\.photosCount).reduce(0, +))")
                LabeledContent("Hexagons with photos", value: "\(hexagons.count)")
                LabeledContent("Most photos in one", value: "\(maximum)")
                Map(initialPosition: .region(.photos), interactionModes: []) {
                    ForEach(hexagons) { hexagon in
                        MapPolygon(coordinates: hexagon.boundary.outerRing.coordinates)
                            .foregroundStyle(.red.opacity(opacity(of: hexagon)))
                            .stroke(.red.opacity(0.5), lineWidth: 1)
                    }
                    if side >= .smallestSideWithNumbers {
                        ForEach(hexagons) { hexagon in
                            Annotation("", coordinate: CLLocationCoordinate2D(hexagon.center.coordinates)) {
                                Text("\(hexagon.photosCount)")
                                    .font(.caption2.bold())
                            }
                        }
                    }
                }
                .frame(height: .mapHeight)
                .listRowInsets(EdgeInsets())
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Heat map")
        .task(id: query.query) { await queryChanged() }
    }

    private func opacity(of hexagon: Hexagon) -> Double {
        0.8 * Double(hexagon.photosCount) / Double(max(maximum, 1))
    }

    private func queryChanged() async {
        await withErrorReporting {
            _ = try await $hexagons.load(query, animation: .default)
        }
    }
}

extension Double {
    // The numbers do not fit in smaller hexagons.
    fileprivate static var smallestSideWithNumbers: Double {
        #if os(iOS) || os(macOS)
            250
        #else
            500
        #endif
    }
}

extension MKCoordinateRegion {
    fileprivate static let photos = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 41.398, longitude: 2.1645),
        span: MKCoordinateSpan(latitudeDelta: 0.054, longitudeDelta: 0.054)
    )
}

#Preview(
    traits: .dependencies {
        try $0.bootstrapDatabase()
    }
) {
    NavigationStack {
        HexagonGridView()
    }
}
