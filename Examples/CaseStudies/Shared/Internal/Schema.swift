import Dependencies
import Foundation
import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData

@Table
struct Place: Identifiable, Equatable {
    let id: Int
    var name = ""
    var location: Geometry<Point>
}

@Table
struct Route: Identifiable, Equatable {
    let id: Int
    var name = ""
    var path: Geometry<LineString>
}

@Table
struct District: Identifiable, Equatable {
    let id: Int
    var name = ""
    var boundary: Geometry<Polygon>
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
        migrator.registerMigration("Create saved places") { db in
            try SavedPlace.createTable(db)
        }
        migrator.registerMigration("Create routes") { db in
            try #sql(
                """
                CREATE TABLE "routes" (
                    "id" INTEGER PRIMARY KEY NOT NULL,
                    "name" TEXT NOT NULL DEFAULT ''
                )
                """
            )
            .execute(db)
            _ = try Route.addGeometryColumn(\.path).fetchOne(db)
            _ = try Route.createSpatialIndex(\.path).fetchOne(db)
        }
        migrator.registerMigration("Seed routes") { db in
            try Route.insert {
                Route(
                    id: 1,
                    name: "Avinguda del Paral·lel",
                    path: Geometry([
                        Coordinate(latitude: 41.3750, longitude: 2.1490),
                        Coordinate(latitude: 41.3750, longitude: 2.1745),
                    ])
                )
                Route(
                    id: 2,
                    name: "Avinguda Meridiana",
                    path: Geometry([
                        Coordinate(latitude: 41.4036, longitude: 2.1870),
                        Coordinate(latitude: 41.4291, longitude: 2.1870),
                    ])
                )
                Route(
                    id: 3,
                    name: "La Rambla and the port",
                    path: Geometry([
                        Coordinate(latitude: 41.3870, longitude: 2.1700),
                        Coordinate(latitude: 41.3806, longitude: 2.1735),
                        Coordinate(latitude: 41.3758, longitude: 2.1777),
                        Coordinate(latitude: 41.3817, longitude: 2.1853),
                    ])
                )
            }
            .execute(db)
        }
        migrator.registerMigration("Create districts") { db in
            try #sql(
                """
                CREATE TABLE "districts" (
                    "id" INTEGER PRIMARY KEY NOT NULL,
                    "name" TEXT NOT NULL DEFAULT ''
                )
                """
            )
            .execute(db)
            _ = try District.addGeometryColumn(\.boundary).fetchOne(db)
            _ = try District.createSpatialIndex(\.boundary).fetchOne(db)
        }
        migrator.registerMigration("Seed districts") { db in
            try District.insert {
                District(
                    id: 1,
                    name: "Ciutat Vella",
                    boundary: Geometry([
                        [
                            Coordinate(latitude: 41.3855, longitude: 2.1640),
                            Coordinate(latitude: 41.3752, longitude: 2.1700),
                            Coordinate(latitude: 41.3745, longitude: 2.1760),
                            Coordinate(latitude: 41.3725, longitude: 2.1890),
                            Coordinate(latitude: 41.3850, longitude: 2.1965),
                            Coordinate(latitude: 41.3910, longitude: 2.1805),
                            Coordinate(latitude: 41.3870, longitude: 2.1700),
                            Coordinate(latitude: 41.3855, longitude: 2.1640),
                        ]
                    ])
                )
                District(
                    id: 2,
                    name: "Eixample",
                    boundary: Geometry([
                        [
                            Coordinate(latitude: 41.3750, longitude: 2.1490),
                            Coordinate(latitude: 41.3925, longitude: 2.1435),
                            Coordinate(latitude: 41.3965, longitude: 2.1580),
                            Coordinate(latitude: 41.4030, longitude: 2.1700),
                            Coordinate(latitude: 41.4114, longitude: 2.1744),
                            Coordinate(latitude: 41.4036, longitude: 2.1870),
                            Coordinate(latitude: 41.3910, longitude: 2.1805),
                            Coordinate(latitude: 41.3870, longitude: 2.1700),
                            Coordinate(latitude: 41.3855, longitude: 2.1640),
                            Coordinate(latitude: 41.3752, longitude: 2.1700),
                            Coordinate(latitude: 41.3750, longitude: 2.1490),
                        ]
                    ])
                )
                District(
                    id: 3,
                    name: "Gràcia",
                    boundary: Geometry([
                        [
                            Coordinate(latitude: 41.3965, longitude: 2.1580),
                            Coordinate(latitude: 41.4000, longitude: 2.1470),
                            Coordinate(latitude: 41.4100, longitude: 2.1400),
                            Coordinate(latitude: 41.4200, longitude: 2.1480),
                            Coordinate(latitude: 41.4145, longitude: 2.1580),
                            Coordinate(latitude: 41.4030, longitude: 2.1700),
                            Coordinate(latitude: 41.3965, longitude: 2.1580),
                        ]
                    ])
                )
            }
            .execute(db)
        }
        migrator.registerMigration("Create projected districts") { db in
            try ProjectedDistrict.createTable(db)
        }
        migrator.registerMigration("Create recordings") { db in
            try Recording.createTable(db)
        }
        migrator.registerMigration("Create hikes") { db in
            try Hike.createTable(db)
        }
        migrator.registerMigration("Create photos") { db in
            try Photo.createTable(db)
        }
        migrator.registerMigration("Index photos") { db in
            _ = try Photo.createSpatialIndex(\.location).fetchOne(db)
        }
        migrator.registerMigration("Create streets") { db in
            try Corner.createTable(db)
            try Street.createTable(db)
        }
        #if os(iOS)
            migrator.registerMigration("Create tracks") { db in
                try Track.createTable(db)
            }
            migrator.registerMigration("Create bus stops") { db in
                try BusStop.createTable(db)
            }
        #endif
        #if os(watchOS)
            migrator.registerMigration("Create recorded hikes") { db in
                try RecordedHike.createTable(db)
            }
        #endif
        #if os(macOS)
            migrator.registerMigration("Create imported shapes") { db in
                try ImportedShape.createTable(db)
            }
        #endif
        migrator.registerMigration("Create the network of the streets") { db in
            try Street.createNetwork(db)
        }
        migrator.registerMigration("Create rides") { db in
            try Ride.createTable(db)
        }
        migrator.registerMigration("Create pharmacies") { db in
            try Pharmacy.createTable(db)
        }
        migrator.registerMigration("Create stations") { db in
            try Station.createTable(db)
        }
        migrator.registerMigration("Create roads") { db in
            try Road.createTable(db)
        }
        migrator.registerMigration("Create timed hikes") { db in
            try TimedHike.createTable(db)
        }
        migrator.registerMigration("Create cafes") { db in
            try Cafe.createTable(db)
        }
        migrator.registerMigration("Add the locations of the cafes") { db in
            try Cafe.addLocations(db)
        }
        migrator.registerMigration("Create ports") { db in
            try Port.createTable(db)
        }
        migrator.registerMigration("Add a ride with a wrong clock") { db in
            try Ride.addWrongClock(db)
        }
        migrator.registerMigration("Create imported tracks") { db in
            try ImportedTrack.createTable(db)
        }
        migrator.registerMigration("Create buildings") { db in
            try Building.createTable(db)
        }
        #if os(iOS)
            migrator.registerMigration("Create recorded walks") { db in
                try RecordedWalk.createTable(db)
            }
        #endif
        migrator.registerMigration("Create deliveries") { db in
            try Delivery.createTable(db)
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
