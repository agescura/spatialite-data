import Foundation
import GRDB
import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData
import Testing

@Table private struct Photo: Identifiable, Equatable {
    let id: Int
    var location: Geometry<Point>?
}

// The same table, with the names that it has later.
@Table private struct Picture: Identifiable, Equatable {
    let id: Int
    var place: Geometry<Point>?
}

@Suite struct RenamingTests {
    private let database: any DatabaseWriter
    private let center = Coordinate(latitude: 41.387, longitude: 2.17)

    init() throws {
        database = try Self.makeDatabase()
        try database.write(addPhotos)
    }

    private static func makeDatabase(foreignKeys: Bool = true) throws -> any DatabaseWriter {
        var configuration = Configuration()
        configuration.foreignKeysEnabled = foreignKeys
        configuration.installSpatiaLite()
        let database = try DatabaseQueue(configuration: configuration)
        try database.write { try $0.initializeSpatialMetadata(.wgs84) }
        return database
    }

    // SpatiaLite writes statistics of the layer, whose rows also have the name of the table.
    private func addPhotos(_ db: Database) throws {
        try db.execute(
            sql: """
                CREATE TABLE photos (id INTEGER PRIMARY KEY);
                CREATE TABLE likes (id INTEGER PRIMARY KEY, photoID INTEGER NOT NULL REFERENCES photos(id) ON DELETE CASCADE);
                """
        )
        _ = try Photo.addGeometryColumn(\.location).fetchOne(db)
        _ = try Photo.createSpatialIndex(\.location).fetchOne(db)
        try Photo.insert {
            Photo(id: 1, location: Geometry(center))
            Photo(id: 2, location: nil)
        }
        .execute(db)
        try db.execute(sql: "INSERT INTO likes VALUES (1, 1)")
        _ = try Row.fetchAll(db, sql: "SELECT UpdateLayerStatistics('photos', 'location')")
    }

    /// Everything that SpatiaLite knows of the tables, to compare it with what its own functions do.
    private func schema(_ db: Database) throws -> [String] {
        try String.fetchAll(
            db,
            sql: """
                SELECT type || ' ' || name || ' ' || tbl_name || ' ' || ifnull(sql, '') FROM sqlite_master
                WHERE name LIKE '%photos%' OR name LIKE '%pictures%' OR tbl_name IN ('photos', 'pictures')
                UNION ALL
                SELECT f_table_name || ' ' || f_geometry_column || ' ' || geometry_type || ' ' || coord_dimension || ' ' || srid
                    || ' ' || spatial_index_enabled FROM geometry_columns
                ORDER BY 1
                """
        )
        // The last ones write the types and the spaces in another way, and it is the same.
        .map { $0.replacingOccurrences(of: "\"", with: "").split(whereSeparator: \.isWhitespace).joined(separator: " ") }
    }

    /// The functions of SpatiaLite only work here without foreign keys, and in a table without statistics.
    private func schemaOfSpatiaLite(_ sql: String) throws -> [String] {
        let database = try Self.makeDatabase(foreignKeys: false)
        return try database.write { db in
            try addPhotos(db)
            #expect(try Row.fetchAll(db, sql: sql) == [["done": 1]])
            return try schema(db)
        }
    }

    @Test func aTableCanHaveAnotherName() throws {
        let expected = try schemaOfSpatiaLite("SELECT RenameTable(NULL, 'photos', 'pictures') AS done")
        try database.write { (db: Database) throws in
            #expect(try db.renameSpatialTable("Photos", to: "pictures") == true)
            #expect(try schema(db).difference(from: expected).isEmpty)
            // RenameTable leaves this reference with the old name.
            #expect(try db.foreignKeys(on: "likes").map(\.destinationTable) == ["pictures"])
            #expect(try db.renameSpatialTable("photos", to: "images") == false)
        }
    }

    @Test func aColumnCanHaveAnotherName() throws {
        let expected = try schemaOfSpatiaLite("SELECT RenameColumn(NULL, 'photos', 'location', 'place') AS done")
        try database.write { (db: Database) throws in
            #expect(try db.renameGeometryColumn("Location", to: "place", in: "Photos") == true)
            #expect(try schema(db).difference(from: expected).isEmpty)
            #expect(try db.renameGeometryColumn("location", to: "place", in: "photos") == false)
            #expect(try db.renameGeometryColumn("id", to: "number", in: "photos") == false)
            #expect(try db.renameGeometryColumn("place", to: "location", in: "nothing") == false)
        }
    }

