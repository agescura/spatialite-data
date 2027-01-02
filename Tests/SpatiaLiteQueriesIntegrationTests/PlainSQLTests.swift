import DependenciesTestSupport
import Foundation
import GRDB
import SpatiaLiteData
import SpatiaLiteQueries
import SQLite3
import SQLiteData
import Testing

@Table private struct Street: Identifiable {
    let id: Int
    var geometry: Geometry<LineString>
}

@Table private struct Zone: Identifiable {
    let id: Int
    var geometry: Geometry<Polygon>
}

@Suite(
    .dependencies {
        $0.defaultDatabase = try plainSQLDatabase()
    }
)
struct PlainSQLTests {
    @Dependency(\.defaultDatabase) var database

    let utm = SRID.utm(around: Coordinate(latitude: 41.387, longitude: 2.17))
    let spot = Geometry<Point>(Coordinate(latitude: 41.387, longitude: 2.17))
    let edge = Geometry<Point>(Coordinate(latitude: 41.385, longitude: 2.18))
    let square = Geometry<Polygon>(zones[0].map(coordinates))

    let plainSpot = "MakePoint(2.17, 41.387, 4326)"
    let plainEdge = "MakePoint(2.18, 41.385, 4326)"
    let plainSquare = "GeomFromText('\(polygon(zones[0]))', 4326)"

    @Test func savesTheSameBytes() throws {
        try expectSameBytes(
            Track.order(by: \.id).select { $0.geometry.blob() },
            tracks.map { "MULTILINESTRING((\($0.joined(separator: "), ("))))" }
        )
        try expectSameBytes(Street.order(by: \.id).select { $0.geometry.blob() }, streets.map { "LINESTRING(\($0))" })
        try expectSameBytes(Zone.order(by: \.id).select { $0.geometry.blob() }, zones.map(polygon))
        try expectSameBytes(SavedSpot.order(by: \.id).select { $0.geometry.blob() }, spots.map { "POINT(\($0))" })
    }

    @Test func relatesGeometries() throws {
        try expectSameRows(
            Zone.order(by: \.id).select {
                (
                    $0.geometry.intersects(square),
                    $0.geometry.touches(square),
                    $0.geometry.contains(spot),
                    $0.geometry.contains(edge),
                    $0.geometry.covers(spot),
                    $0.geometry.covers(edge),
                    $0.geometry.intersection(square).contains(spot)
                )
            },
            """
            SELECT
                ST_Intersects(geometry, \(plainSquare)),
                ST_Touches(geometry, \(plainSquare)),
                ST_Contains(geometry, \(plainSpot)),
                ST_Contains(geometry, \(plainEdge)),
                ST_Covers(geometry, \(plainSpot)),
                ST_Covers(geometry, \(plainEdge)),
                ST_Contains(geometry, \(plainSpot)) AND ST_Contains(\(plainSquare), \(plainSpot))
            FROM zones ORDER BY id
            """
        )
        try expectSameRows(
            Street.order(by: \.id).select { ($0.geometry.isWithin(square), $0.geometry.isCovered(by: square)) },
            """
            SELECT ST_Within(geometry, \(plainSquare)), ST_CoveredBy(geometry, \(plainSquare))
            FROM streets ORDER BY id
            """
        )
    }

    // The second zone goes around the other way and starts at another point.
    @Test func comparesTheShareOfTwoGeometries() throws {
        let turned = Geometry<Polygon>(square.coordinates.map { $0.dropLast().reversed() })
        try expectSameRows(
            Zone.order(by: \.id).select {
                (
                    $0.geometry.overlaps(square),
                    square.overlaps($0.geometry),
                    $0.geometry.isEqual(to: turned),
                    $0.geometry.isDisjoint(from: square),
                    $0.geometry.isDisjoint(from: spot)
                )
            },
            """
            SELECT
                ST_Overlaps(geometry, \(plainSquare)),
                ST_Overlaps(\(plainSquare), geometry),
                ST_Equals(geometry, \(plainSquare)),
                NOT ST_Intersects(geometry, \(plainSquare)),
                NOT ST_Intersects(geometry, \(plainSpot))
            FROM zones ORDER BY id
            """
        )
        try expectSameRows(
            Street.order(by: \.id).select {
                ($0.geometry.crosses(square), square.crosses($0.geometry), $0.geometry.isDisjoint(from: square))
            },
            """
            SELECT
                ST_Crosses(geometry, \(plainSquare)),
                ST_Crosses(\(plainSquare), geometry),
                ST_Disjoint(geometry, \(plainSquare))
            FROM streets ORDER BY id
            """
        )
    }

