import Foundation
import GRDB
import SpatiaGIS

extension Database {
    public func installSpatiaLite(projDatabasePath: String? = nil) throws {
        guard let sqlite = sqliteConnection else {
            throw SpatialiteError.invalidConnection
        }

        let cache = try SpatialiteCache()
        spatialite_init_ex(sqlite, cache.pointer, 0)

        if let path = projDatabasePath ?? SpatiaLiteResources.projDatabasePath {
            _ = gaiaSetProjDatabasePath(cache.pointer, path)
        }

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
    /// It throws `SpatialiteError.metadataNotCreated` if they cannot be created, for example because another program made
    /// tables with the same names.
    public func initializeSpatialMetadata() throws {
        // 1 is the metadata of the versions of SpatiaLite before 4.0, which also works.
        let status = try Int.fetchOne(self, sql: "SELECT CheckSpatialMetaData()")
        guard status != 1, status != 3 else { return }
        guard try Bool.fetchOne(self, sql: "SELECT InitSpatialMetaData()") == true else {
            throw SpatialiteError.metadataNotCreated
        }
    }
}

extension Configuration {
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
