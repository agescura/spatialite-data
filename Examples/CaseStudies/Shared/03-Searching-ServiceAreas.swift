import Dependencies
import Foundation
import MapKit
import SpatiaLiteMapKit
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to divide a map between some places, so that each part has \
    everything that is closer to its place than to the others.

    From anywhere inside an area, its place is the closest one. The list starts with the biggest \
    area: its place is the one that serves the most land alone, so a new place would help most \
    there. Use the picker to see the triangles instead, which join the places that are neighbours.

    To accomplish this, `collect()` joins the places in one geometry, `voronoiCells(margin:)` \
    divides the space around them, and `delaunayTriangles()` makes the triangles. All of it needs \
    meters, so `transform(to:)` projects the places first. The areas do not say which place they \
    belong to, so another query asks with `contains(_:)`. The distances are in a straight line, \
    and not along the streets.
    """

@Selection
struct DividedMap: Equatable {
    var cells: Geometry<Surface>?
    var triangles: Geometry<Surface>?
}

struct ServiceArea: Identifiable, Equatable {
    let place: Place
    let boundary: Geometry<SpatiaLiteQueries.Polygon>
    let squareMeters: Double

    var id: Place.ID { place.id }
}

extension Place {
    // The SQL for a margin of 1,000 meters, where `points` is
    // CastToMultiPoint(ST_Collect(ST_Transform("places"."location", 32631))), and `side` is the longest
    // side of the rectangle around "g1", max(MbrMaxX("g1") - MbrMinX("g1"), MbrMaxY("g1") - MbrMinY("g1")):
    //
    // SELECT ST_Transform((SELECT CASE WHEN side > 0 THEN VoronojDiagram("g1", 0, 100000.0 / side) END
    //     FROM (SELECT points AS "g1")), 4326) AS "cells",
    //   ST_Transform(DelaunayTriangulation(points), 4326) AS "triangles"
    // FROM "places"
    static func dividedMap(margin: Double) -> Select<DividedMap, Place, ()> {
        let zone = SRID.utm(around: Center.catalunya.coordinate)
        return Place.select {
            let places = $0.location.transform(to: zone).collect()
            return DividedMap.Columns(
                cells: places.voronoiCells(margin: margin).transformToWGS84().asGeometry(),
                triangles: places.delaunayTriangles().transformToWGS84().asGeometry()
            )
        }
    }
}

struct ServiceAreas: FetchKeyRequest {
    struct Value: Equatable, Sendable {
        var areas: [ServiceArea] = []
        var triangles: [Geometry<SpatiaLiteQueries.Polygon>] = []
    }

    var margin = 1_000.0

    func fetch(_ db: Database) throws -> Value {
        let zone = SRID.utm(around: Center.catalunya.coordinate)
        let map = try Place.dividedMap(margin: margin).fetchOne(db)
        let areas = try (map?.cells?.parts ?? []).compactMap { cell in
            try Place
                .where { cell.contains($0.location) }
                .select { ($0, cell.transform(to: zone).area()) }
                .fetchOne(db)
                .map { ServiceArea(place: $0, boundary: cell, squareMeters: $1 ?? 0) }
        }
        return Value(
            areas: areas.sorted { $0.squareMeters > $1.squareMeters },
            triangles: map?.triangles?.parts ?? []
        )
    }
}

struct ServiceAreasView: View {
    enum Division: String, CaseIterable {
        case areas = "The areas"
        case triangles = "The triangles"
    }

    @State private var division = Division.areas
    @Fetch(ServiceAreas()) private var divided = ServiceAreas.Value()

    var body: some View {
        Form {
            Section {
                AboutView(readMe: readMe)
            }
            Section {
                Picker("Show", selection: $division) {
                    ForEach(Division.allCases, id: \.self) { division in
                        Text(division.rawValue)
                    }
                }
                Map(initialPosition: .region(.places), interactionModes: []) {
                    switch division {
                    case .areas:
                        ForEach(divided.areas) { area in
                            MapPolygon(area.boundary)
                                .foregroundStyle(color(of: area).opacity(0.3))
                                .stroke(color(of: area), lineWidth: 1)
                        }
                    case .triangles:
                        ForEach(divided.triangles, id: \.self) { triangle in
                            MapPolygon(triangle)
                                .foregroundStyle(.blue.opacity(0.1))
                                .stroke(.blue, lineWidth: 1)
                        }
                    }
                    ForEach(divided.areas) { area in
                        Annotation("", coordinate: CLLocationCoordinate2D(area.place.location.coordinates)) {
                            Circle()
                                .fill(color(of: area))
                                .stroke(.white, lineWidth: 1)
                                .frame(width: 10, height: 10)
                        }
                    }
                }
                .frame(height: .mapHeight)
                .listRowInsets(EdgeInsets())
            }
            Section("From the biggest area") {
                ForEach(divided.areas) { area in
                    LabeledContent {
                        Text(hectares(area.squareMeters))
                    } label: {
                        Label {
                            Text(area.place.name)
                        } icon: {
                            Image(systemName: "circle.fill")
                                .foregroundStyle(color(of: area))
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Service areas")
    }

    private func color(of area: ServiceArea) -> Color {
        let colors: [Color] = [.red, .blue, .green, .orange, .purple, .teal, .brown, .pink]
        return colors[area.id % colors.count]
    }

    private func hectares(_ squareMeters: Double) -> String {
        "\((squareMeters / 10_000).formatted(.number.precision(.fractionLength(0)))) ha"
    }
}

extension MKCoordinateRegion {
    fileprivate static let places = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 41.3966, longitude: 2.176),
        span: MKCoordinateSpan(latitudeDelta: 0.054, longitudeDelta: 0.054)
    )
}

#Preview(
    traits: .dependencies {
        try $0.bootstrapDatabase()
    }
) {
    NavigationStack {
        ServiceAreasView()
    }
}