    // Inside the last zone, on its edge, in a corner, in its hole, on the edge of the hole, in a corner of it, and outside.
    @Test(arguments: [
        "2.252 41.452", "2.25 41.455", "2.27 41.46", "2.26 41.455", "2.255 41.455", "2.265 41.457", "2.24 41.455",
    ])
    func anAreaCoversThePointsOfItsEdges(position: String) throws {
        let point = Geometry<Point>(coordinates(position)[0])
        let plainPoint = "GeomFromText('POINT(\(position))', 4326)"
        // The first point is inside, so the area always touches the group, but it does not always cover it.
        let group = Geometry<MultiPoint>(coordinates("2.252 41.452, \(position)"))
        let plainGroup = "GeomFromText('MULTIPOINT(2.252 41.452, \(position))', 4326)"
        try expectSameRows(
            Zone.order(by: \.id).select {
                (
                    $0.geometry.covers(point),
                    point.isCovered(by: $0.geometry),
                    $0.geometry.transform(to: utm).covers(point.transform(to: utm)),
                    $0.geometry.contains(point),
                    $0.geometry.covers(group),
                    group.isCovered(by: $0.geometry)
                )
            },
            """
            SELECT
                ST_Covers(geometry, \(plainPoint)),
                ST_CoveredBy(\(plainPoint), geometry),
                ST_Covers(ST_Transform(geometry, 32631), ST_Transform(\(plainPoint), 32631)),
                ST_Contains(geometry, \(plainPoint)),
                ST_Covers(geometry, \(plainGroup)),
                ST_CoveredBy(\(plainGroup), geometry)
            FROM zones ORDER BY id
            """
        )
    }

    @Test func measuresGeometries() throws {
        try expectSameRows(
            Track.order(by: \.id).select {
                (
                    $0.geometry.length(),
                    $0.geometry.length(within: square),
                    $0.geometry.startPoint().distance(to: spot),
                    $0.geometry.transform(to: utm).length(),
                    $0.geometry.transform(to: utm).distance(to: spot.transform(to: utm)),
                    $0.geometry.transform(to: utm).hausdorffDistance(to: square.transform(to: utm))
                )
            },
            """
            SELECT
                ST_Length(geometry, 1),
                ST_Length(ST_Intersection(geometry, \(plainSquare)), 1),
                ST_Distance(ST_PointN(ST_GeometryN(geometry, 1), 1), \(plainSpot), 1),
                ST_Length(ST_Transform(geometry, 32631)),
                ST_Distance(ST_Transform(geometry, 32631), ST_Transform(\(plainSpot), 32631)),
                ST_HausdorffDistance(ST_Transform(geometry, 32631), ST_Transform(\(plainSquare), 32631))
            FROM tracks ORDER BY id
            """
        )
        try expectSameRows(
            Zone.order(by: \.id).select {
                (
                    $0.geometry.transform(to: utm).area(),
                    $0.geometry.transform(to: utm).simplify(tolerance: 50).area(),
                    $0.geometry.transform(to: utm).buffer(meters: 100).area(),
                    $0.geometry.transform(to: utm).buffer(meters: -300).area()
                )
            },
            """
            SELECT
                ST_Area(ST_Transform(geometry, 32631)),
                ST_Area(ST_SimplifyPreserveTopology(ST_Transform(geometry, 32631), 50)),
                ST_Area(ST_Buffer(ST_Transform(geometry, 32631), 100)),
                ST_Area(ST_Buffer(ST_Transform(geometry, 32631), -300))
            FROM zones ORDER BY id
            """
        )
    }

    @Test func reshapesLines() throws {
        try expectSameRows(
            Track.order(by: \.id).select {
                (
                    $0.geometry.startPoint().wkt(),
                    $0.geometry.endPoint().wkt(),
                    $0.geometry.reverse().wkt(),
                    $0.geometry.points().wkt(),
                    $0.geometry.intersection(square).wkt(),
                    $0.geometry.difference(square).wkt(),
                    $0.geometry.simplify(degrees: 0.002).wkt()
                )
            },
            """
            WITH ends AS (
                SELECT
                    id,
                    geometry,
                    ST_GeometryN(geometry, 1) AS firstLine,
                    ST_GeometryN(geometry, ST_NumGeometries(geometry)) AS lastLine
                FROM tracks
            )
            SELECT
                ST_AsText(ST_PointN(firstLine, 1)),
                ST_AsText(ST_PointN(lastLine, ST_NumPoints(lastLine))),
                ST_AsText(ST_Reverse(geometry)),
                ST_AsText(ST_DissolvePoints(geometry)),
                ST_AsText(ST_Intersection(geometry, \(plainSquare))),
                ST_AsText(ST_Difference(geometry, \(plainSquare))),
                ST_AsText(ST_SimplifyPreserveTopology(geometry, 0.002))
            FROM ends ORDER BY id
            """
        )
        try expectSameRows(
            Street.order(by: \.id).select {
                (
                    $0.geometry.startPoint().wkt(),
                    $0.geometry.endPoint().wkt(),
                    $0.geometry.transform(to: utm).fraction(closestTo: spot.transform(to: utm)),
                    $0.geometry.transform(to: utm).closestPoint(to: spot.transform(to: utm)).transformToWGS84().wkt(),
                    $0.geometry.transform(to: utm).points(every: 100).transformToWGS84().wkt(),
                    $0.geometry.transform(to: utm).simplify(tolerance: 500).transformToWGS84().wkt()
                )
            },
            """
            WITH meters AS (
                SELECT id, geometry, ST_Transform(geometry, 32631) AS line, ST_Transform(\(plainSpot), 32631) AS spot
                FROM streets
            )
            SELECT
                ST_AsText(ST_PointN(geometry, 1)),
                ST_AsText(ST_PointN(geometry, ST_NumPoints(geometry))),
                ST_Line_Locate_Point(line, spot),
                ST_AsText(ST_Transform(ST_ClosestPoint(line, spot), 4326)),
                ST_AsText(ST_Transform(CastToXY(ST_Line_Interpolate_Equidistant_Points(line, 100)), 4326)),
                ST_AsText(ST_Transform(ST_SimplifyPreserveTopology(line, 500), 4326))
            FROM meters ORDER BY id
            """
        )
    }

