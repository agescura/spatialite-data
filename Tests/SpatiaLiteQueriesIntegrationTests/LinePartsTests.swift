import GRDB
import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData
import Testing

@Table private struct Route: Identifiable {
    let id: Int
    var path: Geometry<LineString>
}

@Suite struct LinePartsTests {
    private let database: any DatabaseWriter
    private let utm = SRID.utm(around: Coordinate(latitude: 41.387, longitude: 2.17))
    private let here = Geometry<Point>(Coordinate(latitude: 41.389, longitude: 2.168))
    private let there = Geometry<Point>(Coordinate(latitude: 41.393, longitude: 2.174))

    init() throws {
        var configuration = Configuration()
        configuration.installSpatiaLite()
        database = try DatabaseQueue(configuration: configuration)
        try database.write { db in
            try db.initializeSpatialMetadata(.wgs84)
            try db.execute(sql: "CREATE TABLE routes (id INTEGER PRIMARY KEY NOT NULL)")
            _ = try Route.addGeometryColumn(\.path).fetchOne(db)
            try Route.insert {
                Route(id: 1, path: Geometry(line((2.16, 41.387), (2.17, 41.39), (2.18, 41.396))))
                Route(id: 2, path: Geometry(line((2.165, 41.384), (2.165, 41.398))))
                Route(id: 3, path: Geometry(line((2.175, 41.384), (2.162, 41.395), (2.175, 41.399), (2.178, 41.384))))
            }
            .execute(db)
        }
    }

    @Test(arguments: [
        ("LINESTRING(10 10, 20 -10, 30 10, 200 10)", "MULTIPOINT(15 0, 25 0)"),
        ("LINESTRING(50 10, 50 -10)", "MULTIPOINT(50 0)"),
        ("LINESTRING(100 0, 100 50)", "MULTIPOINT(100 0)"),
        ("LINESTRING(0 5, 100 5)", nil),
        // Between 20 and 40 both lines are the same, and there is no point where they cross.
        ("LINESTRING(20 10, 20 0, 40 0, 40 10, 60 10, 60 -10)", "MULTIPOINT(60 0)"),
        ("LINESTRING(0 0, 100 0)", nil),
        ("MULTILINESTRING((30 10, 30 -10), (70 10, 70 -10), (0 50, 100 50))", "MULTIPOINT(70 0, 30 0)"),
    ])
    func linesCrossInPoints(other: String, expected: String?) throws {
        func curves(_ wkt: String) -> SQLQueryExpression<Spatial<Curves, Projected, NotNull>> {
            SQLQueryExpression("GeomFromText(\(bind: wkt), 32631)")
        }
        let street = curves("LINESTRING(0 0, 100 0)")
        let hill = SQLQueryExpression<Spatial<LineStringZ, Projected, NotNull>>(
            "GeomFromText('LINESTRING Z(0 0 10, 100 0 20)', 32631)"
        )

        let (crossings, crossingsOfTheHill) = try database.read { db in
            try (
                #sql("SELECT AsText(\(street.crossings(with: curves(other))))", as: String?.self).fetchOne(db),
                #sql("SELECT AsText(\(hill.crossings(with: curves(other))))", as: String?.self).fetchOne(db)
            )
        }

        #expect(crossings == .some(expected))
        #expect(crossingsOfTheHill == .some(expected))
    }

    @Test func findsWhereTheRoutesCrossEachOther() throws {
        enum Other: AliasName {}
        try expectSameRows(
            Route
                .join(Route.as(Other.self).all) { $0.id < $1.id }
                .where { $0.path.intersects($1.path) }
                .order { ($0.id, $1.id) }
                .select { routes, others in (routes.id, others.id, routes.path.crossings(with: others.path).wkt()) },
            """
            SELECT a.id, b.id, AsText(CastToMultiPoint(ST_Intersection(a.path, b.path)))
            FROM routes a JOIN routes b ON a.id < b.id WHERE ST_Intersects(a.path, b.path) = 1 ORDER BY a.id, b.id
            """,
            in: database
        )
    }

