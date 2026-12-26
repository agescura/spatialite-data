import Foundation
import GRDB
import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData
import Testing

@Table private struct Plot: Identifiable {
    let id: Int
    var geometry: Geometry<Polygon>
}

struct InvalidGeometryTests {
    let database: any DatabaseWriter

    init() throws {
        var configuration = Configuration()
        configuration.installSpatiaLite()
        database = try DatabaseQueue(configuration: configuration)
        try database.writeWithoutTransaction { db in
            try db.execute(sql: "SELECT InitSpatialMetaData(1)")
        }
        try database.write { db in
            try db.execute(sql: "CREATE TABLE plots (id INTEGER PRIMARY KEY NOT NULL)")
            try #require(try Plot.addGeometryColumn(\.geometry).fetchOne(db) == true)
        }
    }

    // The edges cross in the middle, so it has one half in the west and another in the east.
    let bowTie = polygon("2.16 41.38, 2.17 41.39, 2.17 41.38, 2.16 41.39, 2.16 41.38")
    let square = polygon("2.15 41.37, 2.18 41.37, 2.18 41.4, 2.15 41.4, 2.15 41.37")
    let line = Geometry<LineString>(coordinates("2.15 41.386, 2.18 41.386"))
    let west = Geometry<Point>(Coordinate(latitude: 41.385, longitude: 2.162))
    let east = Geometry<Point>(Coordinate(latitude: 41.385, longitude: 2.168))
    let south = Geometry<Point>(Coordinate(latitude: 41.382, longitude: 2.165))
    let utm = SRID.utm(around: Coordinate(latitude: 41.385, longitude: 2.165))

    let plainBowTie = "GeomFromText('POLYGON((2.16 41.38, 2.17 41.39, 2.17 41.38, 2.16 41.39, 2.16 41.38))', 4326)"
    let plainHalves = """
        GeomFromText('MULTIPOLYGON(((2.16 41.38, 2.165 41.385, 2.16 41.39, 2.16 41.38)), \
        ((2.17 41.38, 2.17 41.39, 2.165 41.385, 2.17 41.38)))', 4326)
        """
}

// There is nothing beyond the poles, but beyond 180 degrees there is the other side of the meridian.
extension InvalidGeometryTests {
    @Test func aLatitudeBeyondThePolesCannotBeUsed() throws {
        let origin = "MakePoint(0, 0, 4326)"
        #expect(try plain(Double.self, "ST_Distance(\(origin), MakePoint(0, 95, 4326), 1)") == nil)
        #expect(try plain(Double.self, "ST_Length(GeomFromText('LINESTRING(3 80, 3 95)', 4326), 1)") == nil)

        let beyond = Geometry<Point>(Coordinate(latitude: 95, longitude: 0))
        let error = #expect(throws: QueryBindingError.self) {
            try fetch(Geometry<Point>(Coordinate(latitude: 0, longitude: 0)).distance(to: beyond))
        }
        #expect(error?.underlyingError as? GeometryEncodingError == .latitudeOutOfRange)
    }

    @Test func aLongitudeBeyond180DegreesIsTheOtherSide() throws {
        let origin = Geometry<Point>(Coordinate(latitude: 0, longitude: 0))
        let plainDistance = try plain(Double.self, "ST_Distance(MakePoint(0, 0, 4326), MakePoint(-179, 0, 4326), 1)")

        let distance = try fetch(origin.distance(to: Geometry<Point>(Coordinate(latitude: 0, longitude: 181))))

        #expect(isClose(distance, plainDistance))
    }
}

// What the other functions answer for a bow tie that nobody has repaired.
extension InvalidGeometryTests {
    @Test func theHalvesOfABowTieCancelEachOther() throws {
        let area = try #require(try fetch(bowTie.transform(to: utm).area()))
        let halves = try #require(try plain(Double.self, "ST_Area(ST_Transform(\(plainHalves), 32631))"))

        #expect(abs(area) < 100)
        #expect(halves > 400_000)
    }

    @Test func aBowTieHasNothingInCommonWithOthers() throws {
        #expect(try fetch(bowTie.intersection(square).asGeometry()) == nil)
        #expect(try fetch(square.intersection(bowTie).asGeometry()) == nil)
        #expect(try fetch(bowTie.difference(square).asGeometry()) == nil)
        #expect(try fetch(square.difference(bowTie).asGeometry()) == nil)
        #expect(try fetch(line.intersection(bowTie).asGeometry()) == nil)
        #expect(try fetch(line.difference(bowTie).asGeometry()) == nil)
        #expect(try fetch(line.length(within: bowTie)) == nil)
    }