    @Test func reshapesAreas() throws {
        try expectSameRows(
            Zone.order(by: \.id).select {
                (
                    $0.geometry.exteriorRing().wkt(),
                    $0.geometry.pointOnSurface().wkt(),
                    $0.geometry.intersection(square).wkt(),
                    $0.geometry.difference(square).wkt(),
                    $0.geometry.difference(square).ifNull($0.geometry.intersection(square)).wkt(),
                    $0.geometry.simplify(degrees: 0.001).wkt(),
                    $0.geometry.buffer(degrees: 0.001).wkt(),
                    $0.geometry.buffer(degrees: -0.004).wkt()
                )
            },
            """
            SELECT
                ST_AsText(ST_ExteriorRing(geometry)),
                ST_AsText(ST_PointOnSurface(geometry)),
                CASE ST_Dimension(common) WHEN 2 THEN ST_AsText(common) END,
                ST_AsText(ST_Difference(geometry, \(plainSquare))),
                ST_AsText(ifnull(ST_Difference(geometry, \(plainSquare)), common)),
                ST_AsText(ST_SimplifyPreserveTopology(geometry, 0.001)),
                ST_AsText(ST_Buffer(geometry, 0.001)),
                ST_AsText(ST_Buffer(geometry, -0.004))
            FROM (SELECT id, geometry, ST_Intersection(geometry, \(plainSquare)) AS common FROM zones) ORDER BY id
            """
        )
    }

    @Test func gathersManyGeometriesIntoOne() throws {
        try expectSameRows(
            SavedSpot.select { ($0.geometry.collect().wkt(), $0.geometry.collect().concaveHull(factor: 2).wkt()) },
            "SELECT ST_AsText(ST_Collect(geometry)), ST_AsText(ConcaveHull(ST_Collect(geometry), 2)) FROM savedSpots"
        )
        try expectSameRows(
            Track.select { ($0.geometry.collect().wkt(), $0.geometry.union().wkt()) },
            "SELECT ST_AsText(ST_Collect(geometry)), ST_AsText(ST_Union(geometry)) FROM tracks"
        )
        try expectSameRows(
            Zone.select { $0.geometry.union().wkt() },
            "SELECT ST_AsText(ST_Union(geometry)) FROM zones"
        )
    }

    @Test func aConvexHullGoesAroundEverything() throws {
        try expectSameRows(
            SavedSpot.select { ($0.geometry.collect().convexHull().wkt(), $0.geometry.extent().convexHull().wkt()) },
            """
            SELECT ST_AsText(ST_ConvexHull(ST_Collect(geometry))), ST_AsText(ST_ConvexHull(Extent(geometry)))
            FROM savedSpots
            """
        )
        try expectSameRows(
            Track.order(by: \.id).select { $0.geometry.convexHull().wkt() },
            """
            SELECT CASE GeometryType(ST_ConvexHull(geometry)) WHEN 'POLYGON' THEN ST_AsText(ST_ConvexHull(geometry)) END
            FROM tracks ORDER BY id
            """
        )
        // A hull has no holes, and it is never smaller than its area.
        try expectSameRows(
            Zone.order(by: \.id).select {
                ($0.geometry.convexHull().wkt(), $0.geometry.convexHull().covers($0.geometry))
            },
            "SELECT ST_AsText(ST_ConvexHull(geometry)), 1 FROM zones ORDER BY id"
        )
    }

    @Test(arguments: ["2.17 41.387", "2.17 41.387, 2.18 41.39", "2.17 41.387, 2.18 41.387, 2.19 41.387"])
    func pointsOnOneLineHaveNoConvexHull(points: String) throws {
        let group = Geometry<MultiPoint>(coordinates(points))
        let hull = try database.read { try Select<Geometry<Surface>?, _, _>(group.convexHull().asGeometry()).fetchOne($0) }
        #expect(hull == .some(nil))
    }

    @Test func theConvexHullOfAHillHasNoElevation() throws {
        let hill = SQLQueryExpression<Spatial<LineStringZ, WGS84, NotNull>>(
            "GeomFromText('LINESTRING Z(2 41 10, 3 41 20, 3 42 30)', 4326)"
        )
        let hull = try database.read { try Select<String?, _, _>(hill.convexHull().wkt()).fetchOne($0) }
        #expect(hull == "POLYGON((2 41, 3 42, 3 41, 2 41))")
    }

    // The plain SQL looks for the four sides one by one.
    @Test func theExtentIsAroundEveryRow() throws {
        try insertSpots(around: Coordinate(latitude: 41.387, longitude: 2.17))
        func plainSQL(_ table: String, where filter: String = "1") -> String {
            """
            SELECT AsText(BuildMbr(
                min(MbrMinX(geometry)), min(MbrMinY(geometry)), max(MbrMaxX(geometry)), max(MbrMaxY(geometry)), 4326
            )) FROM \(table) WHERE \(filter)
            """
        }

        try expectSameRows(SavedSpot.select { $0.geometry.extent().wkt() }, plainSQL("savedSpots"))
        try expectSameRows(
            SavedSpot.where { ($0.id % 7).eq(3) }.select { $0.geometry.extent().wkt() },
            plainSQL("savedSpots", where: "id % 7 = 3")
        )
        try expectSameRows(Track.select { $0.geometry.extent().wkt() }, plainSQL("tracks"))
        try expectSameRows(
            Zone.select { $0.geometry.transform(to: utm).extent().area() },
            """
            SELECT (max(MbrMaxX(g)) - min(MbrMinX(g))) * (max(MbrMaxY(g)) - min(MbrMinY(g)))
            FROM (SELECT ST_Transform(geometry, 32631) AS g FROM zones)
            """
        )
        let (one, none) = try database.read { db in
            try (
                SavedSpot.find(100).select { $0.geometry.extent().asGeometry() }.fetchOne(db),
                SavedSpot.find(-1).select { $0.geometry.extent().asGeometry() }.fetchOne(db)
            )
        }
        #expect(one??.coordinates.count == 1)
        #expect(none == .some(nil))
    }

