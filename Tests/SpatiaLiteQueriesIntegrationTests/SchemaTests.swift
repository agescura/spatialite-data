import Foundation
import GRDB
import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData
import Testing

@Table private struct Photo: Identifiable, Equatable {
    let id: Int
    var title = ""
    var location: Geometry<Point>?
}

// The same table, with a line where the other one has a point.
@Table("photos") private struct PhotoWithLine: Identifiable {
    let id: Int
    var location: Geometry<LineString>
}

@Table private struct Missing: Identifiable {
    let id: Int
    var location: Geometry<Point>
}

@Table private struct FavoritePlace: Identifiable {
    let id: Int
    var lastPlace: Geometry<Point>?
}

@Suite struct SchemaTests {
    private let database: any DatabaseWriter

    init() throws {
        var configuration = Configuration()
        configuration.installSpatiaLite()
        let database = try DatabaseQueue(configuration: configuration)
        try database.inDatabase { try $0.initializeSpatialMetadata() }
        try database.write { db in
            try db.execute(
                sql: """
                    CREATE TABLE photos (id INTEGER PRIMARY KEY, title TEXT NOT NULL DEFAULT '');
                    INSERT INTO photos VALUES (1, 'From before the column');
                    """
            )
        }
        self.database = database
    }

    @Test func aPropertyWithoutGeometryIsOptional() throws {
        let center = Coordinate(latitude: 41.387, longitude: 2.17)
        let here = Photo(id: 2, title: "Here", location: Geometry(center))
        let unknown = Photo(id: 3, title: "Unknown", location: nil)
        try database.write { db in
            #expect(try Photo.addGeometryColumn(\.location).fetchOne(db) == true)
            #expect(try Photo.createSpatialIndex(\.location).fetchOne(db) == true)
            try Photo.insert {
                here
                unknown
            }
            .execute(db)
        }

        let (withoutLocation, indexed) = try database.read { db in
            try (
                Int.fetchAll(db, sql: "SELECT id FROM photos WHERE location IS NULL ORDER BY id"),
                Int.fetchAll(db, sql: "SELECT pkid FROM idx_photos_location")
            )
        }
        #expect(withoutLocation == [1, 3])
        #expect(indexed == [2])

        let photos = try database.read { try Photo.order(by: \.id).fetchAll($0) }
        #expect(photos == [Photo(id: 1, title: "From before the column", location: nil), here, unknown])

        let (missing, within, nearest, distances) = try database.read { db in
            try (
                Photo.where { $0.location.is(nil) }.order(by: \.id).select(\.id).fetchAll(db),
                Photo.where { $0.location.isWithin(meters: 10, of: center) }.fetchAll(db),
                Photo.nearest(5, to: center, within: 10, by: \.location).fetchAll(db),
                Photo.order(by: \.id).select { $0.location.distance(to: Geometry<Point>(center)) }.fetchAll(db)
            )
        }
        #expect(missing == withoutLocation)
        #expect(within == [here])
        #expect(nearest == [here])
        #expect(distances == [nil, 0, nil])
    }

    @Test func tellsIfThereWasNothingToDo() throws {
        let (added, indexed) = try database.write { db in
            try (
                [Photo.addGeometryColumn(\.location).fetchOne(db), Photo.addGeometryColumn(\.location).fetchOne(db)],
                [Photo.createSpatialIndex(\.location).fetchOne(db), Photo.createSpatialIndex(\.location).fetchOne(db)]
            )
        }
        #expect(added == [true, false])
        #expect(indexed == [true, false])

        let columns = try database.read { db in
            try Row.fetchAll(db, sql: "SELECT geometry_type, srid, spatial_index_enabled FROM geometry_columns")
        }
        #expect(columns == [["geometry_type": 1, "srid": 4326, "spatial_index_enabled": 1]])
    }

