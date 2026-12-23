import Dependencies
import Foundation
import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData

@Table
struct Place: Identifiable, Equatable {
    let id: Int
    var name = ""
    var location: Geometry<SpatiaLiteQueries.Point>
}

extension DependencyValues {
    mutating func bootstrapDatabase() throws {
        var configuration = Configuration()
        configuration.installSpatiaLite()
        let database = try SQLiteData.defaultDatabase(
            path: databasePath(),
            configuration: configuration
        )

        var migrator = DatabaseMigrator()
        migrator.registerMigration("Initialize spatial metadata") { db in
            try db.initializeSpatialMetadata()
        }
        migrator.registerMigration("Create places") { db in
            try #sql(
                """
                CREATE TABLE "places" (
                    "id" INTEGER PRIMARY KEY NOT NULL,
                    "name" TEXT NOT NULL DEFAULT ''
                )
                """
            )
            .execute(db)
            _ = try Place.addGeometryColumn(\.location).fetchOne(db)
            _ = try Place.createSpatialIndex(\.location).fetchOne(db)
        }
        migrator.registerMigration("Seed places") { db in
            try Place.insert {
                Place(id: 1, name: "Plaça de Catalunya", latitude: 41.3870, longitude: 2.1700)
                Place(id: 2, name: "La Boqueria", latitude: 41.3817, longitude: 2.1716)
                Place(id: 3, name: "Catedral", latitude: 41.3840, longitude: 2.1762)
                Place(id: 4, name: "Palau de la Música", latitude: 41.3875, longitude: 2.1753)
                Place(id: 5, name: "Casa Batlló", latitude: 41.3917, longitude: 2.1650)
                Place(id: 6, name: "Sagrada Família", latitude: 41.4036, longitude: 2.1744)
                Place(id: 7, name: "Hospital de Sant Pau", latitude: 41.4114, longitude: 2.1744)
                Place(id: 8, name: "Plaça de les Glòries", latitude: 41.4036, longitude: 2.1870)
            }
            .execute(db)
        }
        try migrator.migrate(database)

        defaultDatabase = database
    }
}

private func databasePath() throws -> String {
    // tvOS apps can only write files in the caches directory.
    #if os(tvOS)
        let directory = FileManager.SearchPathDirectory.cachesDirectory
    #else
        let directory = FileManager.SearchPathDirectory.applicationSupportDirectory
    #endif
    return try FileManager.default
        .url(for: directory, in: .userDomainMask, appropriateFor: nil, create: true)
        .appendingPathComponent("CaseStudies.sqlite")
        .path
}

extension Place {
    fileprivate init(id: Int, name: String, latitude: Double, longitude: Double) {
        self.init(
            id: id,
            name: name,
            location: Geometry(Coordinate(latitude: latitude, longitude: longitude))
        )
    }
}