    @Test func writesAndReadsText() throws {
        try expectSameRows(
            Track.order(by: \.id).select {
                ($0.geometry.geoJSON(precision: 2), $0.geometry.byteCount(), $0.geometry.compressed().byteCount())
            },
            "SELECT AsGeoJSON(geometry, 2), length(geometry), length(CompressGeometry(geometry)) FROM tracks ORDER BY id"
        )
        // A line has NumPoints, and an area has the ones of its rings, with the first one again at the end.
        try expectSameRows(
            Track.order(by: \.id).select {
                let simpler = $0.geometry.simplify(degrees: 0.01)
                return ($0.geometry.positionCount(), simpler.positionCount(), simpler.byteCount())
            },
            """
            SELECT ST_NPoints(geometry), ST_NPoints(ST_SimplifyPreserveTopology(geometry, 0.01)),
                length(ST_SimplifyPreserveTopology(geometry, 0.01))
            FROM tracks ORDER BY id
            """
        )
        let triangle = Geometry<Polygon>([[
            Coordinate(latitude: 0, longitude: 0), Coordinate(latitude: 0, longitude: 1), Coordinate(latitude: 1, longitude: 0),
        ]])
        let missing = SQLQueryExpression<Geometry<Polygon>?>("NULL")
        let (positions, noPositions, noBytes) = try #require(
            try database.read { db in
                try Select(triangle.positionCount(), missing.positionCount(), missing.byteCount()).fetchOne(db)
            }
        )
        #expect(positions == 4)
        #expect(noPositions == nil)
        #expect(noBytes == nil)

