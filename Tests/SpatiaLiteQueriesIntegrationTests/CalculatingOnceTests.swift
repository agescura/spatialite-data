import GRDB
import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData
import Testing

@Table private struct Hike: Identifiable {
    let id: Int
    var year: Int
    var start: Geometry<Point>
    var path: Geometry<LineString>
    var stages: Geometry<MultiLineStringZ>
    // Its edges cross, so it is not valid.
    var bowTie: Geometry<Polygon>
}

private enum Other: AliasName {}

private enum UTM31N: StoredReference, MetricReference {
    static let srid: SRID = 32631
}

// Some functions use a geometry several times in their SQL, and SQLite calculates it again each time. In a small table
// that takes no time, but the projections can be counted: here, ST_Transform is a function that counts and then calls the one
// of SpatiaLite, which is also there with another name.
@Suite struct CalculatingOnceTests {
    private let database: any DatabaseWriter
    private let projections = Projections()
    private let utm = SRID.utm(around: Coordinate(latitude: 41.387, longitude: 2.17))
    private let here = Geometry<Point>(Coordinate(latitude: 41.387, longitude: 2.17))
    private let route = Geometry<LineString>([
        Coordinate(latitude: 41.38, longitude: 2.16), Coordinate(latitude: 41.387, longitude: 2.171),
        Coordinate(latitude: 41.393, longitude: 2.18),
    ])
    private let city = Geometry<Polygon>([[
        Coordinate(latitude: 41.379, longitude: 2.158), Coordinate(latitude: 41.379, longitude: 2.174),
        Coordinate(latitude: 41.395, longitude: 2.174), Coordinate(latitude: 41.395, longitude: 2.158),
    ]])

    private let plainHere = "ST_Transform(MakePoint(2.17, 41.387, 4326), 32631)"
    private let plainRoute = "ST_Transform(GeomFromText('LINESTRING(2.16 41.38, 2.171 41.387, 2.18 41.393)', 4326), 32631)"

    init() throws {
        var configuration = Configuration()
        configuration.prepareDatabase { [projections] db in
            try db.installSpatiaLite()
            projections.count(in: db)
        }
        let database = try DatabaseQueue(configuration: configuration)
        try database.write { db in
            try db.initializeSpatialMetadata(.wgs84)
            try db.execute(sql: "CREATE TABLE hikes (id INTEGER PRIMARY KEY NOT NULL, year INTEGER NOT NULL)")
            _ = try Hike.addGeometryColumn(\.start).fetchOne(db)
            _ = try Hike.addGeometryColumn(\.path).fetchOne(db)
            _ = try Hike.addGeometryColumn(\.stages).fetchOne(db)
            _ = try Hike.addGeometryColumn(\.bowTie).fetchOne(db)
            _ = try Hike.createSpatialIndex(\.path).fetchOne(db)
            try Hike.insert {
                for id in 1...5 {
                    let south = 41.38 + Double(id) * 0.001
                    let start = Coordinate(latitude: south, longitude: 2.16)
                    let middle = Coordinate(latitude: south + 0.006, longitude: 2.17)
                    let end = Coordinate(latitude: south + 0.002, longitude: 2.18)
                    Hike(
                        id: id,
                        year: 2024 + id % 2,
                        start: Geometry(start),
                        path: Geometry([start, middle, end]),
                        stages: Geometry([
                            [ElevatedCoordinate(start, elevation: 10), ElevatedCoordinate(middle, elevation: 80)],
                            [ElevatedCoordinate(middle, elevation: 80), ElevatedCoordinate(end, elevation: 30)],
                        ]),
                        bowTie: Geometry([[
                            start, end,
                            Coordinate(latitude: start.latitude, longitude: end.longitude),
                            Coordinate(latitude: end.latitude, longitude: start.longitude),
                        ]])
                    )
                }
            }
            .execute(db)
        }
        self.database = database
    }

    @Test func countsTheProjections() throws {
        let one = try projections(Hike.where { $0.id.eq(1) }.select { $0.path.transform(to: utm).length() })
        let all = try projections(Hike.select { $0.path.transform(to: utm).transformToWGS84().length() })
        #expect(one == 1)
        #expect(all == 10)
    }

