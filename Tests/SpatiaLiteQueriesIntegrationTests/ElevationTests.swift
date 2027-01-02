import GRDB
import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData
import Testing

@Table private struct Hike: Identifiable {
    let id: Int
    var path: Geometry<LineStringZ>
}

@Table private struct Tour: Identifiable {
    let id: Int
    var path: Geometry<MultiLineStringZ>
}

@Table private struct Peak: Identifiable {
    let id: Int
    var location: Geometry<PointZ>
}

@Table private struct Roof: Identifiable {
    let id: Int
    var outline: Geometry<PolygonZ>
}

@Table private struct Building: Identifiable, Equatable {
    let id: Int
    var roofs: Geometry<MultiPolygonZ>
    var antennas: Geometry<MultiPointZ>
}

@Table private struct Import: Identifiable {
    let id: Int
    var shape: Geometry<GeometryCollection>
}

@Suite struct ElevationTests {
    private let database: any DatabaseWriter
    private let utm = SRID.utm(around: Coordinate(latitude: 41.387, longitude: 2.17))
    private let park = Geometry<Polygon>([[
        Coordinate(latitude: 41.38, longitude: 2.163), Coordinate(latitude: 41.38, longitude: 2.19),
        Coordinate(latitude: 41.387, longitude: 2.19), Coordinate(latitude: 41.387, longitude: 2.163),
    ]])
    private let farAway = Geometry<Polygon>([[
        Coordinate(latitude: 10, longitude: 10), Coordinate(latitude: 10, longitude: 11), Coordinate(latitude: 11, longitude: 11),
    ]])
    private let plainPark = """
        GeomFromText('POLYGON((2.163 41.38, 2.19 41.38, 2.19 41.387, 2.163 41.387, 2.163 41.38))', 4326)
        """

    init() throws {
        var configuration = Configuration()
        configuration.installSpatiaLite()
        let database = try DatabaseQueue(configuration: configuration)
        try database.write { db in
            try db.initializeSpatialMetadata(.wgs84)
            for table in ["hikes", "tours", "peaks", "roofs", "imports"] {
                try db.execute(sql: "CREATE TABLE \(table) (id INTEGER PRIMARY KEY NOT NULL)")
            }
            _ = try Hike.addGeometryColumn(\.path).fetchOne(db)
            _ = try Tour.addGeometryColumn(\.path).fetchOne(db)
            _ = try Peak.addGeometryColumn(\.location).fetchOne(db)
            _ = try Roof.addGeometryColumn(\.outline).fetchOne(db)
            _ = try Import.addGeometryColumn(\.shape).fetchOne(db)
            _ = try Hike.createSpatialIndex(\.path).fetchOne(db)
            _ = try Peak.createSpatialIndex(\.location).fetchOne(db)

            let line = [
                high(41.38, 2.16, 10), high(41.384, 2.165, 60), high(41.385, 2.1651, 62), high(41.39, 2.17, 20),
            ]
            try Hike.insert {
                Hike(id: 1, path: Geometry(line))
                Hike(id: 2, path: Geometry(line.reversed() + [high(41.4, 2.18, 5)]))
            }
            .execute(db)
            try Tour.insert {
                Tour(id: 1, path: Geometry([line]))
                Tour(id: 2, path: Geometry([line, [high(41.386, 2.18, 100), high(41.396, 2.18, 200)]]))
            }
            .execute(db)
            try Peak.insert {
                Peak(id: 1, location: Geometry(high(41.387, 2.17, 512)))
                Peak(id: 2, location: Geometry(high(41.39, 2.18, 300)))
            }
            .execute(db)
            try Roof.insert {
                Roof(id: 1, outline: Geometry([[high(41.385, 2.16, 1), high(41.385, 2.17, 2), high(41.39, 2.17, 3)]]))
            }
            .execute(db)
        }
        self.database = database
    }

