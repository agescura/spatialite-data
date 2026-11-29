import Foundation
import GRDB
import SQLiteData
import Testing

@testable import SpatiaLiteData

struct SpatiaLiteDataTests {
    func temporaryPath() -> String {
        NSTemporaryDirectory() + "spatialite-data-\(UUID().uuidString).sqlite"
    }

    func makeDatabase() throws -> SpatialDatabase {
        let database = try SpatialDatabase(path: temporaryPath())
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
        let database = try SpatialDatabase(path: temporaryPath())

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

    @Test func installsSpatiaLiteOnEveryConnectionOfAPool() throws {
        var configuration = Configuration()
        configuration.installSpatiaLite()
        let pool = try DatabasePool(path: temporaryPath(), configuration: configuration)
        try pool.write { try $0.initializeSpatialMetadata() }

        let fromWriter = try pool.write { try String.fetchOne($0, sql: "SELECT spatialite_version()") }
        let fromReader = try pool.read { try String.fetchOne($0, sql: "SELECT spatialite_version()") }

        #expect(fromWriter != nil)
        #expect(fromReader == fromWriter)
    }
}