    @Test func projectsTheGeometryOfEveryRowOnce() throws {
        #expect(try projectionsOfEachRow { $0.path.transform(to: utm).buffer(meters: 10).area() } == 1)
        #expect(try projectionsOfEachRow { $0.path.transform(to: utm).points(every: 100).isValid() } == 1)
        #expect(try projectionsOfEachRow { $0.path.transform(to: utm).portion(from: 0.2, to: 0.7).length() } == 1)
        #expect(try projectionsOfEachRow { $0.path.transform(to: utm).makeValid().length() } == 1)
        #expect(try projectionsOfEachRow { $0.bowTie.transform(to: utm).makeValid().area() } == 1)
        #expect(try projectionsOfEachRow { $0.bowTie.transform(to: utm).invalidReason() } == 1)
        #expect(try projectionsOfEachRow { $0.stages.transform(to: utm).endPoint().isValid() } == 1)
        #expect(try projectionsOfEachRow { $0.stages.transform(to: utm).ascent() } == 1)
        #expect(try projectionsOfEachRow { $0.stages.transform(to: utm).descent() } == 1)
    }

    // A value is projected once for all the rows, and not once for each of them.
    @Test func projectsAValueOnce() throws {
        let point = here.transform(to: utm)
        let line = route.transform(to: utm)
        let area = city.transform(to: utm)
        #expect(try projectionsOfEachRow { $0.path.transform(to: utm).hausdorffDistance(to: line) } == 1)
        #expect(try projectionsOfEachRow { $0.path.transform(to: utm).frechetDistance(to: line) } == 1)
        #expect(try projectionsOfEachRow { $0.path.transform(to: utm).closestPoint(to: line).isValid() } == 1)
        #expect(try projectionsOfEachRow { $0.path.transform(to: utm).fraction(closestTo: point) } == 1)
        #expect(try projectionsOfEachRow { $0.path.transform(to: utm).length(upTo: point) } == 1)
        #expect(try projectionsOfEachRow { $0.path.transform(to: utm).isCovered(by: area) } == 1)
        #expect(try projectionsOfEachRow { $0.start.transform(to: utm).isCovered(by: area) } == 1)
        #expect(try projectionsOfEachRow { line.hausdorffDistance(to: $0.path.transform(to: utm)) } == 1)
        #expect(try projectionsOfEachRow { line.closestPoint(to: $0.path.transform(to: utm)).isValid() } == 1)
        #expect(try projectionsOfEachRow { line.fraction(closestTo: $0.start.transform(to: utm)) } == 1)
        #expect(try projectionsOfEachRow { line.length(upTo: $0.start.transform(to: utm)) } == 1)
        #expect(try projectionsOfEachRow { area.covers($0.path.transform(to: utm)) } == 1)
        #expect(try projectionsOfEachRow { area.covers($0.start.transform(to: utm)) } == 1)
    }