    @Test func aBowTieSpoilsTheUnionOfAllTheRows() throws {
        try insert(bowTie)
        let alone = try database.read { try Plot.select { $0.geometry.union().asGeometry() }.fetchOne($0) ?? nil }
        try insert(square)
        let both = try database.read { try Plot.select { $0.geometry.union().asGeometry() }.fetchOne($0) }

        #expect(alone?.coordinates == [bowTie.coordinates])
        #expect(both == .some(nil))
    }

    @Test func aBufferOfABowTieLosesOneHalf() throws {
        let contains = [
            bowTie.buffer(degrees: 0).contains(west),
            bowTie.buffer(degrees: 0).contains(east),
        ]

        #expect(try contains.map(fetch).filter(\.self).count == 1)
    }

    @Test func theRelationsOfABowTieAreRight() throws {
        #expect(try fetch(bowTie.contains(west)))
        #expect(try fetch(bowTie.contains(east)))
        #expect(try !fetch(bowTie.contains(south)))
        #expect(try fetch(bowTie.covers(west)))
        #expect(try fetch(bowTie.intersects(square)))
        #expect(try fetch(bowTie.isWithin(square)))
        #expect(try fetch(bowTie.isCovered(by: square)))
        #expect(try !fetch(bowTie.touches(square)))
        #expect(try !fetch(bowTie.isDisjoint(from: square)))
        #expect(try !fetch(bowTie.isEqual(to: square)))
        #expect(try fetch(line.crosses(bowTie)))
    }
}

extension InvalidGeometryTests {
    @Test(arguments: [
        ("a square", "0 0, 2 0, 2 2, 0 2, 0 0", true, nil),
        ("a bow tie", "0 0, 2 2, 2 0, 0 2, 0 0", false, "Self-intersection[1 1]"),
        ("a spike", "0 0, 2 0, 2 2, 3 2, 2 2, 0 2, 0 0", false, "Ring Self-intersection[2 2]"),
        ("a hole outside", "0 0, 2 0, 2 2, 0 2, 0 0; 5 5, 6 5, 6 6, 5 5", false, "Hole lies outside shell[5 5]"),
        ("an open ring", "0 0, 2 0, 2 2, 0 2", false, "Invalid: Unclosed Rings were detected"),
        ("one point", "0 0", false, "Invalid: Toxic Geometry ... too few points"),
    ] as [(String, String, Bool, String?)])
    func explainsWhyAnAreaIsNotValid(name: String, rings: String, isValid: Bool, reason: String?) throws {
        let area = saved(polygon(rings))
        let plainArea = plainSQL(polygon(rings))

        #expect(try fetch(area.isValid()) == isValid)
        #expect(try fetch(area.invalidReason()) == reason)
        #expect(try plain(Int.self, "ST_IsValid(\(plainArea))") == (isValid ? 1 : 0))
        #expect(try plain(String.self, "ST_IsValidReason(\(plainArea))") == reason ?? "Valid Geometry")
    }

    @Test func aLineThatCrossesItselfIsValidButNotSimple() throws {
        let straight = Geometry<LineString>(coordinates("0 0, 2 2"))
        let crossed = Geometry<LineString>(coordinates("0 0, 2 2, 2 0, 0 2"))

        #expect(try fetch(straight.isValid()))
        #expect(try fetch(straight.isSimple()))
        #expect(try fetch(crossed.isValid()))
        #expect(try !fetch(crossed.isSimple()))
        #expect(try plain(Int.self, "ST_IsSimple(GeomFromText('LINESTRING(0 0, 2 2, 2 0, 0 2)', 4326))") == 0)
    }

    @Test func aMissingGeometryIsNotValidAndCannotBeRepaired() throws {
        let area: Geometry<Polygon>? = nil
        let line: Geometry<LineString>? = nil

        #expect(try !fetch(area.isValid()))
        #expect(try !fetch(area.isSimple()))
        #expect(try fetch(area.invalidReason()) == nil)
        #expect(try fetch(area.makeValid().asGeometry()) == nil)
        #expect(try fetch(line.makeValid().asGeometry()) == nil)
    }

