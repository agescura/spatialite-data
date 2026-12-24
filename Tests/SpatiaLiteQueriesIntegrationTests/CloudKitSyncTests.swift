import CloudKit
import Foundation
import os
import SpatiaLiteData
import SpatiaLiteQueries
import Testing

// SQLiteData only lets its own package use the iCloud that it simulates.
@testable import SQLiteData

@Table private struct Viewpoint: Identifiable, Equatable {
    let id: UUID
    var name = ""
    var location: Geometry<Point>
}

struct CloudKitSyncTests {
    @available(iOS 17, macOS 14, tvOS 17, watchOS 10, *)
    @Test func geometriesSyncBetweenTwoDevices() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "spatialite-data-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cloud = Cloud()
        let phone = try viewpointDatabase(at: directory.appending(path: "phone.sqlite"))
        let watch = try viewpointDatabase(at: directory.appending(path: "watch.sqlite"))
        let phoneEngine = try cloud.syncEngine(for: phone)
        let watchEngine = try cloud.syncEngine(for: watch)
        try await phoneEngine.start()
        try await watchEngine.start()
        let cathedral = Coordinate(latitude: 41.384, longitude: 2.1762)
        let bunkers = Coordinate(latitude: 41.4192, longitude: 2.1615)
        var viewpoint = Viewpoint(id: UUID(), name: "Barcelona", location: Geometry(cathedral))

        try await phone.write { [viewpoint] db in
            try Viewpoint.insert { viewpoint }.execute(db)
        }
        try await phoneEngine.sendChanges()
        try await watchEngine.fetchChanges()

        #expect(try await viewpoints(in: watch, near: cathedral) == [viewpoint])

        viewpoint.location = Geometry(bunkers)
        try await watch.write { [viewpoint] db in
            try Viewpoint.update(viewpoint).execute(db)
        }
        try await watchEngine.sendChanges()
        try await phoneEngine.fetchChanges()

        #expect(try await viewpoints(in: phone, near: bunkers) == [viewpoint])
        #expect(try await viewpoints(in: phone, near: cathedral) == [])
    }

    private func viewpoints(in database: any DatabaseWriter, near center: Coordinate) async throws -> [Viewpoint] {
        try await database.read { db in
            try Viewpoint.where { $0.location.isWithin(meters: 100, of: center) }.fetchAll(db)
        }
    }
}

private func viewpointDatabase(at url: URL) throws -> any DatabaseWriter {
    var configuration = Configuration()
    configuration.installSpatiaLite()
    let database = try DatabasePool(path: url.path(), configuration: configuration)
    try database.write { db in
        try db.initializeSpatialMetadata()
        try #sql(
            """
            CREATE TABLE "viewpoints" (
                "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
                "name" TEXT NOT NULL DEFAULT ''
            )
            """
        )
        .execute(db)
        try #require(try Viewpoint.addGeometryColumn(\.location).fetchOne(db) == true)
        try #require(try Viewpoint.createSpatialIndex(\.location).fetchOne(db) == true)
    }
    return database
}

@available(iOS 17, macOS 14, tvOS 17, watchOS 10, *)
private struct Cloud {
    let container: MockCloudContainer
    let privateDatabase = MockCloudDatabase(databaseScope: .private)
    let sharedDatabase = MockCloudDatabase(databaseScope: .shared)

    init() {
        container = MockCloudContainer(
            containerIdentifier: "iCloud.spatialite-data.\(UUID())",
            privateCloudDatabase: privateDatabase,
            sharedCloudDatabase: sharedDatabase
        )
        privateDatabase.set(container: container)
        sharedDatabase.set(container: container)
    }

    func syncEngine(for database: any DatabaseWriter) throws -> SyncEngine {
        let engine = try SyncEngine(
            container: container,
            defaultZone: CKRecordZone(zoneName: "viewpoints"),
            defaultSyncEngines: { _, engine in
                (
                    private: MockSyncEngine(
                        database: privateDatabase,
                        parentSyncEngine: engine,
                        state: MockSyncEngineState()
                    ),
                    shared: MockSyncEngine(
                        database: sharedDatabase,
                        parentSyncEngine: engine,
                        state: MockSyncEngineState()
                    )
                )
            },
            userDatabase: UserDatabase(database: database),
            logger: Logger(.disabled),
            delegate: nil,
            tables: [SynchronizedTable(for: Viewpoint.self)]
        )
        try engine.setUpSyncEngine()
        return engine
    }
}
