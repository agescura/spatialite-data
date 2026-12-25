import Dependencies
import Foundation
import MapKit
import SpatiaLiteMapKit
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates the difference between crossing, overlapping, being equal and being \
    disjoint.

    Use the picker to choose a shape, and the lists show the districts and the routes that have each \
    relationship with it. The bus line shares a part of Paral·lel, so they overlap, but it goes \
    through La Rambla, so they cross. Two areas never cross: the concert overlaps two districts. The \
    other Gràcia is drawn from another corner and in the other direction, but it is the same place.

    To accomplish this, `crosses(_:)`, `overlaps(_:)`, `isEqual(to:)` and `isDisjoint(from:)` compare \
    two geometries. `crossings(with:)` gives the points where two lines cross, and with \
    `exteriorRing()`, which is the edge of an area, the points where a route goes in or out. What \
    only touches, as two districts that are neighbours, is in none of the lists. On the map, the name \
    of each district is at its `pointOnSurface()`, which is always inside it.
    """

enum SampleShape: String, CaseIterable {
    case busLine = "A bus line"
    case concert = "A concert"
    case gracia = "The other Gràcia"
    case farAway = "A park far away"

    enum Outline {
        case line(Geometry<LineString>)
        case area(Geometry<SpatiaLiteQueries.Polygon>)
    }

    var outline: Outline {
        switch self {
        case .busLine:
            .line(
                Geometry([
                    Coordinate(latitude: 41.3750, longitude: 2.1600),
                    Coordinate(latitude: 41.3750, longitude: 2.1700),
                    Coordinate(latitude: 41.3830, longitude: 2.1800),
                ])
            )
        case .concert:
            .area(
                Geometry([
                    [
                        Coordinate(latitude: 41.3840, longitude: 2.1670),
                        Coordinate(latitude: 41.3840, longitude: 2.1740),
                        Coordinate(latitude: 41.3900, longitude: 2.1740),
                        Coordinate(latitude: 41.3900, longitude: 2.1670),
                        Coordinate(latitude: 41.3840, longitude: 2.1670),
                    ]
                ])
            )
        case .gracia:
            .area(
                Geometry([
                    [
                        Coordinate(latitude: 41.4100, longitude: 2.1400),
                        Coordinate(latitude: 41.4000, longitude: 2.1470),
                        Coordinate(latitude: 41.3965, longitude: 2.1580),
                        Coordinate(latitude: 41.4030, longitude: 2.1700),
                        Coordinate(latitude: 41.4145, longitude: 2.1580),
                        Coordinate(latitude: 41.4200, longitude: 2.1480),
                        Coordinate(latitude: 41.4100, longitude: 2.1400),
                    ]
                ])
            )
        case .farAway:
            .area(
                Geometry([
                    [
                        Coordinate(latitude: 41.4250, longitude: 2.1350),
                        Coordinate(latitude: 41.4250, longitude: 2.1420),
                        Coordinate(latitude: 41.4310, longitude: 2.1420),
                        Coordinate(latitude: 41.4310, longitude: 2.1350),
                        Coordinate(latitude: 41.4250, longitude: 2.1350),
                    ]
                ])
            )
        }
    }
}

@Selection
struct NamedDistrict: Identifiable, Equatable {
    let id: District.ID
    let name: String
    let boundary: Geometry<SpatiaLiteQueries.Polygon>
    let namePosition: Geometry<SpatiaLiteQueries.Point>?
}

extension District {
    // The SQL:
    //
    // SELECT "districts"."id" AS "id", "districts"."name" AS "name",
    //   "districts"."boundary" AS "boundary",
    //   ST_PointOnSurface("districts"."boundary") AS "namePosition"
    // FROM "districts"
    // ORDER BY "districts"."id"
    static var named: Select<NamedDistrict, District, ()> {
        District
            .order(by: \.id)
            .select {
                NamedDistrict.Columns(
                    id: $0.id,
                    name: $0.name,
                    boundary: $0.boundary,
                    namePosition: $0.boundary.pointOnSurface().asGeometry()
                )
            }
    }
}

@Selection
struct ShapeRelation: Equatable {
    let name: String
    let crosses: Bool
    let overlaps: Bool
    let isEqual: Bool
    let isDisjoint: Bool
}

extension District {
    // The SQL, where `shape` is the geometry:
    //
    // SELECT "districts"."name" AS "name",
    //   ST_Crosses(shape, "districts"."boundary") = 1 AS "crosses",
    //   ST_Overlaps(shape, "districts"."boundary") = 1 AS "overlaps",
    //   ST_Equals(shape, "districts"."boundary") = 1 AS "isEqual",
    //   ST_Disjoint(shape, "districts"."boundary") = 1 AS "isDisjoint"
    // FROM "districts"
    // ORDER BY "districts"."id"
    static func relations<Shape: GeometryShape>(
        with shape: Geometry<Shape>
    ) -> Select<ShapeRelation, District, ()> {
        District
            .order(by: \.id)
            .select {
                ShapeRelation.Columns(
                    name: $0.name,
                    crosses: shape.crosses($0.boundary),
                    overlaps: shape.overlaps($0.boundary),
                    isEqual: shape.isEqual(to: $0.boundary),
                    isDisjoint: shape.isDisjoint(from: $0.boundary)
                )
            }
    }
}

extension Route {
    static func relations<Shape: GeometryShape>(
        with shape: Geometry<Shape>
    ) -> Select<ShapeRelation, Route, ()> {
        Route
            .order(by: \.id)
            .select {
                ShapeRelation.Columns(
                    name: $0.name,
                    crosses: shape.crosses($0.path),
                    overlaps: shape.overlaps($0.path),
                    isEqual: shape.isEqual(to: $0.path),
                    isDisjoint: shape.isDisjoint(from: $0.path)
                )
            }
    }

    // The SQL, where `line` is the bus line, or ST_ExteriorRing of an area:
    //
    // SELECT CastToMultiPoint(ST_CollectionExtract(ST_Intersection("routes"."path", line), 1))
    // FROM "routes"
    // ORDER BY "routes"."id"
    static func crossings<Line: QueryExpression>(
        with line: Line
    ) -> Select<Geometry<MultiPoint>?, Route, ()>
    where Line.QueryValue: SpatialValue, Line.QueryValue.Shape: Lineal, Line.QueryValue.Reference == WGS84 {
        Route
            .order(by: \.id)
            .select { $0.path.crossings(with: line).asGeometry() }
    }
}

struct ShapeRelations: FetchKeyRequest {
    struct Value: Equatable, Sendable {
        var districts: [ShapeRelation] = []
        var routes: [ShapeRelation] = []
        var crossings: [Geometry<SpatiaLiteQueries.Point>] = []
    }

    var shape = SampleShape.busLine

    func fetch(_ db: Database) throws -> Value {
        switch shape.outline {
        case .line(let line):
            try Value(
                districts: District.relations(with: line).fetchAll(db),
                routes: Route.relations(with: line).fetchAll(db),
                crossings: Route.crossings(with: line).fetchAll(db).flatMap { $0?.parts ?? [] }
            )
        case .area(let area):
            try Value(
                districts: District.relations(with: area).fetchAll(db),
                routes: Route.relations(with: area).fetchAll(db),
                crossings: Route.crossings(with: area.exteriorRing()).fetchAll(db).flatMap { $0?.parts ?? [] }
            )
        }
    }
}

struct CrossingsView: View {
    @State private var request = ShapeRelations()
    @FetchAll(District.named) private var districts
    @FetchAll(Route.order(by: \.id)) private var routes
    @Fetch(ShapeRelations()) private var relations = ShapeRelations.Value()

    var body: some View {
        Form {
            Section {
                AboutView(readMe: readMe)
            }
            Section {
                Picker("Shape", selection: $request.shape) {
                    ForEach(SampleShape.allCases, id: \.self) { shape in
                        Text(shape.rawValue)
                    }
                }
                map
            }
            section("Crosses", \.crosses)
            section("Overlaps", \.overlaps)
            section("Is equal to", \.isEqual)
            section("Is disjoint from", \.isDisjoint)
        }
        .formStyle(.grouped)
        .navigationTitle("More relationships")
        .task(id: request) { await requestChanged() }
    }

    private var map: some View {
        Map(initialPosition: .region(.barcelona), interactionModes: []) {
            ForEach(districts) { district in
                MapPolygon(district.boundary)
                    .foregroundStyle(.gray.opacity(0.2))
                    .stroke(.gray, lineWidth: 1)
            }
            ForEach(routes) { route in
                MapPolyline(route.path)
                    .stroke(.blue, lineWidth: 3)
            }
            switch request.shape.outline {
            case .line(let line):
                MapPolyline(line)
                    .stroke(.orange, lineWidth: 5)
            case .area(let area):
                MapPolygon(area)
                    .foregroundStyle(.orange.opacity(0.3))
                    .stroke(.orange, lineWidth: 2)
            }
            ForEach(districts) { district in
                if let position = district.namePosition {
                    Annotation("", coordinate: CLLocationCoordinate2D(position.coordinates)) {
                        Text(district.name)
                            .font(.caption2.bold())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            ForEach(relations.crossings, id: \.self) { point in
                Annotation("", coordinate: CLLocationCoordinate2D(point.coordinates)) {
                    Circle()
                        .fill(.red)
                        .stroke(.white, lineWidth: 1)
                        .frame(width: 10, height: 10)
                }
            }
        }
        .frame(height: .mapHeight)
        .listRowInsets(EdgeInsets())
    }

    private func section(_ title: String, _ relation: KeyPath<ShapeRelation, Bool>) -> some View {
        Section(title) {
            let names = (relations.districts + relations.routes).filter { $0[keyPath: relation] }.map(\.name)
            if names.isEmpty {
                Text("None")
                    .foregroundStyle(.secondary)
            }
            ForEach(names, id: \.self) { name in
                Text(name)
            }
        }
    }

    private func requestChanged() async {
        await withErrorReporting {
            _ = try await $relations.load(request, animation: .default)
        }
    }
}

#Preview(
    traits: .dependencies {
        try $0.bootstrapDatabase()
    }
) {
    NavigationStack {
        CrossingsView()
    }
}