    @Test func aPortionIsBetweenTwoFractions() throws {
        let path = "ST_Transform(path, 32631)"
        try expectSameRows(
            Route.order(by: \.id).select {
                let path = $0.path.transform(to: utm)
                return (
                    path.portion(from: 0.25, to: 0.75).length(),
                    path.portion(from: 0.25).length(),
                    path.portion(to: 0.25).length(),
                    path.portion(from: -1, to: 0.25).length(),
                    path.portion().length(),
                    path.portion(from: 0.25, to: 0.75).startPoint().distance(to: path.startPoint()),
                    path.portion(from: 0.25, to: 0.75).transformToWGS84().wkt()
                )
            },
            """
            SELECT ST_Length(\(path)) / 2, ST_Length(\(path)) * 0.75, ST_Length(\(path)) / 4, ST_Length(\(path)) / 4,
                ST_Length(\(path)), ST_Distance(ST_Line_Interpolate_Point(\(path), 0.25), ST_StartPoint(\(path))),
                AsText(ST_Transform(ST_Line_Substring(\(path), 0.25, 0.75), 4326))
            FROM routes ORDER BY id
            """,
            in: database
        )
    }

    @Test func aPortionCanStartAtTheClosestPoint() throws {
        try expectSameRows(
            Route.order(by: \.id).select {
                let path = $0.path.transform(to: utm)
                let done = path.fraction(closestTo: here.transform(to: utm))
                let left = path.portion(from: done)
                return (left.length(), left.startPoint().distance(to: path.closestPoint(to: here.transform(to: utm))))
            },
            """
            SELECT ST_Length(g) * (1 - ST_Line_Locate_Point(g, p)), 0.0
            FROM (SELECT id, ST_Transform(path, 32631) AS g, ST_Transform(MakePoint(2.168, 41.389, 4326), 32631) AS p FROM routes)
            ORDER BY id
            """,
            in: database
        )
    }

    // The plain SQL measures the part of the line before the point.
    @Test func theLengthCanEndAtTheClosestPoint() throws {
        try expectSameRows(
            Route.order(by: \.id).select {
                let path = $0.path.transform(to: utm)
                return (
                    path.length(upTo: here.transform(to: utm)),
                    path.length(upTo: there.transform(to: utm)),
                    path.length(upTo: path.startPoint()),
                    path.length(upTo: path.endPoint())
                )
            },
            """
            SELECT
                ST_Length(ST_Line_Substring(g, 0, ST_Line_Locate_Point(g, a))),
                ST_Length(ST_Line_Substring(g, 0, ST_Line_Locate_Point(g, b))),
                0.0,
                ST_Length(g)
            FROM (SELECT id, ST_Transform(path, 32631) AS g, ST_Transform(MakePoint(2.168, 41.389, 4326), 32631) AS a,
                ST_Transform(MakePoint(2.174, 41.393, 4326), 32631) AS b FROM routes)
            ORDER BY id
            """,
            in: database
        )
    }

    @Test func thereIsNoPortionWithoutALengthOrAFraction() throws {
        let missing = SQLQueryExpression<Double?>("NULL")
        let portions = try database.read { db in
            let path = SQLQueryExpression<Spatial<LineString, Projected, NotNull>>("\(Geometry<LineString>(line((0, 0), (0.001, 0))).transform(to: utm))")
            return try Select(
                path.portion(from: 0.75, to: 0.25).transformToWGS84().asGeometry(),
                path.portion(from: 0.5, to: 0.5).transformToWGS84().asGeometry(),
                path.portion(from: missing).transformToWGS84().asGeometry()
            )
            .fetchOne(db)
        }
        #expect(portions?.0 == .some(nil))
        #expect(portions?.1 == .some(nil))
        #expect(portions?.2 == .some(nil))
    }
}

private func line(_ positions: (longitude: Double, latitude: Double)...) -> [Coordinate] {
    positions.map { Coordinate(latitude: $0.latitude, longitude: $0.longitude) }
}
