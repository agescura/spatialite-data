import Foundation
import GRDB
import SQLiteData
import Testing

@testable import SpatiaLiteData

// Every test has its own suite, and its database has 7 MB, so it is deleted at the end.
final class SpatiaLiteDataTests {
    private let directory = URL.temporaryDirectory.appending(path: "spatialite-data-\(UUID())")
    private var path: String { directory.appending(path: "test.sqlite").path(percentEncoded: false) }

    init() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    func makeDatabase() throws -> SpatialDatabase {
        let database = try SpatialDatabase(path: path)
        try database.write { try $0.initializeSpatialMetadata() }
        return database
    }

    func string(_ database: SpatialDatabase, _ sql: String) throws -> String? {
        try database.read { try String.fetchOne($0, sql: sql) }
    }

    func double(_ database: SpatialDatabase, _ sql: String) throws -> Double {
        try #require(try database.read { try Double.fetchOne($0, sql: sql) })
    }

    @Test func reportsTheBundledLibraries() throws {
        let database = try makeDatabase()

        #expect(try string(database, "SELECT spatialite_version()")?.hasPrefix("5.1") == true)
        #expect(try string(database, "SELECT geos_version()")?.hasPrefix("3.") == true)
        #expect(try string(database, "SELECT proj_version()")?.contains("9.") == true)
    }

    @Test func createsTheSpatialMetadataOnlyOnce() throws {
        let database = try SpatialDatabase(path: path)

        try database.write { try $0.initializeSpatialMetadata() }
        try database.write { try $0.initializeSpatialMetadata() }

        let count = try database.read {
            try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM spatial_ref_sys")
        }
        let status = try database.read {
            try Int.fetchOne($0, sql: "SELECT CheckSpatialMetaData()")
        }
        #expect((count ?? 0) > 1_000)
        #expect(status == 3)
    }

    @Test func theSystemsOfWGS84AreEnoughForUTM() throws {
        let transform = "SELECT AsText(ST_Transform(MakePoint(2.17, 41.387, 4326), 32631))"
        let complete = try DatabaseQueue(configuration: spatialConfiguration)
        let small = try DatabaseQueue(configuration: spatialConfiguration)
        try complete.write { try $0.initializeSpatialMetadata() }
        try small.write { try $0.initializeSpatialMetadata(.wgs84) }

        let point = try complete.read { try String.fetchOne($0, sql: transform) }
        #expect(point?.hasPrefix("POINT(430605.3") == true)
        #expect(try small.read { try String.fetchOne($0, sql: transform) } == point)
        #expect(try size(of: complete) > 6_000_000)
        #expect(try size(of: small) < 400_000)
    }

    @Test func addsOtherSystemsToTheOnesOfWGS84() throws {
        let transform = "SELECT AsText(ST_Transform(MakePoint(2.17, 41.387, 4326), 25831))"
        let complete = try DatabaseQueue(configuration: spatialConfiguration)
        let small = try DatabaseQueue(configuration: spatialConfiguration)
        try complete.write { try $0.initializeSpatialMetadata() }
        try small.write { try $0.initializeSpatialMetadata(.wgs84) }
        #expect(throws: DatabaseError.self) { try small.read { try String.fetchOne($0, sql: transform) } }

        // The second time there is nothing to add.
        for _ in 1...2 {
            try small.write { try $0.initializeSpatialMetadata(.wgs84, and: [25831, 32631]) }
        }

        let point = try complete.read { try String.fetchOne($0, sql: transform) }
        #expect(point?.hasPrefix("POINT(430605.3") == true)
        #expect(try small.read { try String.fetchOne($0, sql: transform) } == point)
    }

