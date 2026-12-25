import GRDB
import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData
import Testing

@Table private struct Hike: Identifiable {
    let id: Int
    var path: Geometry<LineStringZM>
}

@Table private struct Tour: Identifiable {
    let id: Int
    var path: Geometry<MultiLineStringZM>
}

@Table private struct Photo: Identifiable {
    let id: Int
    var location: Geometry<PointZM>
}

@Suite struct MeasuresWithElevationTests {
    private let database: any DatabaseWriter
    private let utm = SRID.utm(around: Coordinate(latitude: 41.387, longitude: 2.17))
    private let line: Geometry<LineStringZM>
    private let slower: Geometry<LineStringZM>

    init() throws {
        func positions(_ values: (Double, Double, Double, Double)...) -> [ElevatedMeasuredCoordinate] {
            values.map {
                ElevatedMeasuredCoordinate(Coordinate(latitude: $0.1, longitude: $0.0), elevation: $0.2, measure: $0.3)
            }
        }
        let line = Geometry<LineStringZM>(
            positions((2.16, 41.387, 10, 1_000), (2.17, 41.39, 30, 1_060), (2.18, 41.396, 20, 1_180), (2.19, 41.4, 60, 1_200))
        )
        let slower = Geometry<LineStringZM>(positions((2.16, 41.39, 5, 1_100), (2.19, 41.39, -2.5, 1_900.5)))
        self.line = line
        self.slower = slower
        var configuration = Configuration()
        configuration.installSpatiaLite()
        database = try DatabaseQueue(configuration: configuration)
        try database.write { db in
            try db.initializeSpatialMetadata(.wgs84)
            for table in ["hikes", "tours", "photos"] {
                try db.execute(sql: "CREATE TABLE \(table) (id INTEGER PRIMARY KEY NOT NULL)")
            }
            _ = try Hike.addGeometryColumn(\.path).fetchOne(db)
            _ = try Hike.createSpatialIndex(\.path).fetchOne(db)
            _ = try Tour.addGeometryColumn(\.path).fetchOne(db)
            _ = try Photo.addGeometryColumn(\.location).fetchOne(db)
            try Hike.insert {
                Hike(id: 1, path: line)
                Hike(id: 2, path: slower)
            }
            .execute(db)
        }
    }

    @Test func theColumnsKeepTheElevationAndTheMeasures() throws {
        let tour = Tour(id: 1, path: Geometry([line.coordinates, slower.coordinates]))
        let photo = Photo(id: 1, location: Geometry(line.coordinates[1]))
        try database.write { db in
            try Tour.insert { tour }.execute(db)
            try Photo.insert { photo }.execute(db)
        }
        let (hikes, tours, photos, types) = try database.read { db in
            try (
                Hike.order(by: \.id).fetchAll(db),
                Tour.all.fetchAll(db),
                Photo.all.fetchAll(db),
                Int.fetchAll(db, sql: "SELECT geometry_type FROM geometry_columns ORDER BY f_table_name")
            )
        }
        #expect(hikes.map(\.path) == [line, slower])
        #expect(tours.map(\.path) == [tour.path])
        #expect(photos.map(\.location) == [photo.location])
        #expect(types == [3002, 3001, 3005])
    }

    // The binding has the bytes that SpatiaLite writes.
    @Test func theBindingIsTheOneOfSpatiaLite() throws {
        let photo = Geometry<PointZM>(line.coordinates[1])
        let tour = Geometry<MultiLineStringZM>([line.coordinates, slower.coordinates])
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
        let (hikes, tour) = try database.read { db in
            try (
                Hike.order(by: \.id).select { $0.path.compressed() }.fetchAll(db),
                #sql(
                    "SELECT \(Geometry<MultiLineStringZM>([line.coordinates]).compressed())",
                    as: Geometry<MultiLineStringZM>.self
                )
                .fetchOne(db)
            )
        }
        let compressedLines = try [#require(hikes.first).coordinates, #require(tour?.coordinates.first)]
        for compressed in compressedLines {
            #expect(compressed.map(\.measure) == line.coordinates.map(\.measure))
            #expect(compressed.map(\.elevation) == line.coordinates.map(\.elevation))
            for (position, original) in zip(compressed, line.coordinates) {
                #expect(abs(position.coordinate.longitude - original.coordinate.longitude) < 1e-8)
                #expect(abs(position.coordinate.latitude - original.coordinate.latitude) < 1e-8)
            }
        }
    }

