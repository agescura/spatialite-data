import GRDB
import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData
import Testing

@Table private struct Fountain: Identifiable {
    let id: Int
    var location: Geometry<Point>
}

@Table private struct Route: Identifiable {
    let id: Int
    var path: Geometry<LineString>
}

@Suite struct SectionTests {
    private let database: any DatabaseWriter
    private let center = Geometry<Point>(Coordinate(latitude: 41.387, longitude: 2.17))
    private let plainCenter = "MakePoint(2.17, 41.387, 4326)"

    init() throws {
        var configuration = Configuration()
        configuration.installSpatiaLite()
        database = try DatabaseQueue(configuration: configuration)
        try database.write { db in
            try db.initializeSpatialMetadata(.wgs84)
            try db.execute(sql: "CREATE TABLE fountains (id INTEGER PRIMARY KEY NOT NULL)")
            try db.execute(sql: "CREATE TABLE routes (id INTEGER PRIMARY KEY NOT NULL)")
            _ = try Fountain.addGeometryColumn(\.location).fetchOne(db)
            _ = try Route.addGeometryColumn(\.path).fetchOne(db)
            try Fountain.insert {
                // The meters from the center are about 1,110, 0, 111, 11,100, 4,200, 222 and 830.
                Fountain(id: 1, location: Geometry(Coordinate(latitude: 41.397, longitude: 2.17)))
                Fountain(id: 2, location: center)
                Fountain(id: 3, location: Geometry(Coordinate(latitude: 41.386, longitude: 2.17)))
                Fountain(id: 4, location: Geometry(Coordinate(latitude: 41.287, longitude: 2.17)))
                Fountain(id: 5, location: Geometry(Coordinate(latitude: 41.387, longitude: 2.22)))
                Fountain(id: 6, location: Geometry(Coordinate(latitude: 41.389, longitude: 2.17)))
                Fountain(id: 7, location: Geometry(Coordinate(latitude: 41.387, longitude: 2.16)))
            }
            .execute(db)
            try Route.insert {
                Route(id: 1, path: Geometry([center.coordinates, Coordinate(latitude: 41.397, longitude: 2.17)]))
                Route(id: 2, path: Geometry([center.coordinates, Coordinate(latitude: 41.387, longitude: 2.3)]))
                Route(id: 3, path: Geometry([center.coordinates, Coordinate(latitude: 41.387, longitude: 2.16)]))
            }
            .execute(db)
        }
    }