        let line = #"{"type":"LineString","coordinates":[[2.17,41.387],[2.17,41.39]]}"#
        let mixed = #"{"type":"GeometryCollection","geometries":[{"type":"Point","coordinates":[2.17,41.387]},\#(line)]}"#
        try expectSameBytes(
            Select<SpatiaLiteBlob<Point, WGS84>, _, _>(Geometry<Point>.make(latitude: 41.387, longitude: 2.17).blob()),
            ["POINT(2.17 41.387)"]
        )
        try expectSameBytes(
            Select<SpatiaLiteBlob<MultiLineString, WGS84>?, _, _>(Geometry<MultiLineString>.fromGeoJSON(line).blob()),
            ["MULTILINESTRING((2.17 41.387, 2.17 41.39))"]
        )
        try expectSameBytes(
            Select<SpatiaLiteBlob<GeometryCollection, WGS84>?, _, _>(Geometry<GeometryCollection>.fromGeoJSON(mixed).blob()),
            ["GEOMETRYCOLLECTION(POINT(2.17 41.387), LINESTRING(2.17 41.387, 2.17 41.39))"]
        )
    }

    @Test(arguments: [
        ("31N", 41.387, 2.17), ("30N", 40.4168, -3.7038), ("56S", -33.8688, 151.2093),
        ("18N", 40.7128, -74.006), ("17S", -0.1807, -78.4678), ("60N", 0, 180), ("1N", 0, -180),
    ])
    func choosesTheUTMZone(name: String, latitude: Double, longitude: Double) throws {
        let srid = try database.read {
            try Int.fetchOne($0, sql: "SELECT srid FROM spatial_ref_sys WHERE ref_sys_name = 'WGS 84 / UTM zone \(name)'")
        }
        #expect(SRID.utm(around: Coordinate(latitude: latitude, longitude: longitude)).rawValue == srid)
    }

    @Test func searchesTheSpatialIndex() throws {
        let box = SearchFrame.box(
            southWest: Coordinate(latitude: 41.38, longitude: 2.16),
            northEast: Coordinate(latitude: 41.39, longitude: 2.18)
        )
        try expectSameRows(
            SavedSpot.where { $0.geometry.spatialIndexIntersects(box) }.order(by: \.id).select(\.id),
            "SELECT id FROM savedSpots WHERE ST_X(geometry) BETWEEN 2.16 AND 2.18 AND ST_Y(geometry) BETWEEN 41.38 AND 41.39 ORDER BY id"
        )
        try expectSameRows(
            Track.where { $0.geometry.spatialIndexIntersects(.bounds(of: square)) }.order(by: \.id).select(\.id),
            "SELECT id FROM tracks WHERE MbrIntersects(geometry, \(plainSquare)) ORDER BY id"
        )
        try expectSameRows(
            Track.where { $0.geometry.isInSpatialIndex() }.order(by: \.id).select(\.id),
            "SELECT id FROM tracks WHERE geometry IS NOT NULL ORDER BY id"
        )
    }

    @Test func searchesTheSpatialIndexForEachRowOfAJoin() throws {
        try expectSameRows(
            spotsInTheBoundsOfZones,
            """
            SELECT zones.id AS zone, savedSpots.id AS spot
            FROM zones JOIN savedSpots ON MbrIntersects(savedSpots.geometry, zones.geometry)
            ORDER BY zones.id, savedSpots.id
            """
        )
    }

    @Test func leavesNoStatementOpenAfterAJoin() throws {
        let (before, after) = try database.read { db in
            // The first time, the database keeps the statement of the query to use it again.
            _ = try spotsInTheBoundsOfZones.fetchAll(db)
            let before = openStatements(db)
            _ = try spotsInTheBoundsOfZones.fetchAll(db)
            return (before, openStatements(db))
        }

        #expect(after == before)
    }

    // A 32-bit float can store 2.25 but not 2.17, and the index rounds the others to 2.25.
    @Test(arguments: [2.17, 2.25, 2.25.nextUp, 2.25.nextDown, -2.25.nextUp, -2.25.nextDown, 2.250_000_000_000_4])
    func findsTheSpotsOnTheEdgeOfTheFrame(degrees: Double) throws {
        let corner = Coordinate(latitude: degrees, longitude: degrees)
        let frames: [SearchFrame] = [
            .box(southWest: corner, northEast: Coordinate(latitude: degrees + 1, longitude: degrees + 1)),
            .box(southWest: Coordinate(latitude: degrees - 1, longitude: degrees - 1), northEast: corner),
            .bounds(of: Geometry<Point>(corner)),
        ]
        try database.write { db in
            try SavedSpot.insert { SavedSpot(id: 100, geometry: Geometry(corner)) }.execute(db)
        }

        let found = try database.read { db in
            try frames.map { frame in
                try SavedSpot.where { $0.geometry.spatialIndexIntersects(frame) }.select(\.id).fetchAll(db)
            }
        }

        #expect(found == [[100], [100], [100]])
    }

    @Test(arguments: [0, 41.387, 78, 89])
    func findsTheSpotsWithinARadius(latitude: Double) throws {
        let center = Coordinate(latitude: latitude, longitude: 2.17)
        try insertSpots(around: center)

        try expectSameRows(
            SavedSpot.where { $0.geometry.isWithin(meters: 1_500, of: center) }.order(by: \.id).select(\.id),
            """
            SELECT id FROM savedSpots
            WHERE ST_Distance(geometry, MakePoint(2.17, \(latitude), 4326), 1) <= 1500
            ORDER BY id
            """
        )
    }

    @Test(arguments: [0, 41.387, 78, 89], [3, 1_000])
    func findsTheNearestSpotsWithinARadius(latitude: Double, limit: Int) throws {
        let center = Coordinate(latitude: latitude, longitude: 2.17)
        try insertSpots(around: center)

        try expectSameRows(
            SavedSpot.nearest(limit, to: center, within: 1_500, by: \.geometry).select(\.id),
            """
            SELECT id FROM savedSpots
            WHERE ST_Distance(geometry, MakePoint(2.17, \(latitude), 4326), 1) <= 1500
            ORDER BY ST_Distance(geometry, MakePoint(2.17, \(latitude), 4326), 1)
            LIMIT \(limit)
            """
        )
    }

    @Test(arguments: [1, 5, 1_000])
    func findsTheNearestSpotsThatPassAnotherFilter(limit: Int) throws {
        let center = Coordinate(latitude: 41.387, longitude: 2.17)
        try insertSpots(around: center)

        try expectSameRows(
            SavedSpot
                .where { ($0.id % 7).eq(3) }
                .nearest(limit, to: center, within: 1_500, by: \.geometry)
                .select(\.id),
            """
            SELECT id FROM savedSpots
            WHERE id % 7 = 3 AND ST_Distance(geometry, MakePoint(2.17, 41.387, 4326), 1) <= 1500
            ORDER BY ST_Distance(geometry, MakePoint(2.17, 41.387, 4326), 1)
            LIMIT \(limit)
            """
        )
    }

    // The plain SQL measures in a projection that keeps the distances from the center. The radius is measured in UTM, which
    // is up to 0.1% different, so nothing in the table is close to its edge.
    @Test(arguments: [0, 41.387, -60], [1, 5, 1_000])
    func findsTheNearestTracksAndZonesWithinARadius(latitude: Double, limit: Int) throws {
        let center = Coordinate(latitude: latitude, longitude: 3)
        try insertTracks(around: center)
        try insertZones(around: center)
        func plainSQL(_ table: String, where filter: String = "1") -> String {
            let distance = """
                ST_Distance(MakePoint(0, 0, 32631), ST_Transform(geometry, 32631, NULL, \
                '+proj=longlat +datum=WGS84', '+proj=aeqd +lat_0=\(latitude) +lon_0=3 +datum=WGS84 +units=m'))
                """
            return """
                SELECT id FROM \(table) WHERE \(filter) AND \(distance) <= 1014 ORDER BY \(distance) LIMIT \(limit)
                """
        }

        try expectSameRows(
            Track.nearest(limit, to: center, within: 1_014, by: \.geometry).select(\.id),
            plainSQL("tracks")
        )
        try expectSameRows(
            Track
                .where { ($0.id % 7).eq(3) }
                .nearest(limit, to: center, within: 1_014, by: \.geometry)
                .select(\.id),
            plainSQL("tracks", where: "id % 7 = 3")
        )
        try expectSameRows(
            Zone.nearest(limit, to: center, within: 1_014, by: \.geometry).select(\.id),
            plainSQL("zones")
        )
    }

    @Test(arguments: [0, -16.8, 78, 89], [179.9, -179.9, 180, -180])
    func findsTheSpotsOnBothSidesOfThe180Meridian(latitude: Double, longitude: Double) throws {
        let center = Coordinate(latitude: latitude, longitude: longitude)
        let plainCenter = "MakePoint(\(longitude), \(latitude), 4326)"
        try insertSpotsAroundThe180Meridian(latitude: latitude)

        try expectSameRows(
            SavedSpot.where { $0.geometry.isWithin(meters: 30_000, of: center) }.order(by: \.id).select(\.id),
            "SELECT id FROM savedSpots WHERE ST_Distance(geometry, \(plainCenter), 1) <= 30000 ORDER BY id"
        )
        try expectSameRows(
            SavedSpot.nearest(7, to: center, within: 30_000, by: \.geometry).order(by: \.id).select(\.id),
            """
            SELECT id FROM savedSpots WHERE ST_Distance(geometry, \(plainCenter), 1) <= 30000
            ORDER BY ST_Distance(geometry, \(plainCenter), 1), id LIMIT 7
            """
        )
    }

    // The same rectangle can come as 179.9 to -179.8, or as 179.9 to 180.2.
    @Test(arguments: [
        (179.9, -179.8, "ST_X(geometry) >= 179.9 OR ST_X(geometry) <= -179.8"),
        (179.9, 180.2, "ST_X(geometry) >= 179.9 OR ST_X(geometry) <= -179.8"),
        (-180.1, -179.8, "ST_X(geometry) >= 179.9 OR ST_X(geometry) <= -179.8"),
        (180.05, 180.2, "ST_X(geometry) BETWEEN -179.95 AND -179.8"),
        (-180.2, -180.05, "ST_X(geometry) BETWEEN 179.8 AND 179.95"),
        (179.8, 180, "ST_X(geometry) BETWEEN 179.8 AND 180"),
        (-179.9, 179.9, "ST_X(geometry) BETWEEN -179.9 AND 179.9"),
        (-180, 180, "1"),
        (-100, 260.5, "1"),
        (-.infinity, .infinity, "1"),
    ])
    func findsTheSpotsOfABoxAroundThe180Meridian(west: Double, east: Double, condition: String) throws {
        try insertSpotsAroundThe180Meridian(latitude: -16.8)
        let box = SearchFrame.box(
            southWest: Coordinate(latitude: -16.85, longitude: west),
            northEast: Coordinate(latitude: -16.75, longitude: east)
        )

        try expectSameRows(
            SavedSpot.where { $0.geometry.spatialIndexIntersects(box) }.order(by: \.id).select(\.id),
            "SELECT id FROM savedSpots WHERE ST_Y(geometry) BETWEEN -16.85 AND -16.75 AND (\(condition)) ORDER BY id"
        )
    }

    @Test(arguments: [Double.nan, .infinity])
    func aBoxWithoutLongitudesFindsNothing(longitude: Double) throws {
        let box = SearchFrame.box(
            southWest: Coordinate(latitude: -90, longitude: longitude),
            northEast: Coordinate(latitude: 90, longitude: longitude)
        )

        let found = try database.read { db in
            try SavedSpot.where { $0.geometry.spatialIndexIntersects(box) }.fetchCount(db)
        }

        #expect(found == 0)
    }

    @Test(arguments: [179.95, -179.95])
    func findsTheTracksOnBothSidesOfThe180Meridian(longitude: Double) throws {
        let center = Coordinate(latitude: -17, longitude: longitude)
        try database.write { db in
            try Track.insert {
                for (id, west) in [179.7, 179.8, 179.95, -180, -179.95, -179.8].enumerated() {
                    Track(id: 100 + id, geometry: Geometry([[
                        Coordinate(latitude: -17, longitude: west),
                        Coordinate(latitude: -17.01, longitude: west + 0.05),
                    ]]))
                }
            }
            .execute(db)
        }

        try expectSameRows(
            Track.where { $0.geometry.isWithin(meters: 20_000, of: center) }.order(by: \.id).select(\.id),
            """
            SELECT id FROM tracks
            WHERE ST_Distance(ST_Transform(geometry, 32760), ST_Transform(MakePoint(\(longitude), -17, 4326), 32760)) <= 20000
            ORDER BY id
            """
        )
    }

    @Test(arguments: [0, 41.387, 78])
    func findsTheTracksWithinARadius(latitude: Double) throws {
        let center = Coordinate(latitude: latitude, longitude: 2.17)
        try insertTracks(around: center)

        try expectSameRows(
            Track.where { $0.geometry.isWithin(meters: 1_500, of: center) }.order(by: \.id).select(\.id),
            """
            SELECT id FROM tracks
            WHERE ST_Distance(ST_Transform(geometry, 32631), ST_Transform(MakePoint(2.17, \(latitude), 4326), 32631)) <= 1500
            ORDER BY id
            """
        )
    }
}