    @Test func measuresGiveTheSameAsThePlainSQL() throws {
        let photo = Geometry<Point>(Coordinate(latitude: 41.392, longitude: 2.172))
        try expectSameRows(
            Hike.order(by: \.id).select {
                (
                    $0.path.minMeasure(),
                    $0.path.maxMeasure(),
                    $0.path.endPoint().measure(),
                    $0.path.isTrajectory(),
                    $0.path.point(atMeasure: 1_150).wkt(),
                    $0.path.portion(fromMeasure: 1_060, toMeasure: 2_000).wkt(),
                    $0.path.transform(to: utm).measure(closestTo: photo.transform(to: utm)),
                    $0.path.withoutMeasures().wkt()
                )
            },
            """
            SELECT
                ST_MinM(path),
                ST_MaxM(path),
                ST_M(ST_EndPoint(path)),
                ST_IsValidTrajectory(path),
                AsText(ST_TrajectoryInterpolatePoint(path, 1150)),
                AsText(ST_LocateBetween(path, 1060, 2000)),
                ST_InterpolatePoint(ST_Transform(path, 32631), ST_Transform(MakePoint(2.172, 41.392, 4326), 32631)),
                AsText(CastToXYZ(path))
            FROM hikes ORDER BY id
            """,
            in: database
        )
        try expectSameRows(
            Hike.order(by: \.id).select {
                (
                    $0.path.ascent(),
                    $0.path.descent(),
                    $0.path.length(),
                    $0.path.transform(to: utm).length(),
                    $0.path.transform(to: utm).distance(to: photo.transform(to: utm)),
                    $0.path.geoJSON()
                )
            },
            """
            SELECT UphillHeight(path), DownhillHeight(path), ST_Length(CastToXY(path), 1),
                ST_Length(ST_Transform(CastToXY(path), 32631)),
                ST_Distance(ST_Transform(CastToXY(path), 32631), ST_Transform(MakePoint(2.172, 41.392, 4326), 32631)),
                AsGeoJSON(CastToXYZ(path), 6)
            FROM hikes ORDER BY id
            """,
            in: database
        )
    }

    @Test func findsWhereSomebodyWasAndHowHigh() throws {
        func position(_ measure: Double) throws -> ElevatedMeasuredCoordinate? {
            try database.read { db in
                try Hike.find(1).select { $0.path.point(atMeasure: measure).asGeometry() }.fetchOne(db) ?? nil
            }?
            .coordinates
        }
        #expect(try position(1_000) == line.coordinates.first)
        #expect(try position(1_200) == line.coordinates.last)
        let half = try #require(try position(1_030))
        #expect(abs(half.coordinate.longitude - 2.165) < 1e-9)
        #expect(abs(half.coordinate.latitude - 41.3885) < 1e-9)
        #expect(half.elevation == 20)
        #expect(half.measure == 1_030)
        #expect(try position(999) == nil)
        #expect(try position(1_201) == nil)
    }

    @Test func aPortionIsBetweenTwoMeasures() throws {
        func portion(_ start: Double, _ end: Double) throws -> [Geometry<LineStringZM>]? {
            try database.read { db in
                try Hike.find(1)
                    .select { $0.path.portion(fromMeasure: start, toMeasure: end).asGeometry() }
                    .fetchOne(db) ?? nil
            }?
            .parts
        }
        #expect(try portion(1_000, 1_200) == [line])
        #expect(try portion(1_050, 1_190) == [Geometry(Array(line.coordinates[1...2]))])
        #expect(try portion(1_050, 1_070) == nil)
        #expect(try portion(1_200, 1_000) == nil)
    }

    @Test func theHikesOfAllTheRowsKeepTheirMeasures() throws {
        let hikes = try database.read { try Hike.select { $0.path.collect().asGeometry() }.fetchOne($0) ?? nil }
        #expect(hikes?.parts == [line, slower])
        let heights = try database.read { try Hike.select { $0.path.collect().ascent() }.fetchOne($0) ?? nil }
        #expect(heights == 60)
    }

    @Test func aLineCanGetItsMeasures() throws {
        let path = SQLQueryExpression<Spatial<LineStringZ, Projected, NotNull>>(
            "GeomFromText('LINESTRING Z(0 0 5, 10 0 6, 40 0 9)', 32631)"
        )
        #expect(try text(path.addingMeasures(from: 100, to: 500)) == "LINESTRING ZM(0 0 5 100, 10 0 6 200, 40 0 9 500)")
        #expect(try text(path.addingMeasures(from: 100, to: 500).point(atMeasure: 300)) == "POINT ZM(20 0 7 300)")
        let place = SQLQueryExpression<Spatial<LineStringZ, Projected, NotNull>>("GeomFromText('LINESTRING Z(1 1 5, 1 1 6)', 32631)")
        #expect(try text(place.addingMeasures(from: 1, to: 2)) == nil)
    }