    @Test func measuresLinesWithElevation() throws {
        let spot = Geometry<Point>(Coordinate(latitude: 41.386, longitude: 2.17))
        let plainSpot = "MakePoint(2.17, 41.386, 4326)"
        try expectSameRows(
            Tour.order(by: \.id).select {
                (
                    $0.path.length(),
                    $0.path.length(within: park),
                    $0.path.transform(to: utm).length(),
                    $0.path.transform(to: utm).fraction(closestTo: spot.transform(to: utm)),
                    $0.path.startPoint().wkt(),
                    $0.path.endPoint().wkt()
                )
            },
            """
            SELECT ST_Length(path, 1), ST_Length(ST_Intersection(path, \(plainPark)), 1), ST_Length(ST_Transform(path, 32631)),
                Line_Locate_Point(ST_Transform(path, 32631), ST_Transform(\(plainSpot), 32631)),
                'POINT Z(2.16 41.38 10)', CASE id WHEN 1 THEN 'POINT Z(2.17 41.39 20)' ELSE 'POINT Z(2.18 41.396 200)' END
            FROM tours ORDER BY id
            """,
            in: database
        )
    }

    @Test func thePartsOfALineKeepItsElevation() throws {
        try expectSameRows(
            Tour.order(by: \.id).select {
                (
                    $0.path.simplify(degrees: 0.001).wkt(),
                    $0.path.intersection(park).wkt(),
                    $0.path.difference(park).wkt(),
                    $0.path.reverse().wkt(),
                    $0.path.makeValid().wkt(),
                    $0.path.transform(to: utm).simplify(tolerance: 100).transformToWGS84().wkt()
                )
            },
            """
            SELECT AsText(ST_SimplifyPreserveTopology(path, 0.001)), AsText(ST_Intersection(path, \(plainPark))),
                AsText(ST_Difference(path, \(plainPark))), AsText(ST_Reverse(path)), AsText(GEOSMakeValid(path)),
                AsText(ST_Transform(ST_SimplifyPreserveTopology(ST_Transform(path, 32631), 100), 4326))
            FROM tours ORDER BY id
            """,
            in: database
        )
        try expectSameRows(
            Tour.select { ($0.path.collect().wkt(), $0.path.union().wkt()) },
            "SELECT AsText(ST_Collect(path)), AsText(ST_Union(path)) FROM tours",
            in: database
        )

        // One part comes out as a line, and more as several.
        let simplified = try database.read { db in
            try Tour.order(by: \.id).select { $0.path.simplify(degrees: 0.001).asGeometry() }.fetchAll(db)
        }
        #expect(simplified.map { $0?.coordinates } == [
            [[high(41.38, 2.16, 10), high(41.39, 2.17, 20)]],
            [[high(41.38, 2.16, 10), high(41.39, 2.17, 20)], [high(41.386, 2.18, 100), high(41.396, 2.18, 200)]],
        ])
    }

    @Test func aLineWithElevationHasEndsAndPoints() throws {
        let (start, end) = try #require(
            try database.read { db in
                try Hike.find(2).select { ($0.path.startPoint().asGeometry(), $0.path.endPoint().asGeometry()) }.fetchOne(db)
            }
        )
        #expect(start.coordinates == high(41.39, 2.17, 20))
        #expect(end.coordinates == high(41.4, 2.18, 5))

        try expectSameRows(
            Hike.order(by: \.id).select {
                (
                    $0.path.points().wkt(),
                    $0.path.transform(to: utm).points(every: 200).transformToWGS84().wkt()
                )
            },
            """
            SELECT AsText(CastToXY(ST_DissolvePoints(path))),
                AsText(ST_Transform(CastToXY(Line_Interpolate_Equidistant_Points(ST_Transform(path, 32631), 200)), 4326))
            FROM hikes ORDER BY id
            """,
            in: database
        )
    }

    // The heights of the first hike are 10, 60, 62 and 20, and the ones of the second are 20, 62, 60, 10 and 5. The second
    // tour has a pause: what is between its two parts does not count.
    @Test func addsUpTheClimbs() throws {
        try expectSameRows(
            Hike.order(by: \.id).select { ($0.path.ascent(), $0.path.descent()) },
            "SELECT column1, column2 FROM (VALUES (52.0, 42.0), (42.0, 57.0))",
            in: database
        )
        try expectSameRows(
            Tour.order(by: \.id).select { ($0.path.ascent(), $0.path.descent()) },
            "SELECT column1, column2 FROM (VALUES (52.0, 42.0), (152.0, 42.0))",
            in: database
        )
        try expectSameRows(
            Tour.order(by: \.id).select { $0.path.intersection(park).ascent() },
            """
            SELECT UphillHeight(ST_GeometryN(cut, 1)) + ifnull(UphillHeight(ST_GeometryN(cut, 2)), 0)
            FROM (SELECT id, ST_Intersection(path, \(plainPark)) AS cut FROM tours) ORDER BY id
            """,
            in: database
        )
        let highestFirst = try database.read { db in
            try Tour.where { $0.path.ascent() > 100 }.order { $0.path.ascent().desc() }.select(\.id).fetchAll(db)
        }
        #expect(highestFirst == [2])
    }

    // The two tours and the two hikes have the same first line, and the second tour goes up to 200 meters.
    @Test func findsTheLowestAndTheHighestPosition() throws {
        try expectSameRows(
            Tour.order(by: \.id).select { ($0.path.minElevation(), $0.path.maxElevation()) },
            "SELECT ST_MinZ(path), ST_MaxZ(path) FROM tours ORDER BY id",
            in: database
        )
        try expectSameRows(
            Tour.order(by: \.id).select { ($0.path.minElevation(), $0.path.maxElevation()) },
            "SELECT column1, column2 FROM (VALUES (10.0, 62.0), (10.0, 200.0))",
            in: database
        )
        try expectSameRows(
            Hike.order(by: \.id).select { ($0.path.minElevation(), $0.path.maxElevation()) },
            "SELECT column1, column2 FROM (VALUES (10.0, 62.0), (5.0, 62.0))",
            in: database
        )
        try database.read { db in
            let peaks = try Peak.order { $0.location.maxElevation().desc() }.select(\.id).fetchAll(db)
            #expect(peaks == [1, 2])
            let roof = try Roof.select { $0.outline.maxElevation() }.fetchOne(db)
            #expect(roof == 3)
            let inside = try Tour.find(1).select { $0.path.intersection(park).maxElevation() }.fetchOne(db)
            #expect(inside == 62)
            let outside = try Tour.find(1).select { $0.path.intersection(farAway).maxElevation() }.fetchOne(db)
            #expect(outside == .some(nil))
        }
    }

    @Test func pointsWithElevationCanBeSavedAndSearched() throws {
        let center = Coordinate(latitude: 41.387, longitude: 2.17)
        let peaks = try database.read { try Peak.order(by: \.id).fetchAll($0) }
        #expect(peaks.map(\.location.coordinates) == [high(41.387, 2.17, 512), high(41.39, 2.18, 300)])

        try expectSameRows(
            Peak.nearest(5, to: center, within: 1_000, by: \.location).select {
                ($0.id, $0.location.distance(to: Geometry<Point>(center)))
            },
            """
            SELECT id, ST_Distance(location, MakePoint(2.17, 41.387, 4326), 1) AS distance FROM peaks
            WHERE distance <= 1000 ORDER BY distance
            """,
            in: database
        )
    }

    @Test func areasWithElevationAreMeasuredOnTheMap() throws {
        let inside = Geometry<Point>(Coordinate(latitude: 41.386, longitude: 2.165))
        try expectSameRows(
            Roof.select {
                (
                    $0.outline.transform(to: utm).area(),
                    $0.outline.contains(inside),
                    $0.outline.intersection(park).wkt(),
                    $0.outline.difference(park).wkt(),
                    $0.outline.union().wkt(),
                    $0.outline.makeValid().wkt(),
                    $0.outline.simplify(degrees: 0.0001).wkt(),
                    $0.outline.pointOnSurface().wkt()
                )
            },
            """
            WITH flat AS (SELECT CastToXY(outline) AS outline FROM roofs)
            SELECT ST_Area(ST_Transform(outline, 32631)), ST_Contains(outline, MakePoint(2.165, 41.386, 4326)),
                AsText(ST_Intersection(outline, \(plainPark))), AsText(ST_Difference(outline, \(plainPark))),
                AsText(ST_Union(outline)), AsText(ST_UnaryUnion(ST_CollectionExtract(GEOSMakeValid(outline, 0), 3))),
                AsText(ST_SimplifyPreserveTopology(outline, 0.0001)), AsText(ST_PointOnSurface(outline))
            FROM flat
            """,
            in: database
        )
        let decoded = try database.read { db in
            try Roof.select { ($0.outline.intersection(park).asGeometry(), $0.outline.pointOnSurface().asGeometry()) }.fetchOne(db)
        }
        #expect(decoded?.0?.coordinates.count == 1)
        #expect(decoded?.1 != nil)
    }

    @Test func aColumnCanHaveSeveralAreasOrPointsWithElevation() throws {
        let roofs = Geometry<MultiPolygonZ>([
            [[high(41.385, 2.16, 1), high(41.385, 2.17, 2), high(41.39, 2.17, 3), high(41.385, 2.16, 1)]],
            [[high(41.381, 2.18, 4), high(41.381, 2.181, 4), high(41.382, 2.181, 5), high(41.381, 2.18, 4)]],
        ])
        let antennas = Geometry<MultiPointZ>([high(41.386, 2.168, 20), high(41.3815, 2.1808, 25.5)])
        let saved = try database.write { db in
            try db.execute(sql: "CREATE TABLE buildings (id INTEGER PRIMARY KEY NOT NULL)")
            #expect(try Building.addGeometryColumn(\.roofs).fetchOne(db) == true)
            #expect(try Building.addGeometryColumn(\.antennas).fetchOne(db) == true)
            #expect(try Building.addGeometryColumn(\.roofs).fetchOne(db) == false)
            #expect(try Building.createSpatialIndex(\.roofs).fetchOne(db) == true)
            try Building.insert { Building(id: 1, roofs: roofs, antennas: antennas) }.execute(db)
            return try Building.where { $0.roofs.intersects(park) }.fetchOne(db)
        }

        #expect(saved == Building(id: 1, roofs: roofs, antennas: antennas))
        #expect(saved?.roofs.parts.map(\.coordinates) == roofs.coordinates)
        #expect(saved?.antennas.parts.map(\.coordinates) == antennas.coordinates)
        try expectSameRows(
            Building.select {
                (
                    $0.roofs.wkt(), $0.antennas.wkt(), $0.roofs.geoJSON(), $0.roofs.transform(to: utm).area(),
                    $0.roofs.intersection(park).wkt()
                )
            },
            """
            SELECT 'MULTIPOLYGON Z(((2.16 41.385 1, 2.17 41.385 2, 2.17 41.39 3, 2.16 41.385 1)), \
            ((2.18 41.381 4, 2.181 41.381 4, 2.181 41.382 5, 2.18 41.381 4)))',
            'MULTIPOINT Z(2.168 41.386 20, 2.1808 41.3815 25.5)', '\(roofs.geoJSONString())',
            ST_Area(ST_Transform(roofs, 32631)), AsText(ST_Intersection(CastToXY(roofs), \(plainPark))) FROM buildings
            """,
            in: database
        )
    }

    @Test func aColumnOfCollectionsHasAnyShape() throws {
        let members: [GeometryMember] = [
            .point(Coordinate(latitude: 41.387, longitude: 2.17)),
            .lineString([Coordinate(latitude: 41.38, longitude: 2.16), Coordinate(latitude: 41.39, longitude: 2.17)]),
        ]
        let saved = try database.write { db in
            try Import.insert { Import(id: 1, shape: Geometry(members)) }.execute(db)
            return try Import.find(1).fetchOne(db)
        }
        #expect(saved?.shape.coordinates == members)
    }
}

private func high(_ latitude: Double, _ longitude: Double, _ elevation: Double) -> ElevatedCoordinate {
    ElevatedCoordinate(Coordinate(latitude: latitude, longitude: longitude), elevation: elevation)
}
