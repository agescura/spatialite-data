import GRDB
import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData
import Testing

@Table private struct Outing: Identifiable {
    let id: Int
    var year: Int
    var path: Geometry<LineString>
    var hill: Geometry<LineStringZ>
}

// ST_Intersection has only once what a line repeats. In plain SQL, the right length is the sum of the parts of the line that
// do not repeat themselves, each one measured alone.
@Suite struct RepeatedLinesTests {
    private let database: any DatabaseWriter
    private let utm = SRID.utm(around: Coordinate(latitude: 41.385, longitude: 2.17))
    private let west = "POLYGON((2.15 41.37, 2.17 41.37, 2.17 41.4, 2.15 41.4, 2.15 41.37))"
    private let east = "POLYGON((2.17 41.37, 2.19 41.37, 2.19 41.4, 2.17 41.4, 2.17 41.37))"

    init() throws {
        var configuration = Configuration()
        configuration.installSpatiaLite()
        database = try DatabaseQueue(configuration: configuration)
        try database.write { db in
            try db.initializeSpatialMetadata(.wgs84)
            try db.execute(sql: "CREATE TABLE outings (id INTEGER PRIMARY KEY NOT NULL, year INTEGER NOT NULL)")
            _ = try Outing.addGeometryColumn(\.path).fetchOne(db)
            _ = try Outing.addGeometryColumn(\.hill).fetchOne(db)
        }
    }

    static let lines: [(String, line: String, parts: [String])] = [
        (
            "there and back", "LINESTRING(2.16 41.38, 2.18 41.39, 2.16 41.38)",
            ["2.16 41.38, 2.18 41.39", "2.18 41.39, 2.16 41.38"]
        ),
        (
            "not all the way back", "LINESTRING(2.16 41.38, 2.18 41.38, 2.165 41.38)",
            ["2.16 41.38, 2.18 41.38", "2.18 41.38, 2.165 41.38"]
        ),
        (
            "a loop with a street in both directions",
            "LINESTRING(2.16 41.38, 2.168 41.38, 2.172 41.385, 2.176 41.38, 2.172 41.375, 2.168 41.38, 2.16 41.38)",
            [
                "2.16 41.38, 2.168 41.38, 2.172 41.385, 2.176 41.38, 2.172 41.375, 2.168 41.38",
                "2.168 41.38, 2.16 41.38",
            ]
        ),
        (
            "three laps",
            """
            LINESTRING(2.16 41.38, 2.18 41.38, 2.18 41.39, 2.16 41.38, 2.18 41.38, 2.18 41.39, 2.16 41.38, 2.18 41.38, \
            2.18 41.39, 2.16 41.38)
            """,
            Array(repeating: "2.16 41.38, 2.18 41.38, 2.18 41.39, 2.16 41.38", count: 3)
        ),
        (
            "still at the start",
            "LINESTRING(2.16 41.38, 2.16 41.38, 2.16 41.38, 2.16 41.38, 2.16 41.38, 2.18 41.38, 2.16 41.38)",
            ["2.16 41.38, 2.18 41.38", "2.18 41.38, 2.16 41.38"]
        ),
        (
            "two lines in the same street", "MULTILINESTRING((2.16 41.38, 2.18 41.39), (2.175 41.3875, 2.165 41.3825))",
            ["2.16 41.38, 2.18 41.39", "2.175 41.3875, 2.165 41.3825"]
        ),
        (
            "it crosses itself, and repeats nothing", "LINESTRING(2.16 41.38, 2.18 41.39, 2.18 41.38, 2.16 41.39)",
            ["2.16 41.38, 2.18 41.39", "2.18 41.39, 2.18 41.38", "2.18 41.38, 2.16 41.39"]
        ),
    ]

    @Test(arguments: lines)
    func eachTimeCounts(name: String, line: String, parts: [String]) throws {
        let inTheWest = try length(of: line, within: west)
        let inTheEast = try length(of: line, within: east)
        let everywhere = try #require(try plain("ST_Length(\(geometry(line)), 1)"))

        #expect(isClose(inTheWest, try plainLength(of: parts, within: west)))
        #expect(isClose(inTheEast, try plainLength(of: parts, within: east)))
        #expect(isClose((inTheWest ?? 0) + (inTheEast ?? 0), everywhere))
    }

    // The edge is not along a meridian or a parallel, so a new point on it would be out of the area by the last digit.
    @Test func eachTimeCountsOnTheEdge() throws {
        let edge = "2.16 41.38, 2.1633 41.3811, 2.1671 41.3823, 2.17 41.3831"
        let back = "2.17 41.3831, 2.1671 41.3823, 2.1633 41.3811, 2.16 41.38"
        let area = "POLYGON((\(edge), 2.17 41.39, 2.16 41.39, 2.16 41.38))"
        let outside = "2.17 41.3831, 2.18 41.38"

        let length = try length(of: "LINESTRING(\(edge), 2.18 41.38, \(back))", within: area)

        #expect(isClose(length, try plain("2 * ST_Length(\(geometry("LINESTRING(\(edge))")), 1)")))
        #expect(isClose(try plainLength(of: [edge, outside, back], within: area), length))
    }

