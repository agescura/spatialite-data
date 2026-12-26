import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData
import Testing

@testable import CaseStudies

struct RemovingTests {
    @Test(arguments: DatabaseRemoval.Thing.allCases)
    func whatIsRemovedCanBeMadeAgain(thing: DatabaseRemoval.Thing) async throws {
        let result = try await DatabaseRemoval(thing: thing).result()
        #expect(!result.objects.isEmpty)
        #expect(result.left.count < result.objects.count)
        #expect(result.canBeMadeAgain)
    }

    // The network can be made again, but the table with its data stays there.
    @Test(arguments: DatabaseRemoval.Thing.allCases)
    func onlySQLLeavesThingsBehind(thing: DatabaseRemoval.Thing) async throws {
        let removed = try await DatabaseRemoval(thing: thing).result()
        let onlySQL = try await DatabaseRemoval(thing: thing, isOnlySQL: true).result()
        #expect(onlySQL.objects == removed.objects)
        #expect(onlySQL.left.count > removed.left.count)
        #expect(onlySQL.canBeMadeAgain == (thing == .network))
    }

    @Test(arguments: [
        (
            DatabaseRemoval.Thing.index,
            ["SELECT DisableSpatialIndex('savedPlaces', 'location')", "DROP TABLE idx_savedPlaces_location"]
        ),
        (
            .column,
            [
                "SELECT DisableSpatialIndex('savedPlaces', 'location')", "DROP TABLE idx_savedPlaces_location",
                "SELECT DiscardGeometryColumn('savedPlaces', 'location')",
                "ALTER TABLE savedPlaces DROP COLUMN location",
            ]
        ),
        (.table, ["SELECT DropTable(NULL, 'savedPlaces')"]),
        (.network, ["DROP TABLE routing_streets_network", "DROP TABLE routing_streets_network_data"]),
    ])
    func isWhatThePlainSQLSays(thing: DatabaseRemoval.Thing, statements: [String]) async throws {
        let left = try await DatabaseRemoval(thing: thing).result().left
        var configuration = Configuration()
        configuration.installSpatiaLite()
        let database = try DatabaseQueue(configuration: configuration)
        let plain = try await database.write { db in
            try db.initializeSpatialMetadata(.wgs84)
            try thing.make(db)
            for statement in statements {
                try #sql("\(raw: statement)").execute(db)
            }
            return try thing.objects.fetchAll(db)
        }
        #expect(left == plain)
    }

    @Test func generatesTheSQLInTheComments() {
        #expect(
            Street.network.drop().query.debugDescription == """
                SELECT DropTable(NULL, 'routing_streets_network', 1) \
                + DropTable(NULL, 'routing_streets_network_data', 1) > 0
                """
        )
        #expect(
            DatabaseRemoval.Thing.table.objects.query.debugDescription == """
                SELECT "name", "type" FROM "sqlite_master"
                WHERE "name" LIKE '%savedPlaces%' ORDER BY "type", "name"
                """
        )
    }
}