    @Test func theSearchesFindWhatIsThereAndWhatComesLater() throws {
        try database.write { db in
            try db.renameSpatialTable("photos", to: "pictures")
            try db.renameGeometryColumn("location", to: "place", in: "pictures")
            try Picture.insert { Picture(id: 3, place: Geometry(center)) }.execute(db)

            let nearby = try Picture.where { $0.place.isWithin(meters: 10, of: center) }.order(by: \.id).select(\.id).fetchAll(db)
            #expect(nearby == [1, 3])
            #expect(try Bool.fetchOne(db, sql: "SELECT CheckSpatialIndex('pictures', 'place')") == true)
            // The table with the likes follows the new name.
            try db.execute(sql: "DELETE FROM pictures WHERE id = 1")
            #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM likes") == 0)
        }
        // SpatiaLite still says no to another shape, and rolls back the transaction.
        #expect(throws: DatabaseError.self) {
            try database.write { db in
                try db.execute(sql: "INSERT INTO pictures VALUES (4, MakeLine(MakePoint(0, 0, 4326), MakePoint(1, 1, 4326)))")
            }
        }
    }

    // Somebody has already used ALTER TABLE, and the searches do not find the index.
    @Test func aNameThatIsOnlyHalfChangedCanBeRepaired() throws {
        let expected = try database.write { db in
            var expected: [String] = []
            try db.inSavepoint {
                try db.renameSpatialTable("photos", to: "Pictures")
                try db.renameGeometryColumn("location", to: "Place", in: "Pictures")
                expected = try schema(db)
                return .rollback
            }
            return expected
        }
        try database.write { db in
            try db.execute(sql: "ALTER TABLE photos RENAME TO Pictures")
            #expect(throws: DatabaseError.self) {
                try Picture.where { $0.place.isWithin(meters: 10, of: center) }.fetchAll(db)
            }
            #expect(try db.renameSpatialTable("Photos", to: "Pictures") == true)
            try db.execute(sql: "ALTER TABLE Pictures RENAME COLUMN location TO Place")
            #expect(try db.renameGeometryColumn("Location", to: "Place", in: "Pictures") == true)
            #expect(try schema(db).difference(from: expected).isEmpty)
            #expect(try Picture.where { $0.place.isWithin(meters: 10, of: center) }.select(\.id).fetchAll(db) == [1])
        }
    }

    // GRDB has no foreign keys in a migration, and the SQLite of Apple does not change the names in the views.
    @Test(arguments: [true, false], [true, false])
    func whatLooksAtTheTableFollowsTheNewName(foreignKeys: Bool, isHalfChanged: Bool) throws {
        let database = try Self.makeDatabase(foreignKeys: foreignKeys)
        try database.write { db in
            try addPhotos(db)
            try db.execute(
                sql: """
                    CREATE VIEW places AS SELECT id, location FROM photos;
                    CREATE TABLE log (text TEXT);
                    CREATE TRIGGER write_log AFTER INSERT ON photos BEGIN INSERT INTO log VALUES (AsText(new.location)); END;
                    """
            )
            let pragma = try Bool.fetchOne(db, sql: "PRAGMA legacy_alter_table")
            if isHalfChanged { try db.execute(sql: "ALTER TABLE photos RENAME TO pictures") }
            #expect(try db.renameSpatialTable("photos", to: "pictures") == true)
            if isHalfChanged { try db.execute(sql: "ALTER TABLE pictures RENAME COLUMN location TO place") }
            #expect(try db.renameGeometryColumn("location", to: "place", in: "pictures") == true)
            #expect(try Bool.fetchOne(db, sql: "PRAGMA legacy_alter_table") == pragma)

            #expect(try db.foreignKeys(on: "likes").map(\.destinationTable) == ["pictures"])
            try Picture.insert { Picture(id: 3, place: Geometry(center)) }.execute(db)
            #expect(try Int.fetchAll(db, sql: "SELECT id FROM places WHERE place IS NOT NULL ORDER BY id") == [1, 3])
            #expect(try String.fetchAll(db, sql: "SELECT text FROM log") == ["POINT(2.17 41.387)"])
        }
    }

    @Test func aMigrationCanChangeTheNames() throws {
        let database = try Self.makeDatabase()
        var migrator = DatabaseMigrator()
        migrator.registerMigration("Create the tables", migrate: addPhotos)
        migrator.registerMigration("Change the names") { db in
            try db.renameSpatialTable("photos", to: "pictures")
            try db.renameGeometryColumn("location", to: "place", in: "pictures")
        }
        // At its end, it checks the foreign keys.
        try migrator.migrate(database)
        let (found, table) = try database.read { db in
            try (
                Picture.where { $0.place.isWithin(meters: 10, of: center) }.select(\.id).fetchAll(db),
                db.foreignKeys(on: "likes").map(\.destinationTable)
            )
        }
        #expect(found == [1])
        #expect(table == ["pictures"])
    }

    @Test func aNameThatIsTakenChangesNothing() throws {
        try database.write { db in
            let before = try schema(db)
            #expect(throws: DatabaseError.self) { try db.renameSpatialTable("photos", to: "likes") }
            let error = #expect(throws: DatabaseError.self) { try db.renameGeometryColumn("Location", to: "id", in: "photos") }
            #expect(error?.message?.contains("duplicate column name: id") == true)
            #expect(try schema(db) == before)
            #expect(try Int.fetchAll(db, sql: "SELECT pkid FROM idx_photos_location") == [1])
        }
    }

    @Test func anErrorSaysWhatSpatiaLiteCannotDo() throws {
        try database.write { db in
            // The column has a third name, that nobody has said.
            try db.execute(sql: "ALTER TABLE photos RENAME COLUMN location TO position")
            let notDiscarded = SpatiaLiteError.geometryColumnNotChanged(
                function: "DiscardGeometryColumn", table: "photos", column: "location"
            )
            #expect(throws: notDiscarded) { try db.renameGeometryColumn("location", to: "place", in: "photos") }
            try db.execute(sql: "ALTER TABLE photos RENAME COLUMN position TO location")

            // Without the trigger, a row can have another shape.
            try db.execute(
                sql: """
                    DROP TRIGGER ggi_photos_location;
                    INSERT INTO photos VALUES (3, MakeLine(MakePoint(0, 0, 4326), MakePoint(1, 1, 4326)));
                    """
            )
            let before = try schema(db)
            let notRecovered = SpatiaLiteError.geometryColumnNotChanged(
                function: "RecoverGeometryColumn", table: "pictures", column: "location"
            )
            #expect(throws: notRecovered) { try db.renameSpatialTable("photos", to: "pictures") }
            #expect(try schema(db) == before)
        }
    }

    @Test func aTableWithoutGeometriesCanHaveAnotherName() throws {
        try database.write { (db: Database) throws in
            #expect(try db.renameSpatialTable("likes", to: "hearts") == true)
            #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM hearts") == 1)
        }
    }

    // Each shape, with elevation and with measures, and without an index.
    @Test(arguments: [
        ("POINT", "XY"), ("LINESTRING", "XYZ"), ("POLYGON", "XYM"), ("MULTIPOINT", "XYZM"), ("MULTILINESTRING", "XY"),
        ("MULTIPOLYGON", "XYZ"), ("GEOMETRYCOLLECTION", "XYM"), ("GEOMETRY", "XYZM"),
    ])
    func theColumnKeepsItsShape(shape: String, dimensions: String) throws {
        try database.write { db in
            func column(_ table: String) throws -> Row? {
                try Row.fetchOne(
                    db,
                    sql: """
                        SELECT f_geometry_column, geometry_type, coord_dimension, srid, spatial_index_enabled
                        FROM geometry_columns WHERE f_table_name = ?
                        """,
                    arguments: [table]
                )
            }
            try db.execute(sql: "CREATE TABLE shapes (id INTEGER PRIMARY KEY)")
            let isAdded = try Bool.fetchOne(
                db, sql: "SELECT AddGeometryColumn('shapes', 'shape', 32631, ?, ?)", arguments: [shape, dimensions]
            )
            #expect(isAdded == true)
            let before = try #require(try column("shapes"))
            #expect(try db.renameSpatialTable("shapes", to: "forms") == true)
            #expect(try column("forms") == before)
            #expect(try column("shapes") == nil)
        }
    }
}