    @Test func groupsTheRowsByTheirDistance() throws {
        let sections = try database.read { db in
            try Fountain
                .order { $0.location.distance(to: center) }
                .fetchAll(db, sectionBy: {
                    $0.location.distance(to: center).roundedUp(to: [250, 1_000, 5_000]).asc(nulls: .last)
                })
        }
        let plainRows = try database.read { db in
            try Row.fetchAll(db, sql: """
                SELECT id, CASE WHEN meters <= 250 THEN 250.0 WHEN meters <= 1000 THEN 1000.0 WHEN meters <= 5000 THEN 5000.0 END
                FROM (SELECT id, ST_Distance(location, \(plainCenter), 1) AS meters FROM fountains) ORDER BY meters
                """)
        }

        #expect(sections.map(\.name) == [250, 1_000, 5_000, nil])
        #expect(sections.map { $0.map(\.id) } == [[2, 3, 6], [7], [1, 5], [4]])
        #expect(sections.flatMap { section in section.map { [$0.id.databaseValue, section.name.databaseValue] } }
            == plainRows.map { Array($0.databaseValues) })
    }

    @Test func anyMeasureCanBeRoundedUp() throws {
        try expectSameRows(
            Route.order(by: \.id).select {
                (
                    $0.path.length().roundedUp(to: [1_000, 5_000]),
                    $0.path.transform(to: SRID.utm(around: center.coordinates)).length().roundedUp(to: [5_000, 1_000])
                )
            },
            """
            SELECT
                CASE WHEN ST_Length(path, 1) <= 1000 THEN 1000.0 WHEN ST_Length(path, 1) <= 5000 THEN 5000.0 END,
                CASE WHEN ST_Length(path, 1) <= 1000 THEN 1000.0 WHEN ST_Length(path, 1) <= 5000 THEN 5000.0 END
            FROM routes ORDER BY id
            """,
            in: database
        )
        let total = try database.read { try Route.select { $0.path.length().sum().roundedUp(to: [1_000, 15_000]) }.fetchOne($0) }
        #expect(total == 15_000)
    }

    @Test func groupsThePointsByTheCellsOfAGrid() throws {
        try expectSameRows(
            Fountain
                .group { $0.location.gridCell(degrees: 0.018) }
                .order { $0.id.min() }
                .select {
                    (
                        $0.id.min(), $0.count(),
                        $0.location.gridCell(degrees: 0.018).wkt(), $0.location.collect().centroid().wkt()
                    )
                },
            """
            SELECT min(id), count(*),
                'POINT(' || printf('%!.6g', round(x / 0.018) * 0.018) || ' ' || printf('%!.6g', round(y / 0.018) * 0.018) || ')',
                AsText(MakePoint(avg(x), avg(y)))
            FROM (SELECT id, ST_X(location) AS x, ST_Y(location) AS y FROM fountains)
            GROUP BY round(x / 0.018), round(y / 0.018) ORDER BY min(id)
            """,
            in: database
        )
        let utm = SRID.utm(around: center.coordinates)
        try expectSameRows(
            Fountain
                .group { $0.location.transform(to: utm).gridCell(meters: 1_000) }
                .order { $0.id.min() }
                .select { ($0.id.min(), $0.count()) },
            """
            SELECT min(id), count(*) FROM (SELECT id, ST_Transform(location, 32631) AS g FROM fountains)
            GROUP BY round(ST_X(g) / 1000), round(ST_Y(g) / 1000) ORDER BY min(id)
            """,
            in: database
        )
    }

    // The plain SQL measures the distance to every center around the point, and takes the closest one.
    @Test(arguments: [10.0, 37.5, 250])
    func aPointIsInTheHexagonOfTheClosestCenter(side: Double) throws {
        for (x, y) in Self.positions {
            let hexagon = position(x, y).hexagon(side: side)
            let (typed, plain) = try database.read { db in
                try (
                    Row.fetchOne(db, sql: """
                        SELECT ST_X(c), ST_Y(c), ST_Area(g), ST_SRID(g), ST_Covers(g, MakePoint(\(x), \(y), 32631))
                        FROM (SELECT g, ST_Centroid(g) AS c FROM (SELECT \(literal(hexagon, db)) AS g))
                        """),
                    Row.fetchOne(db, sql: """
                        WITH RECURSIVE n(i) AS (SELECT -3 UNION ALL SELECT i + 1 FROM n WHERE i < 3)
                        SELECT cx, cy FROM (
                            SELECT (a.i + round(\(x) / \(side) / 1.5)) * 1.5 * \(side) AS cx,
                                (b.i + round(\(y) / \(side) / sqrt(0.75))) * sqrt(0.75) * \(side) AS cy,
                                a.i + round(\(x) / \(side) / 1.5) + b.i + round(\(y) / \(side) / sqrt(0.75)) AS parity
                            FROM n a, n b
                        )
                        WHERE CAST(parity AS INTEGER) % 2 = 0
                        ORDER BY (cx - \(x)) * (cx - \(x)) + (cy - \(y)) * (cy - \(y)) LIMIT 1
                        """)
                )
            }
            let (cell, center) = try (#require(typed), #require(plain))
            #expect(abs(cell[0] as Double - center[0]) < 1e-3 && abs(cell[1] as Double - center[1]) < 1e-3, "\(x) \(y)")
            #expect(abs(cell[2] as Double - 1.5 * 3.0.squareRoot() * side * side) < 1e-2)
            #expect(cell[3] as Int == 32631)
            #expect(cell[4] as Bool)
        }
    }

    // The grid of SpatiaLite around the point, which is so small that it only has one square.
    @Test(arguments: [10.0, 37.5, 250])
    func aPointIsInTheSquareOfTheGridOfSpatiaLite(side: Double) throws {
        for (x, y) in Self.positions {
            let (typed, plain) = try database.read { db in
                try (
                    #sql("SELECT AsText(\(position(x, y).square(side: side)))", as: String?.self).fetchOne(db) ?? nil,
                    String.fetchOne(db, sql: """
                        SELECT AsText(ST_GeometryN(ST_SquareGrid(
                            BuildMbr(\(x) - 1e-3, \(y) - 1e-3, \(x) + 1e-3, \(y) + 1e-3, 32631), \(side)
                        ), 1))
                        """)
                )
            }
            #expect(typed == plain)
        }
    }

    // The bytes of a cell have to be the same for all its points, or each one would have a group of its own.
    @Test func pointsAreGroupedByTheirCell() throws {
        let utm = SRID.utm(around: center.coordinates)
        try database.write { db in
            try Fountain.insert {
                for id in 100..<700 {
                    Fountain(id: id, location: Geometry(Coordinate(
                        latitude: 41.387 + Double((id * 7_919) % 1_000) / 50_000,
                        longitude: 2.17 + Double((id * 104_729) % 1_000) / 50_000
                    )))
                }
            }
            .execute(db)
        }
        let (hexagons, squares) = try database.read { db in
            try (
                Fountain.group { $0.location.transform(to: utm).hexagon(side: 250) }.select {
                    ($0.location.transform(to: utm).hexagon(side: 250).transformToWGS84().asGeometry(), $0.count())
                }
                .fetchAll(db),
                Fountain.group { $0.location.transform(to: utm).square(side: 400) }.select {
                    ($0.location.transform(to: utm).square(side: 400).transformToWGS84().asGeometry(), $0.count())
                }
                .fetchAll(db)
            )
        }

        for cells in [hexagons, squares] {
            #expect(cells.count < 100)
            #expect(cells.map(\.1).reduce(0, +) == 607)
            let areas = cells.compactMap(\.0)
            #expect(areas.count == cells.count)
            // Two cells only have an edge in common, but for the last decimals.
            let common = try database.read { db in
                try zip(areas, areas.dropFirst()).map { a, b in
                    try Select<Double?, _, _>(
                        a.transform(to: utm).intersection(b.transform(to: utm)).area()
                    )
                    .fetchOne(db) ?? nil
                }
            }
            #expect(common.allSatisfy { ($0 ?? 0) < 1 })
        }
        try expectSameRows(
            Fountain
                .group { $0.location.transform(to: utm).square(side: 400) }
                .order { $0.id.min() }
                .select { ($0.id.min(), $0.count()) },
            """
            SELECT min(id), count(*) FROM (SELECT id, ST_Transform(location, 32631) AS g FROM fountains)
            GROUP BY floor(ST_X(g) / 400), floor(ST_Y(g) / 400) ORDER BY min(id)
            """,
            in: database
        )
    }

    @Test(arguments: ["NULL", "MakePoint(1e999, 5, 32631)", "MakePoint(5, -1e999, 32631)"])
    func aPointWithoutAPlaceIsInNoCell(sql: String) throws {
        let point = SQLQueryExpression<Spatial<Point, Projected, NotNull>>("\(raw: sql)")
        let cells = try database.read { db in
            try [point.hexagon(side: 10), point.square(side: 10), position(5, 5).hexagon(side: 0), position(5, 5).square(side: 0)]
                .map { try #sql("SELECT AsText(\($0))", as: String?.self).fetchOne(db) }
        }
        #expect(cells == [.some(nil), .some(nil), .some(nil), .some(nil)])
    }

    private static let positions: [(Double, Double)] = [
        (1, 1), (-1, -1), (-7, 3), (19.9, 0.1), (-333.3, 78.9), (812.5, -640.2),
        (430_600.25, 4_581_900.75), (166_021.4, 1_234.5), (833_978.6, 9_329_005.2),
    ]

    private func position(_ x: Double, _ y: Double) -> SQLQueryExpression<Spatial<Point, Projected, NotNull>> {
        SQLQueryExpression("MakePoint(\(x), \(y), 32631)")
    }

    private func literal(_ geometry: some QueryExpression, _ db: Database) throws -> String {
        let hexadecimal = try #sql("SELECT hex(\(geometry))", as: String.self).fetchOne(db)
        return try "x'\(#require(hexadecimal))'"
    }

    // On a map they are together, but a cell never crosses the meridian: the average of both longitudes is on the other
    // side of the world.
    @Test func aCellDoesNotCrossThe180Meridian() throws {
        let cells = try database.read { db in
            try [179.99, -179.99].map { longitude in
                let point = Geometry<Point>(Coordinate(latitude: 0.4, longitude: longitude))
                return try #sql("SELECT \(point.gridCell(degrees: 1).asGeometry())", as: Geometry<Point>?.self).fetchOne(db)
            }
        }
        #expect(cells.map { $0??.coordinates.longitude } == [180, -180])
    }

    @Test func sectionsCanHaveTheSameSize() throws {
        try expectSameRows(
            Fountain.order(by: \.id).select { $0.location.distance(to: center).roundedDown(toMultipleOf: 250) },
            "SELECT CAST(ST_Distance(location, \(plainCenter), 1) / 250 AS INTEGER) * 250.0 FROM fountains ORDER BY id",
            in: database
        )
        let numbers = try database.read { db in
            try [0, 999.999, 1_000, 1_999, -1].map { number in
                try #sql("SELECT \(number.roundedDown(toMultipleOf: 1_000))", as: Double?.self).fetchOne(db) ?? nil
            }
        }
        #expect(numbers == [0, 0, 1_000, 1_000, -1_000])
    }

    @Test func aLimitIsInItsOwnGroup() throws {
        let numbers = try database.read { db in
            try [0, 250, 250.001, 1_000, 1_000.001].map { number in
                try #sql("SELECT \(number.roundedUp(to: [1_000, 250]))", as: Double?.self).fetchOne(db) ?? nil
            }
        }
        #expect(numbers == [250, 250, 1_000, 1_000, nil])
        #expect(try database.read { try #sql("SELECT \((5.0).roundedUp(to: []))", as: Double?.self).fetchOne($0) } == .some(nil))
        #expect(try database.read { try #sql("SELECT \((5.0).roundedUp(to: [1, .infinity]))", as: Double?.self).fetchOne($0) } == .infinity)
    }
}