    @Test func projectsTwoGeometriesOfEveryRowOnce() throws {
        #expect(
            try projectionsOfEachRow {
                $0.path.transform(to: utm).hausdorffDistance(to: $0.stages.transform(to: utm))
            } == 2
        )
        #expect(
            try projectionsOfEachRow { $0.path.transform(to: utm).length(upTo: $0.start.transform(to: utm)) } == 2
        )
        #expect(
            try projectionsOfEachRow {
                $0.path.transform(to: utm).buffer(meters: 10).covers($0.stages.transform(to: utm))
            } == 2
        )
    }

    // The system of a column is written in the SQL, and it is not a value.
    @Test func projectsToTheSystemOfAColumnOnce() throws {
        #expect(try projectionsOfEachRow { $0.path.transform(to: UTM31N.self).makeValid().length() } == 1)
        #expect(
            try projectionsOfEachRow {
                $0.path.transform(to: UTM31N.self).length(upTo: $0.start.transform(to: UTM31N.self))
            } == 2
        )
        #expect(
            try projectionsOfEachRow {
                $0.path.transform(to: UTM31N.self).hausdorffDistance(to: $0.stages.transform(to: UTM31N.self))
            } == 2
        )
    }

    // These functions measure in degrees or on the ellipsoid. The line is projected to simplify it, and then back.
    @Test func calculatesWhatIsNotProjectedOnce() throws {
        func simplified(_ hike: Hike.TableColumns) -> SQLQueryExpression<Spatial<Curves, WGS84, Nullable>> {
            hike.path.transform(to: utm).simplify(tolerance: 5).transformToWGS84()
        }
        #expect(try projectionsOfEachRow { simplified($0).distance(to: here) } == 2)
        #expect(try projectionsOfEachRow { simplified($0).closestPoint(to: here).isValid() } == 2)
        #expect(try projectionsOfEachRow { simplified($0).length(within: city) } == 2)
        #expect(try projectionsOfEachRow { simplified($0).buffer(degrees: 0.001).isValid() } == 2)
        #expect(try projectionsOfEachRow { simplified($0).endPoint().bearing(to: here) } == 2)
        #expect(try projectionsOfEachRow { here.bearing(to: simplified($0).endPoint()) } == 2)
    }

    @Test func projectsEveryRowOnceToSearch() throws {
        #expect(
            try projectionsOfEachRow { hikes in
                hikes.where { $0.path.isWithin(meters: 10_000, of: route) }.select(\.id)
            } == 1
        )
        // Here a row is each hike, and the frame around it is only calculated for the first row of the others.
        #expect(
            try projectionsOfEachRow { hikes in
                hikes
                    .join(Hike.as(Other.self).all) { hikes, others in
                        let simplified = hikes.path.transform(to: utm).simplify(tolerance: 5).transformToWGS84()
                        return others.path.spatialIndexIntersects(.around(simplified, meters: 100))
                    }
                    .select { hikes, others in (hikes.id, others.id) }
            } == 2
        )
    }

    @Test func anAggregateIsStillOfAllTheRows() throws {
        #expect(
            try projectionsOfEachRow { $0.path.transform(to: utm).collect().buffer(meters: 10).area() } == 1
        )
        let line = "ST_Transform(path, 32631)"
        try expectSameRows(
            Hike.group(by: \.year).having { $0.count().gt(1) }.order(by: \.year).select {
                (
                    $0.year,
                    $0.path.transform(to: utm).collect().buffer(meters: 10).area(),
                    $0.path.transform(to: utm).buffer(meters: 10).union().area(),
                    $0.path.transform(to: utm).collect().hausdorffDistance(to: route.transform(to: utm)),
                    $0.path.transform(to: utm).hausdorffDistance(to: route.transform(to: utm)).max(),
                    $0.path.collect().endPoint().wkt(),
                    $0.stages.collect().ascent(),
                    $0.path.collect().length(within: city)
                )
            },
            """
            SELECT
                year, ST_Area(ST_Buffer(ST_Collect(\(line)), 10)), ST_Area(ST_Union(ST_Buffer(\(line), 10))),
                ST_HausdorffDistance(ST_Collect(\(line)), \(plainRoute)),
                max(ST_HausdorffDistance(\(line), \(plainRoute))),
                AsText(ST_EndPoint(ST_GeometryN(ST_Collect(path), count(*)))),
                70.0 * count(*),
                sum(ST_Length(ST_Intersection(path, GeomFromText(
                    'POLYGON((2.158 41.379, 2.174 41.379, 2.174 41.395, 2.158 41.395, 2.158 41.379))', 4326)), 1))
            FROM hikes GROUP BY year ORDER BY year
            """,
            in: database
        )
        let nothing = try database.read { db in
            try Hike.where { $0.id.gt(100) }
                .select { $0.path.transform(to: utm).collect().buffer(meters: 10).area() }
                .fetchAll(db)
        }
        #expect(nothing == [nil])
    }

    // These are about the rows of the query. In a subquery there would be only one row.
    @Test(arguments: ["count(*)", "COUNT(1)", "sum(1)"])
    func aGeometryCanDependOnTheNumberOfRows(count: String) throws {
        let line = "ST_Transform(path, 32631)"
        try expectSameRows(
            Hike.group(by: \.year).order(by: \.year).select {
                let middle = #sql(
                    "MakePoint(sum(ST_X(\($0.start))) / \(raw: count), sum(ST_Y(\($0.start))) / \(raw: count), 4326)",
                    as: Geometry<Point>?.self
                )
                return (
                    $0.id.max(),
                    route.transform(to: utm).fraction(closestTo: middle.transform(to: utm)),
                    $0.path.transform(to: utm).portion(to: #sql("1.0 / \(raw: count)", as: Double.self)).length()
                )
            },
            """
            SELECT
                max(id),
                Line_Locate_Point(
                    \(plainRoute), ST_Transform(MakePoint(avg(ST_X(start)), avg(ST_Y(start)), 4326), 32631)
                ),
                ST_Length(\(line)) / count(*)
            FROM hikes GROUP BY year ORDER BY year
            """,
            in: database
        )
    }

    @Test func aGeometryCanBeOfAnotherRow() throws {
        try expectSameRows(
            Hike.order(by: \.id).select {
                let previous = #sql("lag(\($0.start)) OVER (ORDER BY \($0.id))", as: Geometry<Point>?.self)
                return (
                    route.transform(to: utm).length(upTo: previous.transform(to: utm)),
                    $0.path.transform(to: utm).hausdorffDistance(to: previous.transform(to: utm))
                )
            },
            """
            SELECT
                ST_Length(\(plainRoute)) * Line_Locate_Point(\(plainRoute), ST_Transform(previous.start, 32631)),
                ST_HausdorffDistance(ST_Transform(hikes.path, 32631), ST_Transform(previous.start, 32631))
            FROM hikes LEFT JOIN hikes AS previous ON previous.id = hikes.id - 1 ORDER BY hikes.id
            """,
            in: database
        )
    }

    // SQLite sees that the measure of the ORDER BY is also a column of the result. With a subquery it would not see it.
    @Test func sortingByAMeasureDoesNotCalculateItAgain() throws {
        nonisolated(unsafe) var calculations = 0
        let measured = DatabaseFunction("measured", argumentCount: 1, pure: true) { values in
            calculations += 1
            return values[0]
        }
        func distance(_ hike: Hike.TableColumns) -> SQLQueryExpression<Double> {
            #sql("measured(\(hike.path.reverse().distance(to: hike.start)))")
        }
        let distances = try database.read { db in
            db.add(function: measured)
            return try Hike.order { distance($0) }.select { distance($0) }.fetchAll(db)
        }
        #expect(distances.count == 5)
        #expect(calculations == 5)
    }

    @Test func aFunctionCanBeInsideAnother() throws {
        let line = "ST_Transform(path, 32631)"
        let fraction = "Line_Locate_Point(\(line), \(plainHere))"
        try expectSameRows(
            Hike.order(by: \.id).select {
                let line = $0.path.transform(to: utm)
                let point = here.transform(to: utm)
                return (
                    line.portion(from: line.fraction(closestTo: point)).length(),
                    line.length(upTo: line.closestPoint(to: point)),
                    line.portion(to: 0.5).hausdorffDistance(to: line.portion(from: 0.25, to: 0.75)),
                    line.portion(to: 0.5).buffer(meters: 100).covers(line.portion(to: 0.25)),
                    line.closestPoint(to: route.transform(to: utm)).isCovered(by: line.buffer(meters: 1))
                )
            },
            """
            SELECT
                ST_Length(\(line)) * (1 - \(fraction)), ST_Length(\(line)) * \(fraction),
                ST_HausdorffDistance(Line_Substring(\(line), 0, 0.5), Line_Substring(\(line), 0.25, 0.75)), 1, 1
            FROM hikes ORDER BY id
            """,
            in: database
        )
    }

    /// How many projections more a query needs for each row more.
    private func projectionsOfEachRow<Value: QueryRepresentable>(
        _ expression: (Hike.TableColumns) -> SQLQueryExpression<Value>
    ) throws -> Double {
        try projectionsOfEachRow { $0.select(expression) }
    }

    private func projectionsOfEachRow<each Value: QueryRepresentable, Query: StructuredQueriesCore.Statement>(
        _ query: (Where<Hike>) -> Query
    ) throws -> Double where Query.QueryValue == (repeat each Value) {
        let one = try projections(query(Hike.where { $0.id.eq(1) }))
        let all = try projections(query(Hike.where { $0.id.gt(0) }))
        return Double(all - one) / 4
    }

    private func projections<each Value: QueryRepresentable>(
        _ query: some StructuredQueriesCore.Statement<(repeat each Value)>
    ) throws -> Int {
        try database.read { db in
            let before = projections.total
            _ = try query.fetchAll(db)
            return projections.total - before
        }
    }
}

// Only the queue of the database uses it.
private final class Projections: @unchecked Sendable {
    private(set) var total = 0

    func count(in db: Database) {
        nonisolated(unsafe) unowned let db = db
        db.add(
            function: DatabaseFunction("ST_Transform", argumentCount: 2, pure: true) { [self] values in
                if !values[0].isNull { total += 1 }
                return try DatabaseValue.fetchOne(
                    db.cachedStatement(sql: "SELECT Transform(?, ?)"), arguments: StatementArguments(values)
                )
            }
        )
    }
}
