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
}
