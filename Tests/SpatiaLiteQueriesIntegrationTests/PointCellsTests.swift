import GRDB
import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData
import Testing

@Table private struct Fountain: Identifiable {
    let id: Int
    var location: SpatialGeometry<Point, UTM31N>
}

private enum UTM31N: StoredReference, MetricReference {
    static let srid: SRID = 32631
}

@Suite struct PointCellsTests {
    private let database: any DatabaseWriter

    init() throws {
        var configuration = Configuration()
        configuration.installSpatiaLite()
        database = try DatabaseQueue(configuration: configuration)
        try database.write { db in
            try db.initializeSpatialMetadata(.wgs84)
            try db.execute(sql: "CREATE TABLE fountains (id INTEGER PRIMARY KEY NOT NULL)")
            _ = try Fountain.addGeometryColumn(\.location).fetchOne(db)
            try Fountain.insert {
                for id in 1...60 {
                    Fountain(id: id, location: SpatialGeometry(position(430_000 + id * 7_919 % 5_003, 4_580_000 + id * 104_729 % 4_999)))
                }
            }
            .execute(db)
        }
    }

    @Test func givesTheSameCellsAndTrianglesAsThePlainSQL() throws {
        try expectSameRows(
            Fountain.select {
                let points = $0.location.collect()
                return (
                    points.voronoiCells().transformToWGS84().wkt(),
                    points.delaunayTriangles().transformToWGS84().wkt()
                )
            },
            """
            SELECT
                AsText(ST_Transform(VoronojDiagram(ST_Collect(location), 0, 0), 4326)),
                AsText(ST_Transform(DelaunayTriangulation(ST_Collect(location)), 4326))
            FROM fountains
            """,
            in: database
        )
    }

    @Test func eachCellHasWhatIsCloserToItsPoint() throws {
        let (cells, fountains) = try database.read { db in
            try (
                Fountain.select { $0.location.collect().voronoiCells(margin: 100).asGeometry() }.fetchOne(db) ?? nil,
                Fountain.all.fetchAll(db)
            )
        }
        let parts = try #require(cells).parts
        #expect(parts.count == fountains.count)
        for cell in parts {
            let (inside, closest) = try database.read { db in
                let center = SQLQueryExpression<Spatial<Point, UTM31N, Nullable>>("\(cell.pointOnSurface())")
                return try (
                    Fountain.where { cell.contains($0.location) }.select(\.id).fetchAll(db),
                    Fountain.order { $0.location.distance(to: center) }.select(\.id).fetchOne(db)
                )
            }
            #expect(inside.count == 1)
            #expect(inside.first == closest)
        }
    }

    @Test(arguments: [
        (0, "POLYGON((0 0, 200 0, 200 100, 0 100, 0 0))"),
        (50, "POLYGON((-50 -50, 250 -50, 250 150, -50 150, -50 -50))"),
        (-50, "POLYGON((0 0, 200 0, 200 100, 0 100, 0 0))"),
    ] as [(Double, String)])
    func theMarginIsInMeters(margin: Double, extent: String) throws {
        #expect(try text(points("MULTIPOINT(0 0, 200 0, 100 100)").voronoiCells(margin: margin).extent()) == extent)
    }

    // Two of them make SpatiaLite crash: the ones with only one place.
    @Test(arguments: [
        ("MULTIPOINT(3 4)", nil, nil),
        ("MULTIPOINT(3 4, 3 4, 3 4)", nil, nil),
        ("MULTIPOINT(0 0, 10 0)", "MULTIPOLYGON(((5 -1, -1 -1, -1 1, 5 1, 5 -1)), ((5 1, 11 1, 11 -1, 5 -1, 5 1)))", nil),
        (
            "MULTIPOINT(0 0, 10 0, 0 10)",
            """
            MULTIPOLYGON(((11 11, 11 -1, 5 -1, 5 5, 11 11)), ((5 -1, -1 -1, -1 5, 5 5, 5 -1)), \
            ((-1 5, -1 11, 11 11, 5 5, -1 5)))
            """,
            "MULTIPOLYGON(((0 10, 0 0, 10 0, 0 10)))"
        ),
    ] as [(String, String?, String?)])
    func aFewPoints(points: String, cells: String?, triangles: String?) throws {
        let points = self.points(points)
        #expect(try text(points.voronoiCells(margin: 1)) == cells)
        #expect(try text(points.delaunayTriangles()) == triangles)
    }

    @Test func thereIsNothingWithoutPoints() throws {
        try database.write { try Fountain.delete().execute($0) }
        let (cells, triangles) = try #require(
            try database.read { db in
                try Fountain.select {
                    ($0.location.collect().voronoiCells().asGeometry(), $0.location.collect().delaunayTriangles().asGeometry())
                }
                .fetchOne(db)
            }
        )
        #expect(cells == nil)
        #expect(triangles == nil)
    }

    private func points(_ wkt: String) -> SQLQueryExpression<Spatial<MultiPoint, Projected, NotNull>> {
        SQLQueryExpression("GeomFromText(\(bind: wkt), 32631)")
    }

    private func text(_ geometry: some QueryExpression) throws -> String? {
        try database.read { try #sql("SELECT AsText(\(geometry))", as: String?.self).fetchOne($0) ?? nil }
    }
}

private func position(_ x: Int, _ y: Int) -> Coordinate {
    Coordinate(latitude: Double(y), longitude: Double(x))
}