    @Test func throwsIfAReferenceSystemDoesNotExist() throws {
        let database = try DatabaseQueue(configuration: spatialConfiguration)

        #expect(throws: SpatiaLiteError.unknownReferenceSystem(99_999_999)) {
            try database.write { try $0.initializeSpatialMetadata(.wgs84, and: [99_999_999]) }
        }
    }

    private func size(of database: DatabaseQueue) throws -> Int {
        try #require(
            try database.read {
                try Int.fetchOne($0, sql: "SELECT page_count * page_size FROM pragma_page_count, pragma_page_size")
            }
        )
    }

    @Test(
        arguments: [
            "CREATE TABLE spatial_ref_sys (id INTEGER)",
            // The metadata that GDAL creates.
            """
            CREATE TABLE spatial_ref_sys (srid INTEGER UNIQUE, auth_name TEXT, auth_srid TEXT, srtext TEXT);
            CREATE TABLE geometry_columns (
                f_table_name VARCHAR, f_geometry_column VARCHAR, geometry_type INTEGER, coord_dimension INTEGER,
                srid INTEGER, geometry_format VARCHAR
            )
            """,
        ]
    )
    func throwsIfTheSpatialMetadataCannotBeCreated(sql: String) throws {
        let database = try DatabaseQueue(configuration: spatialConfiguration)

        try database.write { db in
            try db.execute(sql: sql)
            #expect(throws: SpatiaLiteError.metadataNotCreated) { try db.initializeSpatialMetadata() }
        }
    }

    @Test func keepsTheMetadataOfOldVersionsOfSpatiaLite() throws {
        let database = try DatabaseQueue(configuration: spatialConfiguration)

        let (status, added) = try database.write { db in
            try db.execute(
                sql: """
                    CREATE TABLE spatial_ref_sys (
                        srid INTEGER NOT NULL PRIMARY KEY, auth_name VARCHAR(256) NOT NULL, auth_srid INTEGER NOT NULL,
                        ref_sys_name VARCHAR(256), proj4text VARCHAR(2048) NOT NULL
                    );
                    CREATE TABLE geometry_columns (
                        f_table_name VARCHAR(256) NOT NULL, f_geometry_column VARCHAR(256) NOT NULL,
                        type VARCHAR(30) NOT NULL, coord_dimension VARCHAR NOT NULL, srid INTEGER,
                        spatial_index_enabled INTEGER NOT NULL
                    );
                    CREATE TABLE places (id INTEGER PRIMARY KEY);
                    """
            )
            try db.initializeSpatialMetadata()
            return try (
                Int.fetchOne(db, sql: "SELECT CheckSpatialMetaData()"),
                Bool.fetchOne(db, sql: "SELECT AddGeometryColumn('places', 'location', 4326, 'POINT', 'XY')")
            )
        }
        #expect(status == 1)
        #expect(added == true)
    }

    private var spatialConfiguration: Configuration {
        var configuration = Configuration()
        configuration.installSpatiaLite()
        return configuration
    }

    @Test func measuresGeodesicDistancesAndLengths() throws {
        let database = try makeDatabase()

        let distance = try double(
            database,
            """
            SELECT ST_Distance(
                MakePoint(2.1700, 41.3870, 4326),
                MakePoint(2.16494, 41.39167, 4326),
                1
            )
            """
        )
        let length = try double(
            database,
            """
            SELECT ST_Length(
                GeomFromText('LINESTRING(2.1700 41.3870, 2.1700 41.3917, 2.16494 41.39167)', 4326),
                1
            )
            """
        )

        #expect(abs(distance - 669.4) < 1)
        #expect(abs(length - 945.2) < 1)
    }

    @Test func runsGeometryOperationsFromGEOS() throws {
        let database = try makeDatabase()

        let simplified = try double(
            database,
            "SELECT ST_NumPoints(ST_Simplify(GeomFromText('LINESTRING(0 0, 1 0.001, 2 0, 3 0.001, 4 0)'), 0.01))"
        )
        let fraction = try double(
            database,
            "SELECT ST_Line_Locate_Point(GeomFromText('LINESTRING(0 0, 10 0)'), MakePoint(4, 3))"
        )
        let hausdorff = try double(
            database,
            """
            SELECT ST_HausdorffDistance(
                GeomFromText('LINESTRING(0 0, 10 0)'),
                GeomFromText('LINESTRING(0 1, 10 2)')
            )
            """
        )

        #expect(simplified == 2)
        #expect(abs(fraction - 0.4) < 1e-9)
        #expect(abs(hausdorff - 2) < 1e-9)
    }

    @Test func transformsBetweenCoordinateSystems() throws {
        let database = try makeDatabase()

        let easting = try double(
            database,
            "SELECT ST_X(ST_Transform(MakePoint(2.1700, 41.3870, 4326), 25831))"
        )
        let northing = try double(
            database,
            "SELECT ST_Y(ST_Transform(MakePoint(2.1700, 41.3870, 4326), 25831))"
        )

        #expect((430_000...432_000).contains(easting))
        #expect((4_581_000...4_583_000).contains(northing))
    }

    @Test func opensAnotherProjDatabase() throws {
        let bundled = try #require(try string(makeDatabase(), "SELECT PROJ_GetDatabasePath()"))
        let copy = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).db").path()
        try FileManager.default.copyItem(atPath: bundled, toPath: copy)
        defer { try? FileManager.default.removeItem(atPath: copy) }

        var configuration = Configuration()
        configuration.installSpatiaLite(projDatabasePath: copy)
        let database = try DatabaseQueue(configuration: configuration)
        try database.write { try $0.initializeSpatialMetadata(.wgs84) }

        let (path, easting) = try database.read { db in
            (
                try String.fetchOne(db, sql: "SELECT PROJ_GetDatabasePath()"),
                try Double.fetchOne(db, sql: "SELECT ST_X(ST_Transform(MakePoint(3, 41.387, 4326), 32631))")
            )
        }
        #expect(path == copy)
        #expect(abs(try #require(easting) - 500_000) < 0.001)
    }

    @Test(arguments: [nil, "", "This is not a database, although it has some text."])
    func throwsIfItCannotOpenTheProjDatabase(content: String?) throws {
        let path = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).db").path()
        try content?.write(toFile: path, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(atPath: path) }

        var configuration = Configuration()
        configuration.installSpatiaLite(projDatabasePath: path)
        #expect(throws: SpatiaLiteError.projDatabaseNotOpened(path)) {
            try DatabaseQueue(configuration: configuration)
        }
    }

    @Test func buffersInMeters() throws {
        let database = try makeDatabase()

        let area = try double(
            database,
            "SELECT ST_Area(ST_Buffer(ST_Transform(MakePoint(2.1700, 41.3870, 4326), 25831), 25))"
        )

        #expect(abs(area - Double.pi * 25 * 25) < 25)
    }

    @Test func exportsGeoJSONAndSVG() throws {
        let database = try makeDatabase()

        #expect(
            try string(database, "SELECT AsGeoJSON(MakePoint(2.17, 41.387, 4326))")
                == #"{"type":"Point","coordinates":[2.17,41.387]}"#
        )
        #expect(
            try string(database, "SELECT AsSvg(GeomFromText('LINESTRING(0 0, 10 5)'), 1, 3)")
                == "M 0 0 l 10 -5"
        )
    }

    @Test func offersTheRoutingAndNearestNeighbourModules() throws {
        let database = try makeDatabase()

        let modules = try database.read {
            try String.fetchAll(
                $0,
                sql: "SELECT name FROM pragma_module_list WHERE name IN ('VirtualNetwork', 'VirtualKNN2', 'VirtualSpatialIndex')"
            )
        }

        #expect(Set(modules) == ["VirtualNetwork", "VirtualKNN2", "VirtualSpatialIndex"])
    }

    @Test func readsAndWritesWithoutWaiting() async throws {
        let database = try makeDatabase()
        try await database.write { db in
            try db.execute(sql: "CREATE TABLE places (id INTEGER PRIMARY KEY); INSERT INTO places VALUES (1)")
        }
        // If it throws, nothing changes.
        await #expect(throws: DatabaseError.self) {
            try await database.write { db in try db.execute(sql: "INSERT INTO places VALUES (2); INSERT INTO places VALUES (1)") }
        }
        let count = try await database.read { db in try Int.fetchOne(db, sql: "SELECT count(*) FROM places") }
        #expect(count == 1)
    }

    @Test func aClosedDatabaseCanBeOpenedAgain() throws {
        let database = try makeDatabase()
        try database.write { try $0.execute(sql: "CREATE TABLE places (id INTEGER PRIMARY KEY)") }
        try database.close()
        #expect(throws: DatabaseError.self) { try database.read { try Int.fetchOne($0, sql: "SELECT 1") } }

        let again = try SpatialDatabase(path: path)
        #expect(try again.read { try $0.tableExists("places") })
        #expect(try string(again, "SELECT spatialite_version()") != nil)
    }

    @Test(arguments: [
        SpatiaLiteError.invalidConnection, .initializationFailed, .metadataNotCreated, .projDatabaseNotOpened("/a"),
        .geometryColumnNotChanged(function: "A", table: "b", column: "c"), .unknownReferenceSystem(1),
    ])
    func anErrorSaysWhatIsWrong(error: SpatiaLiteError) {
        #expect(error.localizedDescription == error.errorDescription)
    }

    @Test func installsSpatiaLiteOnEveryConnectionOfAPool() throws {
        var configuration = Configuration()
        configuration.installSpatiaLite()
        let pool = try DatabasePool(path: path, configuration: configuration)
        try pool.write { try $0.initializeSpatialMetadata() }

        let fromWriter = try pool.write { try String.fetchOne($0, sql: "SELECT spatialite_version()") }
        let fromReader = try pool.read { try String.fetchOne($0, sql: "SELECT spatialite_version()") }

        #expect(fromWriter != nil)
        #expect(fromReader == fromWriter)
    }
}