    @Test func aSimplerLineAndAPortionKeepTheElevationAndTheMeasures() throws {
        try expectSameRows(
            Hike.order(by: \.id).select {
                (
                    $0.path.simplify(degrees: 0.002).wkt(),
                    $0.path.transform(to: utm).simplify(tolerance: 150).transformToWGS84().wkt(),
                    $0.path.transform(to: utm).portion(from: 0.2, to: 0.7).transformToWGS84().wkt(),
                    $0.path.transform(to: utm).point(at: 0.4).transformToWGS84().wkt()
                )
            },
            """
            SELECT
                AsText(ST_SimplifyPreserveTopology(path, 0.002)),
                AsText(ST_Transform(ST_SimplifyPreserveTopology(ST_Transform(path, 32631), 150), 4326)),
                AsText(ST_Transform(Line_Substring(ST_Transform(path, 32631), 0.2, 0.7), 4326)),
                AsText(ST_Transform(ST_Line_Interpolate_Point(ST_Transform(path, 32631), 0.4), 4326))
            FROM hikes ORDER BY id
            """,
            in: database
        )
        let path = both("LINESTRING ZM(0 0 1 7, 5 0.1 2 8, 10 0 3 9)")
        #expect(try text(path.simplify(tolerance: 1)) == "LINESTRING ZM(0 0 1 7, 10 0 3 9)")
        let straight = both("LINESTRING ZM(0 0 1 7, 10 0 3 9)")
        #expect(try text(straight.portion(from: 0.2, to: 0.5)) == "LINESTRING ZM(2 0 1.4 7.4, 5 0 2 8)")
        #expect(try text(straight.portion(to: 0.5)) == "LINESTRING ZM(0 0 1 7, 5 0 2 8)")
        #expect(try text(straight.point(at: 0.5)) == "POINT ZM(5 0 2 8)")
        let stop = both("LINESTRING ZM(0 0 1 0, 10 0 3 10, 10 0 4 60, 20 0 5 70)")
        #expect(try text(stop.portion(to: 0.5)) == "LINESTRING ZM(0 0 1 0, 10 0 3 10, 10 0 4 60)")
        #expect(try text(stop.point(at: 0.5)) == "POINT ZM(10 0 4 60)")
    }

    // A track that crosses itself was there at two times, so these results have no measures, but they keep the elevation.
    @Test func theOtherFunctionsOnlyKeepTheElevation() throws {
        let path = both("LINESTRING ZM(0 0 1 7, 5 0.1 2 8, 10 0 3 9)")
        let area = SQLQueryExpression<Spatial<Polygon, Projected, NotNull>>(
            "GeomFromText('POLYGON((-1 -1, 5 -1, 5 5, -1 5, -1 -1))', 32631)"
        )
        #expect(try text(path.intersection(area)) == "LINESTRING Z(0 0 1, 5 0.1 2)")
        #expect(try text(path.difference(area)) == "LINESTRING Z(5 0.1 2, 10 0 3)")
        #expect(try text(path.merged()) == "LINESTRING Z(0 0 1, 5 0.1 2, 10 0 3)")
        #expect(try text(path.makeValid()) == "LINESTRING Z(0 0 1, 5 0.1 2, 10 0 3)")
        #expect(try text(path.union()) == "LINESTRING Z(0 0 1, 5 0.1 2, 10 0 3)")
        #expect(try text(path.startPoint()) == "POINT ZM(0 0 1 7)")
        #expect(try text(path.endPoint()) == "POINT ZM(10 0 3 9)")
        #expect(try text(path.reverse()) == "LINESTRING ZM(10 0 3 9, 5 0.1 2 8, 0 0 1 7)")
        #expect(try text(path.withoutMeasures()) == "LINESTRING Z(0 0 1, 5 0.1 2, 10 0 3)")
        let results: [any QueryExpression] = [
            path.offset(meters: 1), path.points(every: 3), path.buffer(meters: 1), path.convexHull(),
            path.closestPoint(to: area), path.crossings(with: path.reverse()), path.dissolvePoints(),
        ]
        for result in results {
            let text = try text(result)
            #expect(text?.contains("M(") != true && text?.contains("Z(") != true, "\(text ?? "")")
        }
    }