    @Test func findsAndRepairsTheRowsThatAreNotValid() throws {
        try insert(square)
        try insert(bowTie)

        let (invalid, repaired) = try database.read { db in
            (
                try Plot.where { !$0.geometry.isValid() }.select(\.id).fetchAll(db),
                try Plot.select { $0.geometry.makeValid().union().asGeometry() }.fetchOne(db) ?? nil
            )
        }

        #expect(invalid == [2])
        #expect(try #require(repaired).coordinates.count == 1)
    }

    @Test func checksAGeometryFromGeoJSON() throws {
        let text = bowTie.geoJSONString()

        #expect(try !fetch(Geometry<GeometryCollection>.fromGeoJSON(text).isValid()))
        #expect(
            try fetch(Geometry<GeometryCollection>.fromGeoJSON(text).invalidReason())
                == plain(String.self, "ST_IsValidReason(GeomFromGeoJSON('\(text)'))")
        )
    }
}

extension InvalidGeometryTests {
    @Test func keepsBothHalvesOfABowTie() throws {
        let repaired = bowTie.makeValid()

        #expect(try fetch(repaired.isValid()))
        #expect(try isEqual(repaired, plainHalves))
        #expect(
            try isClose(
                fetch(repaired.transform(to: utm).area()),
                plain(Double.self, "ST_Area(ST_Transform(\(plainHalves), 32631))")
            )
        )
        #expect(
            try isClose(
                fetch(line.length(within: repaired)),
                plain(
                    Double.self,
                    "2 * ST_Length(GeomFromText('LINESTRING(2.16 41.386, 2.164 41.386)', 4326), 1)"
                )
            )
        )
        #expect(try isEqual(repaired.intersection(square), plainHalves))
    }

    @Test(arguments: [
        ("a square", "0 0, 2 0, 2 2, 0 2, 0 0", "((0 0, 2 0, 2 2, 0 2, 0 0))"),
        ("a square with a hole", "0 0, 4 0, 4 4, 0 4, 0 0; 1 1, 2 1, 2 2, 1 1", "((0 0, 4 0, 4 4, 0 4, 0 0), (1 1, 2 1, 2 2, 1 1))"),
        ("a spike", "0 0, 2 0, 2 2, 3 2, 2 2, 0 2, 0 0", "((0 0, 2 0, 2 2, 0 2, 0 0))"),
        ("an open ring", "0 0, 2 0, 2 2, 0 2", "((0 0, 2 0, 2 2, 0 2, 0 0))"),
        ("an open triangle", "0 0, 2 0, 2 2", "((0 0, 2 0, 2 2, 0 0))"),
        ("a hole outside", "0 0, 2 0, 2 2, 0 2, 0 0; 5 5, 6 5, 6 6, 5 5", "((0 0, 2 0, 2 2, 0 2, 0 0)), ((5 5, 6 5, 6 6, 5 5))"),
    ])
    func repairsAnArea(name: String, rings: String, expected: String) throws {
        let repaired = saved(polygon(rings)).makeValid()

        #expect(try fetch(repaired.isValid()))
        #expect(try isEqual(repaired, "GeomFromText('MULTIPOLYGON(\(expected))', 4326)"))
    }

    // GEOSMakeValid leaves two areas with an edge in common, or a line where the area has no width.
    @Test(arguments: [
        "2 1, 2 2, 1.5 3, 2 1.5, 2 3, 3 0.5",
        "2 2, 1.5 4, 4 0.5, 4 1, 1.5 4, 4 0.5, 0.5 0, 0.5 1",
    ])
    func aRepairedAreaIsValid(rings: String) throws {
        let area = polygon(rings)

        #expect(try plain(Int.self, "ST_IsValid(GEOSMakeValid(\(plainSQL(area)), 0))") == 0)
        #expect(try fetch(area.makeValid().isValid()))
    }

    @Test func joinsTheAreasThatOverlap() throws {
        let areas = Geometry<MultiPolygon>([
            polygon("0 0, 2 0, 2 2, 0 2, 0 0").coordinates,
            polygon("1 1, 3 1, 3 3, 1 3, 1 1").coordinates,
        ])

        #expect(try !fetch(areas.isValid()))
        #expect(
            try isEqual(
                areas.makeValid(),
                "GeomFromText('POLYGON((0 0, 2 0, 2 1, 3 1, 3 3, 1 3, 1 2, 0 2, 0 0))', 4326)"
            )
        )
    }

    // The last two make GEOSMakeValid crash.
    @Test(arguments: [
        "0 0, 1 1, 2 2, 0 0",
        "0 0, 1 1",
        "0 0",
        "0 0, 2 0, 2 2, 0 2, 0 0; 1 1",
    ])
    func whatHasNoAreaCannotBeRepaired(rings: String) throws {
        let area = saved(polygon(rings))

        #expect(try !fetch(area.isValid()))
        #expect(try fetch(area.makeValid().asGeometry()) == nil)
    }

    @Test func leavesOutTheLinesWithNoLength() throws {
        let walked = coordinates("2.16 41.38, 2.17 41.39")
        let stopped = coordinates("2.17 41.39, 2.17 41.39")
        let track = Geometry<MultiLineString>([walked, stopped])

        #expect(try !fetch(track.isValid()))
        #expect(try fetch(track.makeValid().asGeometry())?.coordinates == [walked])
        #expect(try fetch(Geometry<LineString>(stopped).makeValid().asGeometry()) == nil)
    }

    @Test func aLineThatCrossesItselfStaysTheSame() throws {
        let crossed = coordinates("0 0, 2 2, 2 0, 0 2")

        #expect(try fetch(Geometry<LineString>(crossed).makeValid().asGeometry())?.coordinates == [crossed])
    }
}

