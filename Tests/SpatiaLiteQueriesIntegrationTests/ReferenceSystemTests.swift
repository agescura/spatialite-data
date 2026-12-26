import GRDB
import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData
import Testing

private enum ETRS89UTM31N: StoredReference, MetricReference {
    static let srid: SRID = 25831
}

@Table private struct Parcel: Identifiable {
    let id: Int
    var geometry: SpatialGeometry<Polygon, ETRS89UTM31N>
}

@Table private struct Path: Identifiable {
    let id: Int
    var geometry: SpatialGeometry<LineString, ETRS89UTM31N>
}

@Table private struct Gate: Identifiable {
    let id: Int
    var geometry: SpatialGeometry<Point, ETRS89UTM31N>?
}

// The columns are in the system of the maps of Catalonia, and the positions of the phone in WGS 84.
@Suite struct ReferenceSystemTests {
    private let database: any DatabaseWriter
    private let here = Coordinate(latitude: 41.387, longitude: 2.17)
    private let plainHere = "ST_Transform(MakePoint(2.17, 41.387, 4326), 25831)"

    init() throws {
        var configuration = Configuration()
        configuration.installSpatiaLite()
        let database = try DatabaseQueue(configuration: configuration)
        try database.write { db in
            try db.initializeSpatialMetadata(.wgs84, and: [25831])
            for table in ["parcels", "paths", "gates"] {
                try db.execute(sql: "CREATE TABLE \(table) (id INTEGER PRIMARY KEY NOT NULL)")
            }
            _ = try Parcel.addGeometryColumn(\.geometry).fetchOne(db)
            _ = try Path.addGeometryColumn(\.geometry).fetchOne(db)
            _ = try Gate.addGeometryColumn(\.geometry).fetchOne(db)
            _ = try Parcel.createSpatialIndex(\.geometry).fetchOne(db)
            _ = try Path.createSpatialIndex(\.geometry).fetchOne(db)
            _ = try Gate.createSpatialIndex(\.geometry).fetchOne(db)

            let corners = squareCorners
            try Parcel.insert {
                for (index, corner) in corners.enumerated() {
                    Parcel(id: index + 1, geometry: SpatialGeometry([line(from: corner, [(0, 0), (60, 0), (60, 80), (0, 80)])]))
                }
            }
            .execute(db)
            try Path.insert {
                for (index, corner) in corners.enumerated() {
                    Path(id: index + 1, geometry: SpatialGeometry(line(from: corner, [(0, 0), (30, 40), (90, 40)])))
                }
            }
            .execute(db)
            try Gate.insert {
                for (index, corner) in corners.enumerated() {
                    Gate(id: index + 1, geometry: SpatialGeometry(corner))
                }
                Gate(id: 1_000, geometry: nil)
            }
            .execute(db)
        }
        self.database = database
    }

    @Test func measuresInTheMetersOfTheColumn() throws {
        let other = SpatialGeometry<Point, ETRS89UTM31N>(meters(430_000, 4_581_000))
        let plainOther = "MakePoint(430000, 4581000, 25831)"
        let areas = try database.read { try Parcel.where { $0.id.eq(1) }.select { $0.geometry.area() }.fetchAll($0) }
        let lengths = try database.read { try Path.where { $0.id.eq(1) }.select { $0.geometry.length() }.fetchAll($0) }
        #expect(areas == [4_800])
        #expect(lengths == [110])

        try expectSameRows(
            Parcel.order(by: \.id).select {
                (
                    $0.geometry.distance(to: other),
                    $0.geometry.buffer(meters: 10).area(),
                    $0.geometry.closestPoint(to: other).distance(to: other),
                    $0.geometry.hausdorffDistance(to: other),
                    $0.geometry.simplify(tolerance: 70).area()
                )
            },
            """
            SELECT ST_Distance(geometry, \(plainOther)), ST_Area(ST_Buffer(geometry, 10)), ST_Distance(geometry, \(plainOther)),
                ST_HausdorffDistance(geometry, \(plainOther)), ST_Area(ST_SimplifyPreserveTopology(geometry, 70))
            FROM parcels ORDER BY id
            """,
            in: database
        )
        try expectSameRows(
            Path.order(by: \.id).select {
                (
                    $0.geometry.length(),
                    $0.geometry.simplify(tolerance: 30).length(),
                    $0.geometry.fraction(closestTo: other),
                    $0.geometry.points(every: 20).transformToWGS84().wkt()
                )
            },
            """
            SELECT ST_Length(geometry), ST_Length(ST_SimplifyPreserveTopology(geometry, 30)),
                Line_Locate_Point(geometry, \(plainOther)),
                AsText(ST_Transform(CastToXY(Line_Interpolate_Equidistant_Points(geometry, 20)), 4326))
            FROM paths ORDER BY id
            """,
            in: database
        )
    }

    // SpatiaLite only remembers the last transformation, and this query has two. That is why it has few rows.
    @Test func movesGeometriesFromOneSystemToAnother() throws {
        let utm = SRID.utm(around: here)
        try expectSameRows(
            Parcel.order(by: \.id).limit(10).select {
                (
                    $0.geometry.transformToWGS84().wkt(),
                    $0.geometry.transform(to: utm).area(),
                    $0.geometry.pointOnSurface().transformToWGS84().distance(to: Geometry<Point>(here))
                )
            },
            """
            SELECT AsText(ST_Transform(geometry, 4326)), ST_Area(ST_Transform(geometry, 32631)),
                ST_Distance(ST_Transform(ST_PointOnSurface(geometry), 4326), MakePoint(2.17, 41.387, 4326), 1)
            FROM parcels ORDER BY id LIMIT 10
            """,
            in: database
        )
    }