extension PlainSQLTests {
    private var spotsInTheBoundsOfZones: some StructuredQueriesCore.Statement<(Int, Int)> {
        Zone
            .join(SavedSpot.all) { $1.geometry.spatialIndexIntersects(.bounds(of: $0.geometry)) }
            .order { ($0.id, $1.id) }
            .select { ($0.id, $1.id) }
    }

    private func openStatements(_ db: Database) -> Int {
        sequence(first: sqlite3_next_stmt(db.sqliteConnection, nil)) { sqlite3_next_stmt(db.sqliteConnection, $0) }
            .prefix { $0 != nil }
            .count
    }

    // The point is on the first geometry, and as far from the second one as the geometries are.
    @Test func theClosestPointOfGeometriesThatCrossIsWhereTheyCross() throws {
        let square = "POLYGON((0 0, 100 0, 100 100, 0 100, 0 0))"

        try expectClosestPoint(of: Polygon.self, square, to: Point.self, "POINT(40 50)", isCrossing: true)
        try expectClosestPoint(of: Polygon.self, square, to: Point.self, "POINT(0 50)", isCrossing: true)
        try expectClosestPoint(of: Polygon.self, square, to: Point.self, "POINT(-40 50)", isCrossing: false)
        try expectClosestPoint(of: Polygon.self, square, to: LineString.self, "LINESTRING(40 50, 60 50)", isCrossing: true)
        try expectClosestPoint(of: LineString.self, "LINESTRING(40 50, 60 50)", to: Polygon.self, square, isCrossing: true)
        try expectClosestPoint(
            of: Polygon.self, square, to: Polygon.self, "POLYGON((40 40, 60 40, 60 60, 40 40))", isCrossing: true
        )
        try expectClosestPoint(
            of: LineString.self, "LINESTRING(0 0, 100 100)", to: LineString.self, "LINESTRING(0 100, 100 0)",
            isCrossing: true
        )
        try expectClosestPoint(
            of: LineString.self, "LINESTRING(0 0, 100 100)", to: LineString.self, "LINESTRING(200 0, 200 100)",
            isCrossing: false
        )
        try expectClosestPoint(
            of: GeometryCollection.self, "GEOMETRYCOLLECTION(POINT(300 300), \(square))", to: Point.self, "POINT(40 50)",
            isCrossing: true
        )
    }

