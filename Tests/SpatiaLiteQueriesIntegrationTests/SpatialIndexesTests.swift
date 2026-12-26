import GRDB
import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData
import Testing

@Table private struct Photo: Identifiable, Equatable {
    let id: Int
    var code: String
    var location: Geometry<Point>?
}

@Table private struct Walk: Identifiable, Equatable {
    let id: Int
    var path: Geometry<LineString>
}

@Suite struct SpatialIndexesTests {
    private let database: any DatabaseWriter
    private let center = Coordinate(latitude: 41.387, longitude: 2.17)
    private let photos = SpatialIndex(table: "photos", column: "location")

    init() throws {
        var configuration = Configuration()
        configuration.installSpatiaLite()
        database = try DatabaseQueue(configuration: configuration)
        try database.write { db in
            try db.initializeSpatialMetadata(.wgs84)
            try db.execute(
                sql: """
                    CREATE TABLE photos (id INTEGER PRIMARY KEY, code TEXT NOT NULL UNIQUE);
                    CREATE TABLE walks (id INTEGER PRIMARY KEY);
                    """
            )
            _ = try Photo.addGeometryColumn(\.location).fetchOne(db)
            _ = try Photo.createSpatialIndex(\.location).fetchOne(db)
            _ = try Walk.addGeometryColumn(\.path).fetchOne(db)
            _ = try Walk.createSpatialIndex(\.path).fetchOne(db)
            // Many numbers that the index cannot write exactly.
            var generator = SystemRandomNumberGenerator()
            func random() -> Coordinate {
                Coordinate(latitude: .random(in: -90...90, using: &generator), longitude: .random(in: -180...180, using: &generator))
            }
            try Photo.insert {
                Photo(id: 1, code: "a", location: Geometry(center))
                Photo(id: 2, code: "b", location: nil)
                for id in 3...500 { Photo(id: id, code: "\(id)", location: Geometry(random())) }
            }
            .execute(db)
            try Walk.insert { for id in 1...500 { Walk(id: id, path: Geometry([random(), random()])) } }.execute(db)
        }
    }

    private func nearby(_ db: Database) throws -> [Int] {
        try Photo.where { $0.location.isWithin(meters: 1, of: center) }.order(by: \.id).select(\.id).fetchAll(db)
    }

    @Test func anIndexThatIsRightStaysAsItIs() throws {
        try database.write { (db: Database) throws in
            #expect(try db.damagedSpatialIndexes() == [])
            #expect(try db.repairSpatialIndexes() == [])
            try db.execute(sql: "UPDATE photos SET location = NULL WHERE id < 100; DELETE FROM walks WHERE id < 100")
            #expect(try db.damagedSpatialIndexes() == [])
        }
    }

    // The triggers round the coordinates to 12 decimals, and here that is a number that a 32-bit float can store.
    @Test(arguments: [42 - 4e-13, 42 + 4e-13, 2.25.nextDown, 2.25.nextUp, -2.25.nextDown, -2.25.nextUp])
    func anIndexWithRoundedNumbersIsNotDamaged(degrees: Double) throws {
        try database.write { db in
            let place = Coordinate(latitude: degrees, longitude: degrees)
            try Photo.insert { Photo(id: 1_000, code: "z", location: Geometry(place)) }.execute(db)
            #expect(try db.damagedSpatialIndexes() == [])
            #expect(try nearby(db) == [1])
        }
    }

    // CheckSpatialIndex of SpatiaLite does not find the rectangles that are in another place, nor an index without its table.
    @Test(arguments: [
        "INSERT OR REPLACE INTO photos VALUES (1000, 'a', MakePoint(2.17, 41.387, 4326))",
        "DELETE FROM idx_photos_location WHERE pkid = 1",
        "DROP TRIGGER gii_photos_location; INSERT INTO photos VALUES (1000, 'z', MakePoint(2.17, 41.387, 4326))",
        "UPDATE idx_photos_location SET xmin = 5, xmax = 6 WHERE pkid = 1",
        "UPDATE idx_photos_location SET ymin = 41.38, ymax = 41.3869 WHERE pkid = 1",
        "DROP TABLE idx_photos_location",
    ])
    func anIndexThatIsDamagedCanBeRepaired(sql: String) throws {
        try database.write { db in
            try db.execute(sql: sql)
            #expect(try db.damagedSpatialIndexes() == [photos])
            #expect(try db.repairSpatialIndexes() == [photos])
            #expect(try db.damagedSpatialIndexes() == [])
            #expect(try Bool.fetchOne(db, sql: "SELECT CheckSpatialIndex()") == true)

            // The rows, one by one, say what the search has to find.
            let expected = try Int.fetchAll(
                db, sql: "SELECT id FROM photos WHERE ST_Distance(location, MakePoint(2.17, 41.387, 4326), 1) < 1 ORDER BY id"
            )
            #expect(!expected.isEmpty)
            #expect(try nearby(db) == expected)
            // The triggers are there again.
            try Photo.insert { Photo(id: 2_000, code: "y", location: Geometry(center)) }.execute(db)
            #expect(try nearby(db) == expected + [2_000])
        }
    }

    @Test func aColumnWithoutIndexOrWithoutTableIsNotDamaged() throws {
        try database.write { db in
            try db.dropSpatialIndex(of: "location", in: "photos")
            try db.execute(sql: "DROP TABLE walks")
            #expect(try db.damagedSpatialIndexes() == [])
            #expect(try db.repairSpatialIndexes() == [])
        }
    }

    @Test func aColumnThatHasAnotherNameOnlyInTheTableIsNotDamaged() throws {
        try database.write { (db: Database) throws in
            try db.execute(sql: "ALTER TABLE walks RENAME COLUMN path TO line")
            #expect(try db.damagedSpatialIndexes() == [])
            #expect(try db.repairSpatialIndexes() == [])
        }
    }

    // SpatiaLite needs the rowid of SQLite, and here it is another thing.
    @Test func anIndexThatCannotBeCreatedIsAnError() throws {
        try database.write { (db: Database) throws in
            try db.execute(sql: "ALTER TABLE photos ADD COLUMN rowid TEXT")
            let error = SpatiaLiteError.geometryColumnNotChanged(
                function: "CreateSpatialIndex", table: "photos", column: "location"
            )
            #expect(throws: error) { try db.repairSpatialIndexes() }
            // It leaves the old one there.
            #expect(try db.damagedSpatialIndexes() == [photos])
            #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM idx_photos_location") == 499)
        }
    }

    // SpatiaLite writes the names in lowercase, and SQLite does not care.
    @Test func theNamesCanHaveUppercaseLetters() throws {
        try database.write { db in
            try db.execute(sql: "CREATE TABLE Rides (id INTEGER PRIMARY KEY)")
            _ = try Row.fetchAll(
                db, sql: "SELECT AddGeometryColumn('Rides', 'Path', 4326, 'LINESTRING'), CreateSpatialIndex('Rides', 'Path')"
            )
            try db.execute(
                sql: """
                    INSERT INTO Rides VALUES (1, MakeLine(MakePoint(0, 0, 4326), MakePoint(1, 1, 4326)));
                    DELETE FROM idx_Rides_Path;
                    """
            )
            #expect(try db.repairSpatialIndexes() == [SpatialIndex(table: "rides", column: "path")])
            #expect(try db.damagedSpatialIndexes() == [])
        }
    }

    @Test func aReaderCanLookForTheDamage() throws {
        #expect(try database.read { try $0.damagedSpatialIndexes() } == [])
    }
}