    @Test func aRepeatedLineThatIsNotInsideHasNoLength() throws {
        let line = "LINESTRING(2.1 41.38, 2.12 41.39, 2.1 41.38)"

        #expect(try length(of: line, within: west) == nil)
        #expect(try length(of: line, within: "POLYGON((2.1 41.37, 2.12 41.39, 2.12 41.37, 2.1 41.39, 2.1 41.37))") == nil)
    }

    @Test func eachTimeCountsInTheRowsOfATable() throws {
        try insertOutings()
        let area = Geometry<Polygon>([[
            Coordinate(latitude: 41.37, longitude: 2.15), Coordinate(latitude: 41.37, longitude: 2.17),
            Coordinate(latitude: 41.4, longitude: 2.17), Coordinate(latitude: 41.4, longitude: 2.15),
        ]])
        func plainOneWay(_ path: String) -> String {
            """
            ST_Length(ST_Intersection(MakeLine(ST_PointN(\(path), 1), ST_PointN(\(path), 2)), \(geometry(west))), 1)
            """
        }

        try expectSameRows(
            Outing.order(by: \.id).select {
                (
                    $0.id,
                    $0.path.length(within: area),
                    $0.hill.length(within: area),
                    $0.path.transform(to: utm).simplify(tolerance: 0.001).transformToWGS84().length(within: area)
                )
            },
            """
            SELECT id, 2 * \(plainOneWay("path")), 2 * \(plainOneWay("hill")), 2 * \(plainOneWay("path"))
            FROM outings ORDER BY id
            """,
            in: database
        )
        try expectSameRows(
            Outing.group(by: \.year).order(by: \.year).select {
                ($0.year, $0.path.collect().length(within: area), $0.path.length(within: area).sum())
            },
            """
            SELECT year, sum(2 * \(plainOneWay("path"))), sum(2 * \(plainOneWay("path")))
            FROM outings GROUP BY year ORDER BY year
            """,
            in: database
        )
    }

    // A geometry that depends on the number of rows cannot go in a subquery, so what it repeats counts once.
    @Test func aLineCanDependOnTheNumberOfRows() throws {
        try insertOutings()
        let area = SQLQueryExpression<Geometry<Polygon>>("\(raw: geometry(west))")

        let lengths = try database.read { db in
            try Outing.group(by: \.year).order(by: \.year).select {
                #sql("ST_GeometryN(ST_Collect(\($0.path)), count(*))", as: Geometry<LineString>?.self).length(within: area)
            }
            .fetchAll(db)
        }

        #expect(lengths.count == 2)
        #expect(lengths.allSatisfy { ($0 ?? 0) > 0 })
    }

    private func insertOutings() throws {
        try database.write { db in
            for (id, year) in [(1, 2025), (2, 2025), (3, 2026)] {
                let south = 41.38 + Double(id) * 0.001
                try db.execute(
                    sql: """
                        INSERT INTO outings (id, year, path, hill) VALUES (
                            \(id), \(year),
                            GeomFromText('LINESTRING(2.16 \(south), 2.18 \(south), 2.16 \(south))', 4326),
                            GeomFromText('LINESTRING Z(2.16 \(south) 10, 2.18 \(south) 90, 2.16 \(south) 20)', 4326)
                        )
                        """
                )
            }
        }
    }

    private func length(of line: String, within area: String) throws -> Double? {
        let line = SQLQueryExpression<Spatial<Curves, WGS84, NotNull>>("\(raw: geometry(line))")
        let area = SQLQueryExpression<Geometry<Polygon>>("\(raw: geometry(area))")
        return try database.read { try Select<Double?, _, _>(line.length(within: area)).fetchOne($0) ?? nil }
    }

    private func plainLength(of parts: [String], within area: String) throws -> Double? {
        let lengths = parts.map { part in
            "ifnull(ST_Length(ST_Intersection(\(geometry("LINESTRING(\(part))")), \(geometry(area))), 1), 0)"
        }
        return try plain(lengths.joined(separator: " + "))
    }

    private func plain(_ sql: String) throws -> Double? {
        try database.read { try Double.fetchOne($0, sql: "SELECT \(sql)") }
    }

    private func geometry(_ text: String) -> String {
        "GeomFromText('\(text)', 4326)"
    }
}

// Between two points, the shortest way on the ellipsoid is not the straight line on the map, so a street is some micrometers
// longer when it is cut.
private func isClose(_ lhs: Double?, _ rhs: Double?) -> Bool {
    guard let lhs, let rhs else { return false }
    return abs(lhs - rhs) < 0.001
}