    // What they give can be read, so the type of the result is the right one.
    @Test func theResultsCanBeRead() throws {
        let middle = Geometry<Point>(Coordinate(latitude: 41.392, longitude: 2.172))
        let (shorter, half, start, closest, points) = try #require(
            try database.read { db in
                try Hike.find(1).select {
                    (
                        $0.path.simplify(degrees: 0.01).asGeometry(),
                        $0.path.transform(to: utm).portion(to: 0.5).transformToWGS84().asGeometry(),
                        $0.path.startPoint().asGeometry(),
                        $0.path.closestPoint(to: middle).asGeometry(),
                        $0.path.dissolvePoints().asGeometry()
                    )
                }
                .fetchOne(db)
            }
        )
        #expect(shorter?.coordinates.first?.map(\.elevation) == [10, 60])
        #expect(shorter?.coordinates.first?.map(\.measure) == [1_000, 1_200])
        #expect(half?.coordinates.first?.elevation == 10)
        #expect(half?.coordinates.first?.measure == 1_000)
        #expect(start.coordinates == line.coordinates.first)
        #expect(closest != nil)
        #expect(points?.coordinates.count == 4)
    }

    // An app can have functions for any line with measures. They do not know that it has elevation.
    @Test func theFunctionsForAnyMeasuredLineCanBeRead() throws {
        func parts<Path: QueryExpression>(
            of path: Path
        ) -> (
            SQLQueryExpression<Spatial<CurvesM, WGS84, Nullable>>,
            SQLQueryExpression<Spatial<CurvesM, WGS84, Nullable>>,
            SQLQueryExpression<Spatial<CurvesM, WGS84, Nullable>>
        ) where Path.QueryValue: SpatialValue, Path.QueryValue.Reference == WGS84, Path.QueryValue.Shape: Lineal & Measured {
            (path.portion(fromMeasure: 1_050, toMeasure: 1_190), path.collect(), path.simplify(degrees: 0.01))
        }
        let (portion, all, simpler) = try #require(
            try database.read { db in
                try Hike.find(1).select {
                    (parts(of: $0.path).0.asGeometry(), parts(of: $0.path).1.asGeometry(), parts(of: $0.path).2.asGeometry())
                }
                .fetchOne(db)
            }
        )
        #expect(simpler?.coordinates.first?.map(\.measure) == [1_000, 1_200])
        #expect(portion?.coordinates == [line.coordinates[1...2].map { MeasuredCoordinate($0.coordinate, measure: $0.measure) }])
        #expect(all?.coordinates.first?.count == 4)
    }

    // These were written when a line had elevation or measures, but not both.
    @Test func theFunctionsForOneKindOfLineAreStillTheSame() throws {
        func climb<Path: QueryExpression>(of path: Path) -> SQLQueryExpression<Path.QueryValue.Nullability.Number>
        where Path.QueryValue: SpatialValue, Path.QueryValue.Shape: SingleLine, Path.QueryValue.Shape.PointShape == PointZ {
            path.ascent()
        }
        func place<Path: QueryExpression>(
            of path: Path, at time: Double
        ) -> (
            SQLQueryExpression<Spatial<PointM, Path.QueryValue.Reference, Nullable>>,
            SQLQueryExpression<Spatial<PointM, Path.QueryValue.Reference, Nullable>>,
            SQLQueryExpression<Spatial<LineStringM, Path.QueryValue.Reference, Nullable>>
        )
        where
            Path.QueryValue: SpatialValue, Path.QueryValue.Reference: MetricReference, Path.QueryValue.Shape == LineStringM
        {
            (path.point(atMeasure: time), path.point(at: 0.5), path.portion(from: 0.0, to: 0.5))
        }
        let high = SQLQueryExpression<Spatial<LineStringZ, Projected, NotNull>>("GeomFromText('LINESTRING Z(0 0 5, 10 0 6)', 32631)")
        let timed = SQLQueryExpression<Spatial<LineStringM, Projected, NotNull>>("GeomFromText('LINESTRING M(0 0 5, 10 0 6)', 32631)")
        let (moment, half, part) = place(of: timed, at: 5.5)
        #expect(try database.read { try #sql("SELECT \(climb(of: high))", as: Double?.self).fetchOne($0) } == 1)
        #expect(try text(moment) == "POINT M(5 0 5.5)")
        #expect(try text(half) == "POINT M(5 0 5.5)")
        #expect(try text(part) == "LINESTRING M(0 0 5, 5 0 5.5)")
    }

    @Test(arguments: [(Double.nan, 0.0), (0.0, Double.infinity)])
    func theElevationAndTheMeasureHaveToBeNumbers(elevation: Double, measure: Double) throws {
        let wrong = ElevatedMeasuredCoordinate(line.coordinates[0].coordinate, elevation: elevation, measure: measure)
        #expect(Geometry<LineStringZM>(line.coordinates + [wrong]).queryBinding == .invalid(GeometryEncodingError.notFinite))
        #expect(Geometry<PointZM>(wrong).queryBinding == .invalid(GeometryEncodingError.notFinite))
        #expect(Geometry<LineStringZM>([line.coordinates[0]]).queryBinding == .invalid(GeometryEncodingError.lineWithOnePoint))
        #expect(Geometry<MultiLineStringZM>([]).queryBinding == .invalid(GeometryEncodingError.empty))
    }

    private func both(_ wkt: String) -> SQLQueryExpression<Spatial<LineStringZM, Projected, NotNull>> {
        SQLQueryExpression("GeomFromText(\(bind: wkt), 32631)")
    }

    private func text(_ geometry: some QueryExpression) throws -> String? {
        try database.read { try #sql("SELECT AsText(\(geometry))", as: String?.self).fetchOne($0) ?? nil }
    }
}
