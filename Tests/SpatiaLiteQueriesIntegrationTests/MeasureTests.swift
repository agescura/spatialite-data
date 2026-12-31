import Foundation
import GRDB
import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData
import Testing

@Table private struct Ride: Identifiable {
    let id: Int
    var path: Geometry<LineStringM>
}

@Table private struct Tour: Identifiable {
    let id: Int
    var path: Geometry<MultiLineStringM>
}

@Table private struct Photo: Identifiable {
    let id: Int
    var location: Geometry<PointM>
}

@Table private struct Leg: Identifiable {
    let id: Int
    var start: Int
    var end: Int
    var path: Geometry<LineStringM>

    static let network = network(from: \.start, to: \.end, path: \.path)
}

@Suite struct MeasureTests {
    private let database: any DatabaseWriter
    private let utm = SRID.utm(around: Coordinate(latitude: 41.387, longitude: 2.17))
    private let noon = 1_766_664_000.0
    private let line: Geometry<LineStringM>
    private let slower: Geometry<LineStringM>

    init() throws {
        let noon = noon
        func positions(_ values: (Double, Double, Double)...) -> [MeasuredCoordinate] {
            values.map { MeasuredCoordinate(Coordinate(latitude: $0.1, longitude: $0.0), measure: noon + $0.2) }
        }
        let line = Geometry<LineStringM>(positions((2.16, 41.387, 0), (2.17, 41.39, 60), (2.18, 41.396, 180), (2.19, 41.4, 200)))
        let slower = Geometry<LineStringM>(positions((2.16, 41.39, 100), (2.19, 41.39, 900.5)))
        self.line = line
        self.slower = slower
        var configuration = Configuration()
        configuration.installSpatiaLite()
        database = try DatabaseQueue(configuration: configuration)
        try database.write { db in
            try db.initializeSpatialMetadata(.wgs84)
            for table in ["rides", "tours", "photos"] {
                try db.execute(sql: "CREATE TABLE \(table) (id INTEGER PRIMARY KEY NOT NULL)")
            }
            try db.execute(sql: "CREATE TABLE legs (id INTEGER PRIMARY KEY, start INTEGER NOT NULL, end INTEGER NOT NULL)")
            _ = try Ride.addGeometryColumn(\.path).fetchOne(db)
            _ = try Ride.createSpatialIndex(\.path).fetchOne(db)
            _ = try Tour.addGeometryColumn(\.path).fetchOne(db)
            _ = try Photo.addGeometryColumn(\.location).fetchOne(db)
            _ = try Leg.addGeometryColumn(\.path).fetchOne(db)
            try Ride.insert {
                Ride(id: 1, path: line)
                Ride(id: 2, path: slower)
            }
            .execute(db)
        }
    }

    @Test func theColumnsKeepTheMeasures() throws {
        let tour = Tour(id: 1, path: Geometry([line.coordinates, slower.coordinates]))
        let photo = Photo(id: 1, location: Geometry(line.coordinates[1]))
        try database.write { db in
            try Tour.insert { tour }.execute(db)
            try Photo.insert { photo }.execute(db)
        }
        let (rides, tours, photos, type) = try database.read { db in
            try (
                Ride.order(by: \.id).fetchAll(db),
                Tour.all.fetchAll(db),
                Photo.all.fetchAll(db),
                Int.fetchOne(db, sql: "SELECT geometry_type FROM geometry_columns WHERE f_table_name = 'rides'")
            )
        }
        #expect(rides.map(\.path) == [line, slower])
        #expect(tours.map(\.path) == [tour.path])
        #expect(photos.map(\.location) == [photo.location])
        #expect(type == 2002)
    }

