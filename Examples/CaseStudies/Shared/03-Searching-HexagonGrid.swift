import Dependencies
import Foundation
import MapKit
import SpatiaLiteMapKit
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to make a heat map.

    The map covers 600 photos with hexagons, and each one is darker the more photos were taken \
    inside. Use the picker to change the size of the hexagons: small ones show the exact places, \
    and big ones show the neighborhoods. The photos are always 600, because each one is in one \
    hexagon only.

    To accomplish this, `hexagon(side:)` gives the hexagon where each photo is, and the query \
    groups the photos by it. The hexagons have the same size in meters, so `transform(to:)` \
    projects the photos first, and `transformToWGS84()` brings the hexagons back to the map. \
    `centroid()` is the place for the number.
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
    let id: Photo.ID
    let boundary: Geometry<SpatiaLiteQueries.Polygon>?
    let center: Geometry<SpatiaLiteQueries.Point>?
    let photosCount: Int
}

extension Photo {
    // The SQL for hexagons with sides of 250 meters, where 'hexagon' is the one of each photo:
    //
    // SELECT coalesce(min("photos"."id"), 0) AS "id", ST_Transform(hexagon, 4326) AS "boundary",
    //   ST_Centroid(ST_Transform(hexagon, 4326)) AS "center", count("photos"."id") AS "photosCount"
    // FROM "photos"
    // GROUP BY hexagon
    static func hexagons(side meters: Double) -> Select<Hexagon, Photo, ()> {
        let zone = SRID.utm(around: Center.catalunya.coordinate)
        return Photo
            .group { $0.location.transform(to: zone).hexagon(side: meters) }
            .select {
                let boundary = $0.location.transform(to: zone).hexagon(side: meters).transformToWGS84()
                return Hexagon.Columns(
                    id: $0.id.min() ?? 0,
                    boundary: boundary.asGeometry(),
                    center: boundary.centroid().asGeometry(),
                    photosCount: $0.count()
                )
            }
    }
}

struct HexagonGridView: View {
    @State private var side = 250.0
    @FetchAll private var hexagons: [Hexagon]

    private var query: Select<Hexagon, Photo, ()> {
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
                        if let boundary = hexagon.boundary {
                            MapPolygon(boundary)
                                .foregroundStyle(.red.opacity(opacity(of: hexagon)))
                                .stroke(.red.opacity(0.5), lineWidth: 1)
                        }
                    }
                    if side >= .smallestSideWithNumbers {
                        ForEach(hexagons) { hexagon in
                            if let center = hexagon.center {
                                Annotation("", coordinate: CLLocationCoordinate2D(center.coordinates)) {
                                    Text("\(hexagon.photosCount)")
                                        .font(.caption2.bold())
                                }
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