// SpatiaLite needs the first point of a ring again at the end, or most functions have no answer.
extension InvalidGeometryTests {
    @Test(arguments: [
        ("a triangle", "2.16 41.38, 2.18 41.38, 2.18 41.39", "((2.16 41.38, 2.18 41.38, 2.18 41.39, 2.16 41.38))"),
        (
            "a square with a hole",
            "2.16 41.38, 2.18 41.38, 2.18 41.39, 2.16 41.39; 2.165 41.382, 2.17 41.382, 2.17 41.386",
            """
            ((2.16 41.38, 2.18 41.38, 2.18 41.39, 2.16 41.39, 2.16 41.38), \
            (2.165 41.382, 2.17 41.382, 2.17 41.386, 2.165 41.382))
            """
        ),
    ])
    func aRingIsClosedWhenItIsSaved(name: String, rings: String, closed: String) throws {
        let area = polygon(rings)
        let corner = Geometry<Point>(Coordinate(latitude: 41.382, longitude: 2.177))
        let plainArea = "GeomFromText('POLYGON\(closed)', 4326)"
        try insert(area)

        let (contains, meters, union) = try database.read { db in
            (
                try Plot.select { $0.geometry.contains(corner) }.fetchOne(db),
                try Plot.select { $0.geometry.transform(to: utm).area() }.fetchOne(db) ?? nil,
                try Plot.select { $0.geometry.union().wkt() }.fetchOne(db) ?? nil
            )
        }

        #expect(try plain(Int.self, "ST_Contains(\(plainArea), MakePoint(2.177, 41.382, 4326))") == 1)
        #expect(contains == true)
        #expect(try isClose(meters, plain(Double.self, "ST_Area(ST_Transform(\(plainArea), 32631))")))
        #expect(try union == plain(String.self, "AsText(ST_Union(\(plainArea)))"))
        #expect(try area.wkb == plain(Data.self, "ST_AsBinary(\(plainArea))").map(Array.init))
        #expect(try area.geoJSONString() == plain(String.self, "AsGeoJSON(\(plainArea), 6)"))
    }
}

// GEOS cannot build these. Swift does not save them, but they can already be in the database or come from plain SQL.
extension InvalidGeometryTests {
    static let ringsWithTooFewPoints = [
        "2.16 41.38",
        "2.16 41.38, 2.16 41.38",
        "2.16 41.38, 2.17 41.39",
        "2.16 41.38, 2.17 41.39, 2.16 41.38",
        "2.15 41.37, 2.18 41.37, 2.18 41.4, 2.15 41.4, 2.15 41.37; 2.165 41.386",
    ]

    @Test(arguments: ringsWithTooFewPoints)
    func anAreaWithTooFewPointsIsNotSaved(rings: String) throws {
        let error = #expect(throws: QueryBindingError.self) {
            try insert(polygon(rings))
        }