    private func expectClosestPoint<Shape: GeometryShape, Other: GeometryShape>(
        of shape: Shape.Type, _ wkt: String, to other: Other.Type, _ otherWKT: String, isCrossing: Bool,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let geometry = SQLQueryExpression<Spatial<Shape, Projected, NotNull>>("GeomFromText(\(bind: wkt), 32631)")
        let other = SQLQueryExpression<Spatial<Other, Projected, NotNull>>("GeomFromText(\(bind: otherWKT), 32631)")
        let closest = geometry.closestPoint(to: other)
        let plainDistance = "ST_Distance(GeomFromText('\(wkt)', 32631), GeomFromText('\(otherWKT)', 32631))"

        try expectSameRows(
            Select(closest.distance(to: geometry), closest.distance(to: other)),
            "SELECT 0.0, \(plainDistance)",
            sourceLocation: sourceLocation
        )
        let distance = try database.read { try Double.fetchOne($0, sql: "SELECT \(plainDistance)") }
        #expect((distance == 0) == isCrossing, sourceLocation: sourceLocation)
    }

    private func expectSameRows<each Value: QueryRepresentable>(
        _ query: some StructuredQueriesCore.Statement<(repeat each Value)>,
        _ sql: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws where repeat (each Value).QueryOutput: DatabaseValueConvertible {
        try SpatiaLiteQueriesIntegrationTests.expectSameRows(query, sql, in: database, sourceLocation: sourceLocation)
    }

    private func expectSameBytes<Shape>(
        _ query: some StructuredQueriesCore.Statement<SpatiaLiteBlob<Shape, WGS84>>,
        _ texts: [String],
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let typed = try database.read { try query.fetchAll($0).map { Data($0.bytes) } }
        #expect(try typed == plainBytes(texts), sourceLocation: sourceLocation)
    }

    private func expectSameBytes<Shape>(
        _ query: some StructuredQueriesCore.Statement<SpatiaLiteBlob<Shape, WGS84>?>,
        _ texts: [String],
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let typed = try database.read { try query.fetchAll($0).map { $0.map { Data($0.bytes) } } }
        #expect(try typed == plainBytes(texts), sourceLocation: sourceLocation)
    }

    private func plainBytes(_ texts: [String]) throws -> [Data?] {
        try database.read { db in
            try texts.map { try Data.fetchOne(db, sql: "SELECT GeomFromText('\($0)', 4326)") }
        }
    }

    private func insertSpots(around center: Coordinate) throws {
        let nearAndFar = stride(from: 10.0, through: 2_500, by: 10)
        let onBothSidesOfTheRadius = stride(from: 1_480.0, through: 1_520, by: 0.1)
        try database.write { db in
            try SavedSpot.insert {
                for (index, coordinate) in spiral(Array(nearAndFar) + onBothSidesOfTheRadius, around: center).enumerated() {
                    SavedSpot(id: 100 + index, geometry: Geometry(coordinate))
                }
            }
            .execute(db)
        }
    }

    private func insertSpotsAroundThe180Meridian(latitude: Double) throws {
        let longitudes = stride(from: 17_970, through: 18_000, by: 5).map { Double($0) / 100 }
        try database.write { db in
            try SavedSpot.insert {
                for (index, longitude) in (longitudes + longitudes.map { -$0 } + [2.17]).enumerated() {
                    SavedSpot(id: 100 + index, geometry: Geometry(Coordinate(latitude: latitude, longitude: longitude)))
                    SavedSpot(id: 200 + index, geometry: Geometry(Coordinate(latitude: latitude + 0.1, longitude: longitude)))
                }
            }
            .execute(db)
        }
    }

    private func insertTracks(around center: Coordinate) throws {
        let ends = spiral(Array(stride(from: 10.0, through: 2_500, by: 10)), around: center)
        try database.write { db in
            try Track.insert {
                for (index, (start, end)) in zip(ends, ends.dropFirst(3)).enumerated() {
                    Track(id: 100 + index, geometry: Geometry([[start, end]]))
                }
            }
            .execute(db)
        }
    }

    // The center is inside the first zone.
    private func insertZones(around center: Coordinate) throws {
        let middles = [center] + spiral(Array(stride(from: 10.0, through: 2_500, by: 10)), around: center)
        try database.write { db in
            try Zone.insert {
                for (index, middle) in middles.enumerated() {
                    let south = middle.latitude - 0.000_01
                    Zone(
                        id: 100 + index,
                        geometry: Geometry([[
                            Coordinate(latitude: south, longitude: middle.longitude - 0.000_01),
                            Coordinate(latitude: south, longitude: middle.longitude + 0.000_01),
                            Coordinate(latitude: middle.latitude + 0.000_01, longitude: middle.longitude),
                        ]])
                    )
                }
            }
            .execute(db)
        }
    }

    private func spiral(_ distances: [Double], around center: Coordinate) -> [Coordinate] {
        distances.enumerated().map { index, meters in
            let angle = Double(index) * 2.4
            return Coordinate(
                latitude: center.latitude + meters / 111_320 * sin(angle),
                longitude: center.longitude + meters / 111_320 * cos(angle) / cos(center.latitude * .pi / 180)
            )
        }
    }
}

private func coordinates(_ text: String) -> [Coordinate] {
    text.split(separator: ", ").map { pair in
        let numbers = pair.split(separator: " ").compactMap { Double($0) }
        return Coordinate(latitude: numbers[1], longitude: numbers[0])
    }
}

private func polygon(_ rings: [String]) -> String {
    "POLYGON((\(rings.joined(separator: "), ("))))"
}

private let tracks = [
    ["2.165 41.387, 2.165 41.39, 2.165 41.393"],
    ["2.17 41.387, 2.17 41.38"],
    ["2.16 41.385, 2.175 41.386", "2.18 41.395, 2.19 41.4, 2.195 41.401"],
    ["2.25 41.45, 2.26 41.46"],
]

private let streets = [
    "2.16 41.387, 2.175 41.3871, 2.18 41.392",
    "2.162 41.38, 2.178 41.38",
    "2.2 41.4, 2.21 41.405",
]

private let zones = [
    ["2.16 41.38, 2.18 41.38, 2.18 41.39, 2.16 41.39, 2.16 41.38"],
    ["2.18 41.38, 2.2 41.38, 2.2 41.39, 2.18 41.39, 2.18 41.38"],
    ["2.165 41.384, 2.176 41.384, 2.17 41.392, 2.165 41.384"],
    [
        "2.25 41.45, 2.26 41.4501, 2.27 41.45, 2.27 41.46, 2.25 41.46, 2.25 41.45",
        "2.255 41.453, 2.255 41.457, 2.265 41.457, 2.265 41.453, 2.255 41.453",
    ],
]

private let spots = [
    "2.17 41.387", "2.1716 41.3817", "2.1762 41.384", "2.1753 41.3875",
    "2.165 41.3917", "2.1744 41.4036", "2.1744 41.4114", "2.187 41.4036",
]

private func plainSQLDatabase() throws -> any DatabaseWriter {
    var configuration = Configuration()
    configuration.installSpatiaLite()
    let database = try DatabaseQueue(configuration: configuration)
    try database.writeWithoutTransaction { db in
        try db.execute(sql: "SELECT InitSpatialMetaData(1)")
    }
    try database.write { db in
        for table in ["tracks", "savedSpots", "streets", "zones"] {
            try db.execute(sql: "CREATE TABLE \(table) (id INTEGER PRIMARY KEY NOT NULL, name TEXT NOT NULL DEFAULT '')")
        }
        for created in [
            try Track.addGeometryColumn(\.geometry).fetchOne(db),
            try Track.createSpatialIndex(\.geometry).fetchOne(db),
            try SavedSpot.addGeometryColumn(\.geometry).fetchOne(db),
            try SavedSpot.createSpatialIndex(\.geometry).fetchOne(db),
            try Street.addGeometryColumn(\.geometry).fetchOne(db),
            try Zone.addGeometryColumn(\.geometry).fetchOne(db),
            try Zone.createSpatialIndex(\.geometry).fetchOne(db),
        ] {
            try #require(created == true)
        }
        try Track.insert {
            for (index, lines) in tracks.enumerated() {
                Track(id: index + 1, geometry: Geometry(lines.map(coordinates)))
            }
        }
        .execute(db)
        try Street.insert {
            for (index, line) in streets.enumerated() {
                Street(id: index + 1, geometry: Geometry(coordinates(line)))
            }
        }
        .execute(db)
        try Zone.insert {
            for (index, rings) in zones.enumerated() {
                Zone(id: index + 1, geometry: Geometry(rings.map(coordinates)))
            }
        }
        .execute(db)
        try SavedSpot.insert {
            for (index, spot) in spots.enumerated() {
                SavedSpot(id: index + 1, geometry: Geometry(coordinates(spot)[0]))
            }
        }
        .execute(db)
    }
    return database
}