    @Test func aColumnThatCannotBeAddedThrows() throws {
        try database.write { db in
            #expect(throws: SpatialSchemaError(function: "AddGeometryColumn", table: "missings", column: "location")) {
                try Missing.addGeometryColumn(\.location).fetchOne(db)
            }
            _ = try Photo.addGeometryColumn(\.location).fetchOne(db)
            #expect(throws: SpatialSchemaError(function: "AddGeometryColumn", table: "photos", column: "location")) {
                try PhotoWithLine.addGeometryColumn(\.location).fetchOne(db)
            }
        }
        let types = try database.read { try Int.fetchAll($0, sql: "SELECT geometry_type FROM geometry_columns") }
        #expect(types == [1])
    }

    @Test func anIndexThatCannotBeCreatedThrows() throws {
        #expect(throws: SpatialSchemaError(function: "CreateSpatialIndex", table: "photos", column: "location")) {
            try database.write { try Photo.createSpatialIndex(\.location).fetchOne($0) }
        }
        let columns = try database.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM geometry_columns") }
        #expect(columns == 0)
    }

    // SpatiaLite needs the rowid of SQLite, and answers -1 when a column has its name.
    @Test func anIndexInATableWithAnotherRowidThrows() throws {
        try database.write { db in
            _ = try Photo.addGeometryColumn(\.location).fetchOne(db)
            try db.execute(sql: "ALTER TABLE photos ADD COLUMN rowid TEXT")
            #expect(throws: SpatialSchemaError(function: "CreateSpatialIndex", table: "photos", column: "location")) {
                try Photo.createSpatialIndex(\.location).fetchOne(db)
            }
            #expect(try Int.fetchOne(db, sql: "SELECT spatial_index_enabled FROM geometry_columns") == 0)
        }
    }

    @Test func aDatabaseWithoutMetadataSaysWhatItNeeds() throws {
        var configuration = Configuration()
        configuration.installSpatiaLite()
        let database = try DatabaseQueue(configuration: configuration)
        try database.write { db in
            try db.execute(sql: "CREATE TABLE photos (id INTEGER PRIMARY KEY)")
            let error = #expect(throws: DatabaseError.self) { try Photo.addGeometryColumn(\.location).fetchOne(db) }
            #expect(error?.message == "no such table: geometry_columns")
        }
    }

    @Test func aGeometryCanGoAndComeBack() throws {
        let center = Coordinate(latitude: 41.387, longitude: 2.17)
        try database.write { db in
            _ = try Photo.addGeometryColumn(\.location).fetchOne(db)
            _ = try Photo.createSpatialIndex(\.location).fetchOne(db)
            for location in [Geometry<Point>(center), nil, Geometry<Point>(center)] {
                try Photo.find(1).update { $0.location = location }.execute(db)
                #expect(try Photo.find(1).fetchOne(db)?.location == location)
                #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM idx_photos_location") == (location == nil ? 0 : 1))
                #expect(try Bool.fetchOne(db, sql: "SELECT CheckSpatialIndex('photos', 'location')") == true)
            }
        }
    }

    private func names(_ db: Database) throws -> [String] {
        try String.fetchAll(
            db, sql: "SELECT name FROM sqlite_master WHERE name LIKE '%photos%' OR tbl_name LIKE '%photos%' ORDER BY name"
        )
    }

    private func addPhotos(_ db: Database) throws {
        _ = try Photo.addGeometryColumn(\.location).fetchOne(db)
        _ = try Photo.createSpatialIndex(\.location).fetchOne(db)
        try Photo.insert { Photo(id: 2, title: "Here", location: Geometry(Coordinate(latitude: 41.387, longitude: 2.17))) }
            .execute(db)
    }

    @Test func aSpatialIndexCanBeRemoved() throws {
        try database.write { db in
            #expect(try db.dropSpatialIndex(of: "location", in: "photos") == false)
            _ = try Photo.addGeometryColumn(\.location).fetchOne(db)
            let withoutIndex = try names(db)
            try addPhotos(db)

            #expect(try db.dropSpatialIndex(of: "location", in: "Photos") == true)
            #expect(try names(db) == withoutIndex)
            #expect(try db.dropSpatialIndex(of: "location", in: "photos") == false)
            #expect(try Photo.find(2).fetchOne(db)?.location != nil)
            #expect(try Photo.createSpatialIndex(\.location).fetchOne(db) == true)
            #expect(try Int.fetchAll(db, sql: "SELECT pkid FROM idx_photos_location") == [2])
        }
    }

    @Test func aGeometryColumnCanBeRemoved() throws {
        try database.write { db in
            let before = try names(db)
            #expect(try db.dropGeometryColumn("location", from: "photos") == false)
            // It is not a geometry, so it stays.
            #expect(try db.dropGeometryColumn("title", from: "photos") == false)
            #expect(try db.dropGeometryColumn("location", from: "nothing") == false)
            for _ in 1...2 {
                try addPhotos(db)
                #expect(try db.dropGeometryColumn("Location", from: "photos") == true)

                #expect(try names(db) == before)
                #expect(try db.columns(in: "photos").map(\.name) == ["id", "title"])
                #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM geometry_columns") == 0)
                try db.execute(sql: "INSERT INTO photos VALUES (3, 'After')")
                let titles = try String.fetchAll(db, sql: "SELECT title FROM photos ORDER BY id")
                #expect(titles == ["From before the column", "Here", "After"])
                try db.execute(sql: "DELETE FROM photos WHERE id > 1")
            }
        }
    }

    // SpatiaLite writes the names in lowercase, and the ones of a Swift type are not.
    @Test func theNamesCanHaveCapitals() throws {
        try database.write { db in
            func names() throws -> [String] {
                try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE name LIKE '%favoritePlaces%' ORDER BY name")
            }
            func add() throws {
                _ = try FavoritePlace.addGeometryColumn(\.lastPlace).fetchOne(db)
                _ = try FavoritePlace.createSpatialIndex(\.lastPlace).fetchOne(db)
            }
            try db.execute(sql: #"CREATE TABLE "favoritePlaces" (id INTEGER PRIMARY KEY)"#)
            try add()
            #expect(try db.dropSpatialIndex(of: "lastPlace", in: "favoritePlaces") == true)
            #expect(try names().contains { $0.hasPrefix("idx_") } == false)
            try add()
            #expect(try db.dropGeometryColumn("lastPlace", from: "favoritePlaces") == true)
            #expect(try names() == ["favoritePlaces"])
            try add()
            #expect(try db.dropSpatialTable("favoritePlaces") == true)
            #expect(try names() == [])
        }
    }

    // Somebody has already removed the column with ALTER TABLE, and no row can be inserted.
    @Test func aColumnThatIsOnlyHalfRemovedCanBeRemoved() throws {
        try database.write { db in
            let before = try names(db)
            try addPhotos(db)
            try db.execute(sql: "ALTER TABLE photos DROP COLUMN location")
            #expect(throws: DatabaseError.self) { try db.execute(sql: "INSERT INTO photos VALUES (3, 'After')") }

            #expect(try db.dropGeometryColumn("location", from: "photos") == true)
            #expect(try names(db) == before)
            try db.execute(sql: "INSERT INTO photos VALUES (3, 'After')")
        }
    }

    // Somebody has already removed the table with DROP TABLE, and another one cannot have the column.
    @Test func aTableThatIsOnlyHalfRemovedCanBeRemoved() throws {
        try database.write { db in
            try addPhotos(db)
            try db.execute(sql: "DROP TABLE photos; CREATE TABLE photos (id INTEGER PRIMARY KEY, title TEXT NOT NULL DEFAULT '')")
            #expect(try Bool.fetchOne(db, sql: "SELECT AddGeometryColumn('photos', 'location', 4326, 'POINT')") == false)
            try db.execute(sql: "DROP TABLE photos")

            #expect(try db.dropSpatialTable("photos") == true)
            #expect(try names(db) == [])
            try db.execute(sql: "CREATE TABLE photos (id INTEGER PRIMARY KEY, title TEXT NOT NULL DEFAULT '')")
            try addPhotos(db)
            #expect(try Int.fetchAll(db, sql: "SELECT pkid FROM idx_photos_location") == [2])
        }
    }

    @Test func aColumnThatCannotBeRemovedStaysWhole() throws {
        try database.write { db in
            try addPhotos(db)
            let before = try names(db)
            // SQLite does not remove a column that an index has.
            try db.execute(sql: "CREATE INDEX places ON photos (location)")
            #expect(throws: DatabaseError.self) { try db.dropGeometryColumn("location", from: "photos") }
            try db.execute(sql: "DROP INDEX places")
            #expect(try names(db) == before)
            #expect(try Int.fetchAll(db, sql: "SELECT spatial_index_enabled FROM geometry_columns") == [1])
            #expect(try Int.fetchAll(db, sql: "SELECT pkid FROM idx_photos_location") == [2])
        }
    }

    @Test func aTableWithGeometriesCanBeRemoved() throws {
        try database.write { db in
            for _ in 1...2 {
                try addPhotos(db)
                #expect(try db.dropSpatialTable("photos") == true)
                #expect(try names(db) == [])
                #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM geometry_columns") == 0)
                #expect(try db.tableExists("photos") == false)
                #expect(try db.dropSpatialTable("photos") == false)
                try db.execute(sql: "CREATE TABLE photos (id INTEGER PRIMARY KEY, title TEXT NOT NULL DEFAULT '')")
            }
        }
    }

    // In a file, with the migrator, which has a transaction of its own.
    @Test func aMigrationCanRemoveAColumn() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).sqlite").path
        defer {
            for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + suffix) }
        }
        var configuration = Configuration()
        configuration.installSpatiaLite()
        let pool = try DatabasePool(path: path, configuration: configuration)
        var migrator = DatabaseMigrator()
        migrator.registerMigration("Create the table") { db in
            try db.initializeSpatialMetadata(.wgs84)
            try db.execute(sql: "CREATE TABLE photos (id INTEGER PRIMARY KEY, title TEXT NOT NULL DEFAULT '')")
            try addPhotos(db)
        }
        migrator.registerMigration("Remove the location") { db in
            try db.dropGeometryColumn("location", from: "photos")
        }
        migrator.registerMigration("Create another table") { db in
            try db.execute(sql: "CREATE TABLE places (id INTEGER PRIMARY KEY)")
            _ = try Row.fetchAll(
                db, sql: "SELECT AddGeometryColumn('places', 'area', 4326, 'POLYGON'), CreateSpatialIndex('places', 'area')"
            )
        }
        migrator.registerMigration("Remove it") { db in
            let isDropped = try db.dropSpatialTable("places")
            #expect(isDropped)
        }
        try migrator.migrate(pool)

        let (columns, titles) = try pool.read { db in
            try (db.columns(in: "photos").map(\.name), String.fetchAll(db, sql: "SELECT title FROM photos"))
        }
        #expect(columns == ["id", "title"])
        #expect(titles == ["Here"])
        try pool.close()
    }
}