        #expect(error?.underlyingError as? GeometryEncodingError == .ringWithTooFewPoints)
        #expect(try database.read { try Plot.fetchCount($0) } == 0)
    }

    @Test(arguments: ringsWithTooFewPoints)
    func anAreaWithTooFewPointsHasNothingInside(rings: String) throws {
        let area = saved(polygon(rings))
        let plainArea = plainSQL(polygon(rings))
        let plainLine = plainSQL(line)
        let plainSquare = plainSQL(square)

        #expect(try plain(Int.self, "ST_Contains(\(plainArea), \(plainLine))") == -1)
        #expect(try plain(Int.self, "ST_Within(\(plainArea), \(plainSquare))") == -1)
        #expect(try plain(Double.self, "ST_Length(ST_Intersection(\(plainLine), \(plainArea)), 1)") == nil)
        #expect(try plain(Double.self, "ST_Distance(\(plainArea), \(plainLine))") == nil)

        #expect(try !fetch(area.contains(line)))
        #expect(try !fetch(area.covers(line)))
        #expect(try !fetch(square.covers(area)))
        #expect(try !fetch(area.isCovered(by: square)))
        #expect(try !fetch(line.isCovered(by: area)))
        #expect(try fetch(line.length(within: area)) == nil)
        #expect(try fetch(area.transform(to: utm).hausdorffDistance(to: line.transform(to: utm))) == nil)
    }

    @Test func aLineWithOnePointHasNoFraction() throws {
        let dot = Geometry<LineString>(coordinates("2.165 41.386"))

        #expect(try plain(Int.self, "ST_Intersects(\(plainSQL(dot)), MakePoint(2.162, 41.385, 4326))") == -1)
        #expect(try fetch(saved(dot).transform(to: utm).fraction(closestTo: west.transform(to: utm))) == nil)
        #expect(try fetch(saved(dot).crossings(with: line).wkt()) == nil)
        #expect(try fetch(line.crossings(with: saved(dot)).wkt()) == nil)
    }
}

// Too far from its zone, ST_Transform gives infinite coordinates instead of an error.
extension InvalidGeometryTests {
    static let linesTooFar = [
        "LINESTRING(-78.5 -0.2, -78.4 -0.1)",
        "LINESTRING(2.16 41.38, -78.4 -0.1)",
        "LINESTRING(2.16 41.38, -78.4 -0.1, 2.17 41.39)",
    ]

    @Test(arguments: linesTooFar)
    func aLineThatCannotBeProjectedHasNoPointsInIt(wkt: String) throws {
        let line = SQLQueryExpression<Geometry<LineString>>("GeomFromText(\(bind: wkt), 4326)").transform(to: utm)

        #expect(try plain(Double.self, "ST_Length(ST_Transform(GeomFromText('\(wkt)', 4326), 32631))")?.isFinite != true)
        #expect(try fetch(line.points(every: 100).transformToWGS84().wkt()) == nil)
        #expect(try fetch(line.portion(from: 0.25, to: 0.75).transformToWGS84().wkt()) == nil)
    }

    @Test(arguments: linesTooFar + ["MULTILINESTRING((2.16 41.38, 2.17 41.39), (-78.5 -0.2, -78.4 -0.1))"])
    func aLineThatCannotBeProjectedHasNoBuffer(wkt: String) throws {
        let line = SQLQueryExpression<Geometry<Curves>>("GeomFromText(\(bind: wkt), 4326)").transform(to: utm)
        let right = polygon("2.16 41.38, 2.17 41.38, 2.17 41.39").transform(to: utm)
        let plainRight = "ST_Transform(\(plainSQL(polygon("2.16 41.38, 2.17 41.38, 2.17 41.39, 2.16 41.38"))), 32631)"

        #expect(try plain(Double.self, "MbrMaxX(ST_Transform(GeomFromText('\(wkt)', 4326), 32631))") == .infinity)
        #expect(try fetch(line.buffer(meters: 10).transformToWGS84().wkt()) == nil)
        #expect(try isClose(fetch(right.buffer(meters: 10).area()), plain(Double.self, "ST_Area(ST_Buffer(\(plainRight), 10))")))
    }