    @Test func savesAndComparesAPositionOfThePhone() throws {
        let position = Geometry<Point>(here).transform(to: ETRS89UTM31N.self)
        try database.write { db in
            try Gate.insert { ($0.id, $0.geometry) } values: { (2_000, #sql("\(position)")) }.execute(db)
        }

        let saved = try database.read { try Gate.find(2_000).fetchOne($0)?.geometry?.coordinates }
        let found = try database.read { db in
            try Parcel.where { $0.geometry.contains(position) || $0.geometry.touches(position) }.select(\.id).fetchAll(db)
        }
        let plainFound = try database.read { db in
            try Int.fetchAll(db, sql: "SELECT id FROM parcels WHERE ST_Intersects(geometry, \(plainHere)) = 1")
        }
        #expect(saved.map { abs($0.longitude - 430_605.306) < 0.01 && abs($0.latitude - 4_582_051.505) < 0.01 } == true)
        #expect(found == plainFound)
        #expect(found.count == 1)
    }

    @Test(arguments: [1.0, 100, 500, 5_000])
    func searchesInTheMetersOfTheColumn(meters: Double) throws {
        let filter = "WHERE ST_Distance(geometry, \(plainHere)) <= \(meters) ORDER BY id"
        try expectSameRows(
            Parcel.where { $0.geometry.isWithin(meters: meters, of: here) }.order(by: \.id).select(\.id),
            "SELECT id FROM parcels \(filter)",
            in: database
        )
        // The closest path is at 5 m, and the closest gate at 6 m.
        guard meters > 10 else { return }
        try expectSameRows(
            Path.where { $0.geometry.isWithin(meters: meters, of: here) }.order(by: \.id).select(\.id),
            "SELECT id FROM paths \(filter)",
            in: database
        )
        try expectSameRows(
            Gate.where { $0.geometry.isWithin(meters: meters, of: here) }.order(by: \.id).select(\.id),
            "SELECT id FROM gates \(filter)",
            in: database
        )
    }

    @Test func searchesNearThePathsOfAnotherTable() throws {
        try expectSameRows(
            Path
                .where { $0.id <= 20 }
                .join(Parcel.all) { paths, parcels in parcels.geometry.isWithin(meters: 60, of: paths.geometry) }
                .order { paths, parcels in (paths.id, parcels.id) }
                .select { paths, parcels in (paths.id, parcels.id) },
            """
            SELECT paths.id, parcels.id FROM paths JOIN parcels ON ST_Distance(parcels.geometry, paths.geometry) <= 60
            WHERE paths.id <= 20 ORDER BY paths.id, parcels.id
            """,
            in: database
        )
    }

    // The index rounds these numbers to 200 000.5 and to 1 000 000.5.
    @Test(arguments: [200_000.5, 200_000.5.nextDown, 200_000.5.nextUp], [1_000_000.5, 1_000_000.5.nextDown, 1_000_000.5.nextUp])
    func findsAPointInItsOwnRectangle(easting: Double, northing: Double) throws {
        let point = SpatialGeometry<Point, ETRS89UTM31N>(meters(easting, northing))
        try database.write { db in
            try Gate.insert { Gate(id: 2_000, geometry: point) }.execute(db)
            #expect(
                try Gate.where { $0.geometry.spatialIndexIntersects(.bounds(of: point)) }.select(\.id).fetchAll(db) == [2_000]
            )
            #expect(try db.damagedSpatialIndexes() == [])
        }
    }

    @Test func looksInTheIndexForWhatIsInTheRectangleOfAGeometry() throws {
        let area = Geometry<Polygon>([[
            Coordinate(latitude: 41.385, longitude: 2.168), Coordinate(latitude: 41.385, longitude: 2.172),
            Coordinate(latitude: 41.389, longitude: 2.17),
        ]])
        let plainArea = "GeomFromText('POLYGON((2.168 41.385, 2.172 41.385, 2.17 41.389, 2.168 41.385))', 4326)"
        try expectSameRows(
            Parcel
                .where { $0.geometry.spatialIndexIntersects(.bounds(of: area.transform(to: ETRS89UTM31N.self))) }
                .order(by: \.id)
                .select(\.id),
            "SELECT id FROM parcels WHERE MbrIntersects(geometry, ST_Transform(\(plainArea), 25831)) ORDER BY id",
            in: database
        )
        // A join of two columns in the same system.
        try expectSameRows(
            Parcel
                .join(Gate.all) { parcels, gates in
                    gates.geometry.spatialIndexIntersects(.bounds(of: parcels.geometry))
                        && parcels.geometry.touches(gates.geometry)
                }
                .order { parcels, gates in (parcels.id, gates.id) }
                .select { parcels, gates in (parcels.id, gates.id) },
            """
            SELECT parcels.id, gates.id FROM parcels JOIN gates ON ST_Touches(parcels.geometry, gates.geometry) = 1
            ORDER BY parcels.id, gates.id
            """,
            in: database
        )
    }
}

// 400 squares around 'here', which is at 430605 4582051.
private let squareCorners: [Coordinate] = (0..<400).map { index in
    meters(429_600 + Double(index / 20) * 100, 4_581_050 + Double(index % 20) * 100)
}

private func line(from start: Coordinate, _ steps: [(Double, Double)]) -> [Coordinate] {
    steps.map { east, north in meters(start.longitude + east, start.latitude + north) }
}

private func meters(_ easting: Double, _ northing: Double) -> Coordinate {
    Coordinate(latitude: northing, longitude: easting)
}