    // The binding has the bytes that SpatiaLite writes.
    @Test func theBindingIsTheOneOfSpatiaLite() throws {
        let photo = Geometry<PointM>(line.coordinates[1])
        let tour = Geometry<MultiLineStringM>([line.coordinates, slower.coordinates])
        try database.read { db in
            for (binding, sql) in [
                (line.queryBinding, #sql("SELECT \(line)", as: [UInt8].self)),
                (photo.queryBinding, #sql("SELECT \(photo)", as: [UInt8].self)),
                (tour.queryBinding, #sql("SELECT \(tour)", as: [UInt8].self)),
            ] {
                let bytes = try #require(try sql.fetchOne(db))
                #expect(binding == .blob(bytes))
            }
        }
    }

    @Test func aCompressedLineKeepsItsMeasures() throws {
        let (rides, tour) = try database.read { db in
            try (
                Ride.order(by: \.id).select { $0.path.compressed() }.fetchAll(db),
                #sql(
                    "SELECT \(Geometry<MultiLineStringM>([line.coordinates]).compressed())",
                    as: Geometry<MultiLineStringM>.self
                )
                .fetchOne(db)
            )
        }
        let compressedLines = try [#require(rides.first).coordinates, #require(tour?.coordinates.first)]
        for compressed in compressedLines {
            #expect(compressed.map(\.measure) == line.coordinates.map(\.measure))
            for (position, original) in zip(compressed, line.coordinates) {
                #expect(abs(position.coordinate.longitude - original.coordinate.longitude) < 1e-8)
                #expect(abs(position.coordinate.latitude - original.coordinate.latitude) < 1e-8)
            }
        }
    }

    @Test func measuresGiveTheSameAsThePlainSQL() throws {
        let photo = Geometry<Point>(Coordinate(latitude: 41.392, longitude: 2.172))
        let time = noon + 150
        try expectSameRows(
            Ride.order(by: \.id).select {
                (
                    $0.path.minMeasure(),
                    $0.path.maxMeasure(),
                    $0.path.startPoint().measure(),
                    $0.path.point(atMeasure: time).wkt(),
                    $0.path.point(atMeasure: time).measure(),
                    $0.path.portion(fromMeasure: noon + 60, toMeasure: noon + 1_000).wkt(),
                    $0.path.transform(to: utm).measure(closestTo: photo.transform(to: utm)),
                    $0.path.withoutMeasures().wkt()
                )
            },
            """
            SELECT
                ST_MinM(path),
                ST_MaxM(path),
                ST_M(ST_StartPoint(path)),
                AsText(ST_TrajectoryInterpolatePoint(path, \(time))),
                \(time),
                AsText(ST_LocateBetween(path, \(noon + 60), \(noon + 1_000))),
                ST_InterpolatePoint(ST_Transform(path, 32631), ST_Transform(MakePoint(2.172, 41.392, 4326), 32631)),
                AsText(CastToXY(path))
            FROM rides ORDER BY id
            """,
            in: database
        )
    }

    @Test func findsWhereSomebodyWas() throws {
        func position(_ seconds: Double?) throws -> MeasuredCoordinate? {
            try database.read { db in
                try Ride.find(1).select { $0.path.point(atMeasure: seconds.map { noon + $0 }).asGeometry() }.fetchOne(db) ?? nil
            }?
            .coordinates
        }
        #expect(try position(0) == line.coordinates.first)
        #expect(try position(200) == line.coordinates.last)
        let half = try #require(try position(30))
        #expect(abs(half.coordinate.longitude - 2.165) < 1e-9)
        #expect(abs(half.coordinate.latitude - 41.3885) < 1e-9)
        #expect(half.measure == noon + 30)
        // SpatiaLite says that somebody was there.
        #expect(try position(-1) == nil)
        #expect(try position(201) == nil)
        #expect(try position(nil) == nil)
    }

    @Test func aPortionIsBetweenTwoMeasures() throws {
        func portion(_ start: Double, _ end: Double) throws -> [[MeasuredCoordinate]]? {
            try database.read { db in
                try Ride.find(1)
                    .select { $0.path.portion(fromMeasure: noon + start, toMeasure: noon + end).asGeometry() }
                    .fetchOne(db) ?? nil
            }?
            .coordinates
        }
        #expect(try portion(0, 200) == [line.coordinates])
        #expect(try portion(50, 190) == [Array(line.coordinates[1...2])])
        #expect(try portion(-100, 60) == [Array(line.coordinates[0...1])])
        #expect(try portion(50, 70) == nil)
        #expect(try portion(61, 62) == nil)
        #expect(try portion(200, 0) == nil)
    }

    @Test(arguments: [
        ("LINESTRING M(0 0 0, 10 0 5)", true),
        ("LINESTRING M(0 0 5, 10 0 5)", false),
        ("LINESTRING M(0 0 5, 10 0 0)", false),
    ])
    func aTrajectoryAlwaysGoesOn(path: String, expected: Bool) throws {
        let path = measured(path)
        #expect(try database.read { try #sql("SELECT \(path.isTrajectory())", as: Bool.self).fetchOne($0) } == expected)
        #expect(try text(path.point(atMeasure: 4)) == (expected ? "POINT M(8 0 4)" : nil))
    }

    @Test func aLineCanGetItsMeasures() throws {
        let path = SQLQueryExpression<Spatial<LineString, Projected, NotNull>>("GeomFromText('LINESTRING(0 0, 10 0, 40 0)', 32631)")
        #expect(try text(path.addingMeasures(from: 100, to: 500)) == "LINESTRING M(0 0 100, 10 0 200, 40 0 500)")
        #expect(try text(path.addingMeasures(from: 100, to: 500).point(atMeasure: 300)) == "POINT M(20 0 300)")
        #expect(try text(path.addingMeasures(from: 500, to: 100)) == "LINESTRING M(0 0 500, 10 0 400, 40 0 100)")
    }

    // SpatiaLite gives a NaN, or a number of its memory.
    @Test func thereAreNoMeasuresWithoutALength() throws {
        let place = SQLQueryExpression<Spatial<Point, Projected, NotNull>>("MakePoint(0, 0, 32631)")
        let one = "GeomFromWKB(x'01D207000001000000000000000000F03F000000000000F03F000000000000F03F', 32631)"
        for sql in ["GeomFromText('LINESTRING M(5 5 1, 5 5 2)', 32631)", one, "NULL"] {
            let path = SQLQueryExpression<Spatial<LineStringM, Projected, NotNull>>("\(raw: sql)")
            #expect(try number(path.measure(closestTo: place)) == nil)
            #expect(try text(path.withoutMeasures().addingMeasures(from: 1, to: 2)) == nil)
        }
        #expect(try number(measured("LINESTRING M(0 3 1, 5 5 2)").measure(closestTo: place)) == 1)
    }

    @Test func aSimplerLineKeepsItsMeasures() throws {
        try expectSameRows(
            Ride.order(by: \.id).select {
                (
                    $0.path.simplify(degrees: 0.002).wkt(),
                    $0.path.transform(to: utm).simplify(tolerance: 150).transformToWGS84().wkt(),
                    $0.path.simplify(degrees: 0.002).minMeasure(),
                    $0.path.simplify(degrees: 0.002).maxMeasure()
                )
            },
            """
            SELECT
                AsText(ST_SimplifyPreserveTopology(path, 0.002)),
                AsText(ST_Transform(ST_SimplifyPreserveTopology(ST_Transform(path, 32631), 150), 4326)),
                ST_MinM(path),
                ST_MaxM(path)
            FROM rides ORDER BY id
            """,
            in: database
        )
        let path = measured("LINESTRING M(0 0 7, 5 0.1 8, 10 0 9, 10 5 20, 10.1 9 21, 10 20 40)")
        #expect(try text(path.simplify(tolerance: 1)) == "LINESTRING M(0 0 7, 10 0 9, 10 20 40)")
        let lines = SQLQueryExpression<Spatial<MultiLineStringM, Projected, NotNull>>(
            "GeomFromText('MULTILINESTRING M((0 0 7, 5 0.1 8, 10 0 9), (0 5 10, 5 5 11, 5 9 12))', 32631)"
        )
        #expect(try text(lines.simplify(tolerance: 1)) == "MULTILINESTRING M((0 0 7, 10 0 9), (0 5 10, 5 5 11, 5 9 12))")
        let simpler = try database.read { try Ride.find(1).select { $0.path.simplify(degrees: 0.002).asGeometry() }.fetchOne($0) ?? nil }
        #expect(simpler?.coordinates == [[line.coordinates[0], line.coordinates[3]]])
    }

    // The same places at other times: the measures do not come from where the points are.
    @Test func theWayBackHasItsOwnTimes() throws {
        let path = measured("LINESTRING M(0 0 1, 5 0.1 2, 10 0 3, 10 8 4, 10 0 5, 5 0.1 6, 0 0 7)")
        // One of the points stays, because without it the line would be on itself.
        #expect(try text(path.simplify(tolerance: 1)) == "LINESTRING M(0 0 1, 10 0 3, 10 8 4, 10 0 5, 5 0.1 6, 0 0 7)")
        let straight = measured("LINESTRING M(0 0 1, 10 0 3, 0 0 7)")
        #expect(try text(straight.portion(from: 0.25, to: 0.75)) == "LINESTRING M(5 0 2, 10 0 3, 5 0 5)")
        #expect(try text(straight.point(at: 0.75)) == "POINT M(5 0 5)")
    }

    @Test func aPortionOfTheLengthKeepsItsMeasures() throws {
        try expectSameRows(
            Ride.order(by: \.id).select {
                (
                    $0.path.transform(to: utm).portion(from: 0.2, to: 0.7).transformToWGS84().wkt(),
                    $0.path.transform(to: utm).portion().transformToWGS84().wkt(),
                    $0.path.transform(to: utm).point(at: 0.4).transformToWGS84().wkt(),
                    $0.path.transform(to: utm).point(at: 0.4).measure()
                )
            },
            """
            SELECT
                AsText(ST_Transform(Line_Substring(path, 0.2, 0.7), 4326)),
                AsText(ST_Transform(path, 4326)),
                AsText(ST_Transform(ST_Line_Interpolate_Point(path, 0.4), 4326)),
                ST_M(ST_Line_Interpolate_Point(path, 0.4))
            FROM (SELECT id, ST_Transform(path, 32631) AS path FROM rides) ORDER BY id
            """,
            in: database
        )
        let straight = measured("LINESTRING M(0 0 7, 10 0 9)")
        #expect(try text(straight.portion(from: 0.2, to: 0.5)) == "LINESTRING M(2 0 7.4, 5 0 8)")
        #expect(try text(straight.portion(to: 0.5)) == "LINESTRING M(0 0 7, 5 0 8)")
        #expect(try text(straight.portion(from: 0.5, to: 0.5)) == nil)
        #expect(try text(straight.point(at: 0)) == "POINT M(0 0 7)")
        #expect(try text(straight.point(at: 0.5)) == "POINT M(5 0 8)")
        #expect(try text(straight.point(at: 1)) == "POINT M(10 0 9)")
        // What it gives is where the ride was at that time.
        let (place, time) = try #require(
            try database.read { db in
                try Ride.find(1).select {
                    ($0.path.transform(to: utm).point(at: 0.4).transformToWGS84().wkt(), $0.path.transform(to: utm).point(at: 0.4).measure())
                }
                .fetchOne(db)
            }
        )
        let known = try #require(time)
        let there = try database.read { db in
            try Ride.find(1).select { $0.path.transform(to: utm).point(atMeasure: known).transformToWGS84().wkt() }.fetchOne(db) ?? nil
        }
        #expect(place != nil && place == there)
    }

    @Test(arguments: [1, 2, 4])
    func thePositionsHaveANumber(number: Int) throws {
        try expectSameRows(
            Ride.order(by: \.id).select {
                ($0.path.position(number: number).wkt(), $0.path.position(number: number).measure(), $0.path.positionCount())
            },
            "SELECT AsText(ST_PointN(path, \(number))), ST_M(ST_PointN(path, \(number))), ST_NumPoints(path) FROM rides ORDER BY id",
            in: database
        )
        let positions = try database.read { db in
            try Ride.find(1).select {
                ($0.path.position(number: $0.path.positionCount()).asGeometry(), $0.path.position(number: 0).asGeometry())
            }
            .fetchOne(db)
        }
        #expect(positions?.0?.coordinates == line.coordinates.last)
        #expect(positions?.1 == nil)
        let beyond = try database.read { try Ride.find(1).select { $0.path.position(number: 5).asGeometry() }.fetchOne($0) }
        #expect(beyond == .some(nil))
    }

    @Test func aStopIsInThePortion() throws {
        let path = measured("LINESTRING M(0 0 0, 10 0 10, 10 0 60, 20 0 70)")
        #expect(try text(path.portion(to: 0.5)) == "LINESTRING M(0 0 0, 10 0 10, 10 0 60)")
        #expect(try text(path.portion(from: 0.5)) == "LINESTRING M(10 0 10, 10 0 60, 20 0 70)")
        #expect(try text(path.portion(from: 0.25, to: 0.75)) == "LINESTRING M(5 0 5, 10 0 10, 10 0 60, 15 0 65)")
        #expect(try text(path.point(at: 0.5)) == "POINT M(10 0 60)")
        let stopped = measured("LINESTRING M(0 0 0, 0 0 5, 10 0 10, 10 0 60)")
        #expect(try text(stopped.portion()) == "LINESTRING M(0 0 0, 0 0 5, 10 0 10, 10 0 60)")
    }

    // Two points at the same time would not be a trajectory, and then point(atMeasure:) finds nothing.
    @Test func aCutAtAPointDoesNotRepeatIt() throws {
        let positions = (0...30).map { "\($0) \(Double($0) / 10) \(1_790_000_000 + $0)" }
        let path = measured("LINESTRING M(\(positions.joined(separator: ", ")))")
        for point in 1..<30 {
            for part in [path.portion(from: Double(point) / 30), path.portion(to: Double(point) / 30)] {
                #expect(try database.read { try #sql("SELECT \(part.isTrajectory())", as: Bool.self).fetchOne($0) } == true)
            }
        }
    }

    // A track that crosses itself was there at two times, and SpatiaLite gives a measure of 0, so these results have none.
    @Test func theOtherFunctionsDoNotInventMeasures() throws {
        let path = measured("LINESTRING M(0 0 7, 5 0.1 8, 10 0 9)")
        let area = SQLQueryExpression<Spatial<Polygon, Projected, NotNull>>(
            "GeomFromText('POLYGON((-1 -1, 5 -1, 5 5, -1 5, -1 -1))', 32631)"
        )
        #expect(try text(path.intersection(area)) == "LINESTRING(0 0, 5 0.1)")
        #expect(try text(path.difference(area)) == "LINESTRING(5 0.1, 10 0)")
        #expect(try text(path.merged()) == "LINESTRING(0 0, 5 0.1, 10 0)")
        #expect(try text(path.makeValid()) == "LINESTRING(0 0, 5 0.1, 10 0)")
        #expect(try text(path.union()) == "LINESTRING(0 0, 5 0.1, 10 0)")
        #expect(try text(path.startPoint()) == "POINT M(0 0 7)")
        #expect(try text(path.endPoint()) == "POINT M(10 0 9)")
        #expect(try text(path.reverse()) == "LINESTRING M(10 0 9, 5 0.1 8, 0 0 7)")
        #expect(try text(path.points()) == "MULTIPOINT(0 0, 5 0.1, 10 0)")
        let results: [any QueryExpression] = [
            path.offset(meters: 1), path.points(every: 3), path.buffer(meters: 1), path.convexHull(),
            path.closestPoint(to: area), path.crossings(with: path.reverse()),
        ]
        for result in results {
            #expect(try text(result)?.contains("M(") != true)
        }
        let length = try #require(try number(path.length()))
        #expect(abs(length - 10.002) < 1e-3)
    }

    @Test func theDistancesAreTheOnesOnTheMap() throws {
        let here = Geometry<Point>(Coordinate(latitude: 41.387, longitude: 2.17))
        try expectSameRows(
            Ride.order(by: \.id).select {
                (
                    $0.path.length(),
                    $0.path.transform(to: utm).distance(to: here.transform(to: utm)),
                    $0.path.isWithin(meters: 350, of: here.coordinates),
                    $0.path.geoJSON()
                )
            },
            """
            SELECT ST_Length(p, 1), ST_Distance(ST_Transform(p, 32631), ST_Transform(h, 32631)),
                ST_Distance(ST_Transform(p, 32631), ST_Transform(h, 32631)) <= 350, AsGeoJSON(p, 6)
            FROM (SELECT id, CastToXY(path) AS p, MakePoint(2.17, 41.387, 4326) AS h FROM rides) ORDER BY id
            """,
            in: database
        )
        let (measured, unmeasured) = try database.read { db in
            try (
                Ride.order(by: \.id).select { $0.path.distance(to: here) }.fetchAll(db),
                Ride.order(by: \.id).select { $0.path.withoutMeasures().distance(to: here) }.fetchAll(db)
            )
        }
        #expect(measured == unmeasured)
    }

    @Test func theRidesOfAllTheRowsKeepTheirMeasures() throws {
        let rides = try database.read { try Ride.select { $0.path.collect().asGeometry() }.fetchOne($0) ?? nil }
        #expect(rides?.parts == [line, slower])
        let one = try database.read { try Ride.find(1).select { $0.path.collect().asGeometry() }.fetchOne($0) ?? nil }
        #expect(one?.parts == [line])
    }

    @Test func aNetworkCanHaveLinesWithMeasures() throws {
        let route = try database.write { db in
            try Leg.insert {
                Leg(id: 1, start: 1, end: 2, path: Geometry(Array(line.coordinates[0...1])))
                Leg(id: 2, start: 2, end: 3, path: Geometry(Array(line.coordinates[1...2])))
            }
            .execute(db)
            _ = try Leg.network.create().fetchOne(db)
            return try Leg.network.route(from: 1, to: 3).fetchOne(db)
        }
        #expect(route?.path.coordinates == line.coordinates[0...2].map(\.coordinate))
    }

    @Test(arguments: [Double.nan, .infinity])
    func aMeasureHasToBeANumber(measure: Double) throws {
        let path = Geometry<LineStringM>(line.coordinates + [MeasuredCoordinate(line.coordinates[0].coordinate, measure: measure)])
        #expect(path.queryBinding == .invalid(GeometryEncodingError.notFinite))
        #expect(Geometry<LineStringM>([line.coordinates[0]]).queryBinding == .invalid(GeometryEncodingError.lineWithOnePoint))
    }

    private func measured(_ wkt: String) -> SQLQueryExpression<Spatial<LineStringM, Projected, NotNull>> {
        SQLQueryExpression("GeomFromText(\(bind: wkt), 32631)")
    }

    private func text(_ geometry: some QueryExpression) throws -> String? {
        try database.read { try #sql("SELECT AsText(\(geometry))", as: String?.self).fetchOne($0) ?? nil }
    }

    private func number(_ expression: some QueryExpression<Double?>) throws -> Double? {
        try database.read { try #sql("SELECT \(expression)", as: Double?.self).fetchOne($0) ?? nil }
    }
}