    @Test(arguments: [500, 1_389, 1_390, 1e9, .infinity, 0, -5, 1e-9])
    func aLineHasThePointsThatFitInIt(meters: Double) throws {
        let line = Geometry<LineString>(coordinates("2.16 41.38, 2.17 41.39")).transform(to: utm)
        let plainLine = "ST_Transform(GeomFromText('LINESTRING(2.16 41.38, 2.17 41.39)', 4326), 32631)"
        let plainPoints = "CastToXY(Line_Interpolate_Equidistant_Points(\(plainLine), \(meters)))"
        // In steps of a nanometer there are more points than fit in a value of SQLite.
        let expected = meters == 1e-9 ? nil : try plain(String.self, meters == .infinity ? "NULL" : "AsText(ST_Transform(\(plainPoints), 4326))")

        #expect(try fetch(line.points(every: meters).transformToWGS84().wkt()) == expected)
        #expect((expected == nil) == !(500...1_389).contains(meters))
    }

    @Test func aLineWithOnePointHasNoPointsInIt() throws {
        let dot = Geometry<LineString>(coordinates("2.165 41.386"))

        #expect(try plain(Double.self, "ST_Length(ST_Transform(\(plainSQL(dot)), 32631))") == nil)
        #expect(try fetch(saved(dot).transform(to: utm).points(every: 100).transformToWGS84().wkt()) == nil)
        #expect(try fetch(saved(dot).transform(to: utm).portion(from: 0.25, to: 0.75).transformToWGS84().wkt()) == nil)
    }
}

extension InvalidGeometryTests {
    private func saved(_ area: Geometry<Polygon>) -> SQLQueryExpression<Geometry<Polygon>> {
        SQLQueryExpression("\(raw: plainSQL(area))")
    }

    private func saved(_ line: Geometry<LineString>) -> SQLQueryExpression<Geometry<LineString>> {
        SQLQueryExpression("\(raw: plainSQL(line))")
    }

    // The WKB of a polygon closes its rings, and what comes from outside can be open. A ring is written like a line.
    private func plainSQL(_ area: Geometry<Polygon>) -> String {
        let rings = area.coordinates.map { Geometry<LineString>($0).wkb.dropFirst(5) }
        let header = [0x01, 0x03, 0x00, 0x00, 0x00, UInt8(rings.count), 0x00, 0x00, 0x00]
        return "GeomFromWKB(x'\(hex(header + rings.joined()))', 4326)"
    }

    private func plainSQL(_ line: Geometry<LineString>) -> String {
        "GeomFromWKB(x'\(hex(line.wkb))', 4326)"
    }

    private func fetch<Value: QueryRepresentable>(_ expression: SQLQueryExpression<Value>) throws -> Value.QueryOutput {
        try #require(try database.read { try Select<Value, _, _>(expression).fetchOne($0) })
    }

    private func plain<Value: DatabaseValueConvertible>(_ type: Value.Type, _ sql: String) throws -> Value? {
        try database.read { try Value.fetchOne($0, sql: "SELECT \(sql)") }
    }

    // Where two edges cross, GEOS rounds the last digit, so ST_Equals is too strict.
    private func isEqual(_ area: some QueryExpression<Spatial<Surface, WGS84, Nullable>>, _ sql: String) throws -> Bool {
        let (outline, size) = try database.read { db in
            (
                try #sql("SELECT ST_HausdorffDistance(\(area), \(raw: sql))", as: Double?.self).fetchOne(db) ?? nil,
                try #sql("SELECT ST_Area(\(area)) - ST_Area(\(raw: sql))", as: Double?.self).fetchOne(db) ?? nil
            )
        }
        return isClose(outline, 0, within: 1e-9) && isClose(size, 0, within: 1e-9)
    }

    private func insert(_ geometry: Geometry<Polygon>) throws {
        try database.write { db in
            let id = try Plot.fetchCount(db) + 1
            try Plot.insert { Plot(id: id, geometry: geometry) }.execute(db)
        }
    }
}

private func isClose(_ lhs: Double?, _ rhs: Double?, within tolerance: Double = 0.01) -> Bool {
    guard let lhs, let rhs else { return false }
    return abs(lhs - rhs) < tolerance
}

private func coordinates(_ text: String) -> [Coordinate] {
    text.split(separator: ", ").map { pair in
        let numbers = pair.split(separator: " ").compactMap { Double($0) }
        return Coordinate(latitude: numbers[1], longitude: numbers[0])
    }
}

private func polygon(_ rings: String) -> Geometry<Polygon> {
    Geometry(rings.split(separator: "; ").map { coordinates(String($0)) })
}

private func hex(_ bytes: [UInt8]) -> String {
    bytes.map { byte in
        let digits = String(byte, radix: 16)
        return byte < 16 ? "0\(digits)" : digits
    }
    .joined()
}
