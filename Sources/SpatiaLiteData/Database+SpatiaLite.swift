import Foundation
import GRDB
import SpatiaGIS

extension Database {
    /// Adds the functions of SpatiaLite to this connection. Every connection of a database needs them, so it is better
    /// to call the one of `Configuration`.
    ///
    /// It throws `SpatiaLiteError.projDatabaseNotOpened` if there is no `proj.db` at the path, or if the file is another
    /// thing.
    public func installSpatiaLite(projDatabasePath: String? = nil) throws {
        guard let sqlite = sqliteConnection else {
            throw SpatiaLiteError.invalidConnection
        }

        let cache = try SpatiaLiteCache()
        // Before the functions are there, because they use the cache, and an error frees it.
        if let path = projDatabasePath ?? SpatiaLiteResources.projDatabasePath {
            guard gaiaSetProjDatabasePath(cache.pointer, path) != nil else {
                throw SpatiaLiteError.projDatabaseNotOpened(path)
            }
        }
        spatialite_init_ex(sqlite, cache.pointer, 0)

        add(
            function: DatabaseFunction(
                "spatialite_connection_cache",
                argumentCount: 0,
                pure: true
            ) { _ in
                withExtendedLifetime(cache) { nil }
            }
        )
    }

    /// Creates the tables that SpatiaLite needs, if the database does not have them.
    ///
    /// It throws `SpatiaLiteError.metadataNotCreated` if they cannot be created, for example because another program made
    /// tables with the same names.
    ///
    /// - Parameters:
    ///   - systems: The coordinate reference systems of a new database. All of them take 7 MB.
    ///   - srids: The EPSG codes of other systems, which are also added to a database that already has the tables.
    public func initializeSpatialMetadata(_ systems: ReferenceSystems = .all, and srids: [Int] = []) throws {
        // 1 is the metadata of the versions of SpatiaLite before 4.0, which also works.
        let status = try Int.fetchOne(self, sql: "SELECT CheckSpatialMetaData()")
        if status != 1, status != 3 {
            let isCreated = try Bool.fetchOne(self, sql: "SELECT InitSpatialMetaData(\(systems == .all ? "" : "'WGS84'"))")
            guard isCreated == true else { throw SpatiaLiteError.metadataNotCreated }
        }
        for srid in srids {
            let sql = """
                SELECT EXISTS (SELECT 1 FROM spatial_ref_sys WHERE srid = :srid) OR InsertEpsgSrid(:srid)
                """
            guard try Bool.fetchOne(self, sql: sql, arguments: ["srid": srid]) == true else {
                throw SpatiaLiteError.unknownReferenceSystem(srid)
            }
        }
    }
}

/// The coordinate reference systems that a database knows. The functions that transform a geometry need them.
public enum ReferenceSystems: Sendable {
    /// The 6,500 systems of the EPSG dataset, which take 7 MB.
    case all
    /// WGS 84 and all its UTM zones, which take 0.3 MB.
    case wgs84
}

extension Configuration {
    /// Adds the functions of SpatiaLite to every connection of the database.
    ///
    /// - Parameter projDatabasePath: Another `proj.db`, which has the definitions of the reference systems. The package
    ///   has its own.
    public mutating func installSpatiaLite(projDatabasePath: String? = nil) {
        prepareDatabase { database in
            try database.installSpatiaLite(projDatabasePath: projDatabasePath)
        }
    }
}

enum SpatiaLiteResources {
    static var projDatabasePath: String? {
        Bundle.module.path(forResource: "proj", ofType: "db")
    }
}
