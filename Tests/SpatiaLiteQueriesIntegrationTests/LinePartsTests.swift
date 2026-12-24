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
