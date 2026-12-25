import Foundation
import SpatiaLiteQueries
import SQLiteData
import Testing

@testable import CaseStudies

struct ExploredSquaresTests {
    // ST_SquareGrid covers an area with the squares of the same grid, and the line goes through some of
    // them. A step of 5 meters can jump over the corner of a square, but it never invents one.
    @Test(arguments: [100.0, 250, 500])
    func areTheSquaresOfThePlainSQL(side: Double) throws {
        try withDatabase { db in
            let squares = try ExploredSquare.all(walks: 3, side: side).fetchAll(db)
            #expect(!squares.isEmpty)
            #expect(Set(squares.map(\.boundary)).count == squares.count)
            func corners(_ grids: QueryFragment, where condition: QueryFragment = "1") throws -> Set<[Int]> {
                let rows = try #sql(
                    """
                    WITH RECURSIVE grids(line, grid) AS (\(grids)),
                    parts(line, grid, part) AS (
                        SELECT line, grid, 1 FROM grids
                        UNION ALL SELECT line, grid, part + 1 FROM parts WHERE part < ST_NumGeometries(grid)
                    )
                    SELECT DISTINCT
                        CAST(round(MbrMinX(ST_GeometryN(grid, part)) / \(side)) AS INTEGER),
                        CAST(round(MbrMinY(ST_GeometryN(grid, part)) / \(side)) AS INTEGER)
                    FROM parts WHERE \(condition)
                    """,
                    as: (Int, Int).self
                )
                .fetchAll(db)
                return Set(rows.map { [$0.0, $0.1] })
            }
            let plain = try corners(
                """
                SELECT line, ST_SquareGrid(ST_Buffer(line, 1), \(side))
                FROM (SELECT ST_Transform(path, 32631) AS line FROM routes)
                """,
                where: "ST_Intersects(line, ST_GeometryN(grid, part)) = 1"
            )
            let explored = Geometry<MultiPolygon>(squares.compactMap(\.boundary?.coordinates))
            let typed = try corners("SELECT NULL, ST_Transform(\(explored), 32631)")
            #expect(typed.count == squares.count)
            #expect(typed.isSubset(of: plain))
            #expect(plain.count - typed.count <= 2)
        }
    }

    @Test func aNewWalkDoesNotChangeTheSquaresOfTheOthers() throws {
        try withDatabase { db in
            var known: Set<Geometry<SpatiaLiteQueries.Polygon>?> = []
            for walks in 1...3 {
                let squares = try ExploredSquare.all(walks: walks, side: 250).fetchAll(db)
                #expect(Set(squares.filter { $0.routeID < walks }.map(\.boundary)) == known)
                known = Set(squares.map(\.boundary))
            }
        }
    }

    @Test func theSquaresHaveTheRightSize() throws {
        try withDatabase { db in
            let squares = try ExploredSquare.all(walks: 1, side: 250).fetchAll(db)
            for square in squares {
                let boundary = try #require(square.boundary)
                let projected = boundary.transform(to: SRID.utm(around: Center.catalunya.coordinate))
                let area = try #sql("SELECT \(projected.area())", as: Double.self).fetchOne(db) ?? 0
                #expect(abs(area - 62_500) < 1)
            }
        }
    }

    @Test func theLineGoesAroundAllOfThem() throws {
        try withDatabase { db in
            let value = try Exploration(walks: 3, side: 250).fetch(db)
            let around = try #require(value.around)
            for square in value.squares {
                let boundary = try #require(square.boundary)
                // The corners of the line are the ones of the squares, so there can be a rounding error.
                let outside = try #sql(
                    "SELECT ifnull(ST_Area(ST_Transform(ST_Difference(\(boundary), \(around)), 32631)), 0.0)",
                    as: Double.self
                )
                .fetchOne(db)
                #expect(try #require(outside) < 1)
            }
        }
    }

    // The squares of ST_SquareGrid that each line goes through, and the area around all of them. A step of
    // 5 meters can jump over the corner of a square, so the results can be some squares apart.
    @Test(arguments: [100.0, 250, 500])
    func thePartIsTheOneOfThePlainSQL(side: Double) throws {
        try withDatabase { db in
            let plain = try #sql(
                """
                WITH RECURSIVE grids(id, line, grid) AS (
                    SELECT id, line, ST_SquareGrid(ST_Buffer(line, 1), \(side))
                    FROM (SELECT id, ST_Transform(path, 32631) AS line FROM routes)
                ),
                parts(id, line, grid, part) AS (
                    SELECT id, line, grid, 1 FROM grids
                    UNION ALL
                    SELECT id, line, grid, part + 1 FROM parts WHERE part < ST_NumGeometries(grid)
                ),
                squares(id, square) AS (
                    SELECT min(id), ST_GeometryN(grid, part) FROM parts
                    WHERE ST_Intersects(line, ST_GeometryN(grid, part)) = 1
                    GROUP BY round(MbrMinX(ST_GeometryN(grid, part))), round(MbrMinY(ST_GeometryN(grid, part)))
                )
                SELECT
                    sum(ST_Area(square)) FILTER (WHERE id <= 1) / ST_Area(ST_ConvexHull(ST_Collect(square))),
                    sum(ST_Area(square)) FILTER (WHERE id <= 2) / ST_Area(ST_ConvexHull(ST_Collect(square))),
                    sum(ST_Area(square)) / ST_Area(ST_ConvexHull(ST_Collect(square))),
                    square_meters / ST_Area(ST_ConvexHull(ST_Collect(square)))
                FROM squares, (SELECT \(side) * \(side) AS square_meters)
                """,
                as: (Double, Double, Double, Double).self
            )
            .fetchOne(db)
            let (one, two, three, square) = try #require(plain)
            #expect(one < two && two < three && three < 0.5)
            for (walks, part) in [(1, one), (2, two), (3, three)] {
                let value = try Exploration(walks: walks, side: side).fetch(db)
                let typed = Exploration.part(of: value, side: side)
                #expect(abs(typed - part) < 2.5 * square, "\(walks) walks: \(typed), and in SQL \(part)")
            }
        }
    }

    @Test func theAreaDoesNotDependOnTheWalks() throws {
        try withDatabase { db in
            let values = try (1...3).map { try Exploration(walks: $0, side: 250).fetch(db) }
            #expect(Set(values.map(\.around)).count == 1)
            let parts = values.map { Exploration.part(of: $0, side: 250) }
            #expect(parts == parts.sorted())
            #expect(try #require(parts.first) < 0.1)
        }
    }

    @Test func generatesTheSQLInTheComment() {
        let zone = SRID.utm(around: Center.catalunya.coordinate)
        let square = Route.columns.path.transform(to: zone)
            .point(at: WalkStep.columns.meters / WalkStep.columns.length)
            .square(side: 250)
        #expect(
            oneLine(ExploredSquare.all(walks: 3, side: 250).query)
                .replacingOccurrences(of: oneLine(square.queryFragment), with: "square")
                .replacingOccurrences(of: #"ST_Transform("routes"."path", 32631)"#, with: "path") == """
                    WITH "walkSteps" AS ( \
                    SELECT "routes"."id" AS "routeID", 0.0 AS "meters", \
                    coalesce(ST_Length(path), 0.0) AS "length" \
                    FROM "routes" WHERE (("routes"."id") <= (3)) \
                    UNION ALL \
                    SELECT "walkSteps"."routeID" AS "routeID", \
                    min("walkSteps"."meters" + 5.0, "walkSteps"."length") AS "meters", \
                    "walkSteps"."length" AS "length" \
                    FROM "walkSteps" WHERE (("walkSteps"."meters") < ("walkSteps"."length")) ) \
                    SELECT ST_Transform(square, 4326) AS "boundary", \
                    coalesce(min("walkSteps"."routeID"), 0) AS "routeID" \
                    FROM "walkSteps" \
                    JOIN "routes" ON ("walkSteps"."routeID") = ("routes"."id") \
                    GROUP BY square
                    """
        )
    }

    private func oneLine(_ query: QueryFragment) -> String {
        query.debugDescription.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
