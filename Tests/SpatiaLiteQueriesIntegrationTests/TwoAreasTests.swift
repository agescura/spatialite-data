import GRDB
import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData
import Testing

@Table private struct Park: Identifiable, Equatable {
    let id: Int
    var before: Geometry<Polygon>
    var after: Geometry<Polygon>?
}

@Table private struct Roof: Identifiable, Equatable {
    let id: Int
    var outline: Geometry<PolygonZ>
}

@Suite struct TwoAreasTests {
    private let database: any DatabaseWriter

    init() throws {
        var configuration = Configuration()
        configuration.installSpatiaLite()
        database = try DatabaseQueue(configuration: configuration)
        try database.write { db in
            try db.initializeSpatialMetadata(.wgs84)
            try db.execute(sql: "CREATE TABLE parks (id INTEGER PRIMARY KEY); CREATE TABLE roofs (id INTEGER PRIMARY KEY)")
            _ = try Park.addGeometryColumn(\.before).fetchOne(db)
            _ = try Park.addGeometryColumn(\.after).fetchOne(db)
            _ = try Roof.addGeometryColumn(\.outline).fetchOne(db)
            try Park.insert {
                Park(id: 1, before: square(at: 0), after: square(at: 1)) // half of each one is in the other
                Park(id: 2, before: square(at: 0), after: square(at: 2)) // they have an edge in common
                Park(id: 3, before: square(at: 0), after: square(at: 5)) // they are apart
                Park(id: 4, before: square(at: 0), after: square(at: 0))
                Park(id: 5, before: square(at: 0), after: nil)
                // The edges cross, as a bow tie.
                Park(id: 6, before: square(at: 0), after: Geometry([[(0, 0), (2, 2), (0, 2), (2, 0)].map(position)]))
            }
            .execute(db)
            try Roof.insert {
                Roof(id: 1, outline: Geometry(square(at: 1).coordinates.map { $0.map { ElevatedCoordinate($0, elevation: 9) } }))
            }
            .execute(db)
        }
    }

    @Test func joinsAndComparesTwoAreas() throws {
        try expectSameRows(
            Park.order(by: \.id).select { ($0.before.union($0.after).wkt(), $0.before.symmetricDifference($0.after).wkt()) },
            "SELECT AsText(ST_Union(before, after)), AsText(ST_SymDifference(before, after)) FROM parks ORDER BY id",
            in: database
        )
        let results = try database.read { db in
            try Park.order(by: \.id)
                .select {
                    ($0.before.union($0.after).asGeometry(), $0.before.symmetricDifference($0.after).asGeometry())
                }
                .fetchAll(db)
        }
        // The area of each one, in square degrees, does not need SpatiaLite.
        #expect(results.map { $0.0.map(squareDegrees) } == [6, 8, 8, 4, nil, nil])
        #expect(results.map { $0.1.map(squareDegrees) } == [4, 8, 8, nil, nil, nil])
        #expect(results.map { $0.0?.parts.count } == [1, 1, 2, 1, nil, nil])
    }

    @Test func theResultHasNoElevation() throws {
        let flat = square(at: 0)
        let results = try database.read { db in
            try Roof.select {
                (
                    $0.outline.union(flat).asGeometry(), flat.union($0.outline).asGeometry(),
                    $0.outline.symmetricDifference(flat).asGeometry(), flat.symmetricDifference($0.outline).asGeometry()
                )
            }
            .fetchOne(db)
        }
        let areas = try #require(results)
        #expect([areas.0, areas.1, areas.2, areas.3].map { $0.map(squareDegrees) } == [6, 6, 4, 4])
    }
}

private func position(_ x: Double, _ y: Double) -> Coordinate {
    Coordinate(latitude: y, longitude: x)
}

/// A square of 2 degrees, farther to the east.
private func square(at x: Double) -> Geometry<Polygon> {
    Geometry([[(x, 0), (x + 2, 0), (x + 2, 2), (x, 2)].map(position)])
}

private func squareDegrees(_ area: Geometry<Surface>) -> Double {
    area.coordinates.joined().reduce(0) { total, ring in
        total + abs(zip(ring, ring.dropFirst()).reduce(0) { $0 + $1.0.longitude * $1.1.latitude - $1.1.longitude * $1.0.latitude }) / 2
    }
}
