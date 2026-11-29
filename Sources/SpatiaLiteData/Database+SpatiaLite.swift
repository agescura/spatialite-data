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

    public func initializeSpatialMetadata() throws {
        let status = try Int.fetchOne(self, sql: "SELECT CheckSpatialMetaData()") ?? 0
        guard status != 3 else { return }
        try execute(sql: "SELECT InitSpatialMetaData()")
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
